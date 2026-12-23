import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/util/native/directories.dart';
import 'package:localsend_app/util/native/open_folder.dart';
import 'package:localsend_app/widget/dialogs/pin_dialog.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/util/network_interfaces.dart';
import 'package:path/path.dart' as p;
import 'package:refena_flutter/refena_flutter.dart';

enum _PullStage {
  connecting,
  downloading,
  done,
  error,
}

class _RemoteFileEntry {
  final String id;
  final String fileName;
  final int size;
  final DateTime? lastModified;

  const _RemoteFileEntry({
    required this.id,
    required this.fileName,
    required this.size,
    required this.lastModified,
  });
}

class _PreparedDownload {
  final bool https;
  final String sessionId;
  final List<_RemoteFileEntry> files;

  const _PreparedDownload({
    required this.https,
    required this.sessionId,
    required this.files,
  });
}

class _PinRequiredException implements Exception {
  final bool invalidPin;
  const _PinRequiredException({this.invalidPin = false});
}

class _PullRejectedException implements Exception {
  final String message;
  const _PullRejectedException(this.message);
}

/// Dialog that initiates an outbound HTTP/HTTPS pull from a peer running
/// "Share via link" (Download API), allowing Windows PCs behind strict inbound
/// firewalls (e.g. CrowdStrike) to receive files from phones over LAN.
class PullFromPeerDialog extends StatefulWidget {
  final Device device;

  const PullFromPeerDialog({
    required this.device,
    super.key,
  });

  static Future<void> open({
    required BuildContext context,
    required Device device,
  }) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PullFromPeerDialog(device: device),
    );
  }

  @override
  State<PullFromPeerDialog> createState() => _PullFromPeerDialogState();
}

class _PullFromPeerDialogState extends State<PullFromPeerDialog> with Refena {
  _PullStage _stage = _PullStage.connecting;
  String _statusText = '正在连接并等待对方确认…';
  String? _errorText;
  String? _destinationDir;
  String? _lastSavedFileName;
  int _totalFiles = 0;
  int _completedFiles = 0;
  int _totalBytes = 0;
  int _downloadedBytes = 0;
  String _currentFileName = '';
  bool _cancelled = false;
  HttpClient? _activeClient;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_startPull());
    });
  }

  @override
  void dispose() {
    _cancelled = true;
    _activeClient?.close(force: true);
    _activeClient = null;
    super.dispose();
  }

  Future<InternetAddress?> _findMatchingLocalIpv4(String peerHost) async {
    final parsed = InternetAddress.tryParse(peerHost);
    if (parsed == null || parsed.type != InternetAddressType.IPv4) {
      return null;
    }
    final peerParts = peerHost.split('.');
    if (peerParts.length != 4) {
      return null;
    }
    final peerPrefix = '${peerParts[0]}.${peerParts[1]}.${peerParts[2]}.';

    try {
      for (final iface in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        if (isProxyTunInterfaceName(iface.name)) {
          continue;
        }
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (addr.isLoopback || ip == peerHost || isClashTunIp(ip) || isApipaIp(ip)) {
            continue;
          }
          if (ip.startsWith(peerPrefix)) {
            return addr;
          }
        }
      }
    } catch (_) {
      // Best-effort interface binding.
    }
    return null;
  }

  Future<HttpClient> _createClient({required bool https, required String host}) async {
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    client.badCertificateCallback = (_, _, _) => true;
    client.connectionTimeout = const Duration(seconds: 6);
    client.userAgent = 'LocalSend (Desktop Pull)';

    if (!https) {
      final localIpv4 = await _findMatchingLocalIpv4(host);
      if (localIpv4 != null) {
        client.connectionFactory = (uri, _, _) {
          final port = uri.hasPort ? uri.port : 80;
          return Socket.startConnect(uri.host, port, sourceAddress: localIpv4);
        };
      }
    }
    return client;
  }

  Uri _buildUri({
    required bool https,
    required String host,
    required int port,
    required String path,
    Map<String, String>? queryParameters,
  }) {
    final cleanHost = host.contains('%') ? host.split('%').first : host;
    return Uri(
      scheme: https ? 'https' : 'http',
      host: cleanHost,
      port: port,
      path: path,
      queryParameters: queryParameters != null && queryParameters.isNotEmpty ? queryParameters : null,
    );
  }

  Future<_PreparedDownload> _prepareDownload({
    required String host,
    required int port,
    String? pin,
  }) async {
    // WebSharePage defaults to plain HTTP, so try HTTP first and fall back to HTTPS.
    Object? lastError;
    for (final https in [false, true]) {
      if (_cancelled) {
        throw const _PullRejectedException('已取消');
      }
      final client = await _createClient(https: https, host: host);
      _activeClient = client;
      try {
        final uri = _buildUri(
          https: https,
          host: host,
          port: port,
          path: '/api/localsend/v2/prepare-download',
          queryParameters: pin != null ? {'pin': pin} : null,
        );
        final request = await client.postUrl(uri);
        final response = await request.close();
        final body = await response.transform(utf8.decoder).join();

        if (response.statusCode == 401) {
          throw _PinRequiredException(invalidPin: pin != null);
        }
        if (response.statusCode == 429) {
          throw const _PullRejectedException('PIN 尝试次数过多，请稍后再试');
        }
        if (response.statusCode == 403) {
          final lower = body.toLowerCase();
          if (lower.contains('not initialized')) {
            throw const _PullRejectedException(
              '对方尚未开启「通过链接分享」。\n请先在手机端选好照片 → 点击发送模式 → 选择「通过链接分享」，再点下方重试。',
            );
          }
          if (lower.contains('rejected')) {
            throw const _PullRejectedException('对方拒绝了拉取请求');
          }
          throw _PullRejectedException('请求被拒绝 (HTTP 403): $body');
        }
        if (response.statusCode != 200) {
          throw _PullRejectedException('服务端返回 HTTP ${response.statusCode}: $body');
        }

        final decoded = jsonDecode(body) as Map<String, dynamic>;
        final sessionId = decoded['sessionId'] as String?;
        final filesMap = decoded['files'] as Map<String, dynamic>?;
        if (sessionId == null || filesMap == null) {
          throw const _PullRejectedException('服务端返回的数据格式无效');
        }

        final files = <_RemoteFileEntry>[];
        for (final entry in filesMap.entries) {
          final map = entry.value as Map<String, dynamic>;
          final metadata = map['metadata'] as Map<String, dynamic>?;
          final modifiedStr = metadata?['modified'] as String?;
          files.add(
            _RemoteFileEntry(
              id: (map['id'] as String?) ?? entry.key,
              fileName: (map['fileName'] as String?) ?? entry.key,
              size: (map['size'] as num?)?.toInt() ?? 0,
              lastModified: modifiedStr != null ? DateTime.tryParse(modifiedStr) : null,
            ),
          );
        }

        return _PreparedDownload(
          https: https,
          sessionId: sessionId,
          files: files,
        );
      } on _PinRequiredException {
        rethrow;
      } on _PullRejectedException {
        rethrow;
      } catch (e) {
        lastError = e;
      } finally {
        client.close(force: true);
        if (identical(_activeClient, client)) {
          _activeClient = null;
        }
      }
    }

    final errorStr = lastError.toString();
    if (errorStr.contains('HandshakeException') ||
        errorStr.contains('CERTIFICATE_REQUIRED') ||
        errorStr.contains('Connection closed before full header')) {
      throw _PullRejectedException(
        '对方可能尚未开启「通过链接分享」。\n请先在手机端选好照片 → 点击发送模式 → 选择「通过链接分享」，再点下方重试。\n\n($errorStr)',
      );
    }

    throw _PullRejectedException('无法连接到对方设备 ($host:$port)：$errorStr');
  }

  Future<File> _resolveUniqueSaveFile(String destDir, String rawFileName) async {
    final normalized = rawFileName.replaceAll('\\', '/');
    final rawSegments = normalized.split('/').where((s) => s.isNotEmpty && s != '.' && s != '..').toList();
    final safeSegments = rawSegments
        .map((segment) => Platform.isWindows ? segment.replaceAll(RegExp(r'[<>:"|?*]'), '_') : segment)
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (safeSegments.isEmpty) {
      safeSegments.add('file');
    }

    String targetPath = p.joinAll([destDir, ...safeSegments]);
    if (!p.isWithin(destDir, targetPath)) {
      targetPath = p.join(destDir, safeSegments.last);
    }

    final parent = Directory(p.dirname(targetPath));
    if (!parent.existsSync()) {
      await parent.create(recursive: true);
    }

    if (!File(targetPath).existsSync()) {
      return File(targetPath);
    }

    final dir = p.dirname(targetPath);
    final ext = p.extension(targetPath);
    final baseName = p.basenameWithoutExtension(targetPath);
    var counter = 1;
    while (true) {
      final candidate = p.join(dir, '$baseName ($counter)$ext');
      if (!File(candidate).existsSync()) {
        return File(candidate);
      }
      counter++;
    }
  }

  Future<void> _startPull({String? pin}) async {
    final host = widget.device.ip;
    if (host == null || host.isEmpty) {
      setState(() {
        _stage = _PullStage.error;
        _errorText = '该设备没有可用的局域网 IP 地址';
      });
      return;
    }

    setState(() {
      _cancelled = false;
      _stage = _PullStage.connecting;
      _errorText = null;
      _statusText = '正在连接 ${widget.device.alias} ($host:${widget.device.port})…\n如果手机弹出确认请求，请在手机上点击「接受」。';
      _completedFiles = 0;
      _totalFiles = 0;
      _downloadedBytes = 0;
      _totalBytes = 0;
      _currentFileName = '';
      _lastSavedFileName = null;
    });

    final _PreparedDownload prepared;
    try {
      prepared = await _prepareDownload(
        host: host,
        port: widget.device.port,
        pin: pin,
      );
    } on _PinRequiredException catch (e) {
      if (!mounted) {
        return;
      }
      final enteredPin = await showDialog<String>(
        context: context,
        builder: (_) => PinDialog(
          obscureText: true,
          showInvalidPin: e.invalidPin,
        ),
      );
      if (!mounted) {
        return;
      }
      if (enteredPin == null) {
        setState(() {
          _stage = _PullStage.error;
          _errorText = '已取消输入 PIN';
        });
        return;
      }
      await _startPull(pin: enteredPin);
      return;
    } on _PullRejectedException catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _stage = _PullStage.error;
        _errorText = e.message;
      });
      return;
    } catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _stage = _PullStage.error;
        _errorText = e.toString();
      });
      return;
    }

    if (!mounted || _cancelled) {
      return;
    }

    if (prepared.files.isEmpty) {
      setState(() {
        _stage = _PullStage.error;
        _errorText = '对方当前没有分享任何文件';
      });
      return;
    }

    final destDir = ref.read(settingsProvider).destination ?? await getDefaultDestinationDirectory();
    if (!mounted || _cancelled) {
      return;
    }

    final totalBytes = prepared.files.fold<int>(0, (sum, file) => sum + file.size);
    setState(() {
      _destinationDir = destDir;
      _stage = _PullStage.downloading;
      _totalFiles = prepared.files.length;
      _totalBytes = totalBytes;
      _completedFiles = 0;
      _downloadedBytes = 0;
    });

    final client = await _createClient(https: prepared.https, host: host);
    _activeClient = client;
    final uiThrottle = Stopwatch()..start();

    try {
      var bytesBeforeCurrentFile = 0;
      for (var i = 0; i < prepared.files.length; i++) {
        if (_cancelled) {
          throw const _PullRejectedException('已取消拉取');
        }
        final entry = prepared.files[i];
        if (mounted) {
          setState(() {
            _currentFileName = entry.fileName;
          });
        }

        final targetFile = await _resolveUniqueSaveFile(destDir, entry.fileName);
        final uri = _buildUri(
          https: prepared.https,
          host: host,
          port: widget.device.port,
          path: '/api/localsend/v2/download',
          queryParameters: {
            'sessionId': prepared.sessionId,
            'fileId': entry.id,
          },
        );

        final request = await client.getUrl(uri);
        final response = await request.close();
        if (response.statusCode != 200) {
          final body = await response.transform(utf8.decoder).join();
          throw _PullRejectedException('下载 ${entry.fileName} 失败 (HTTP ${response.statusCode}): $body');
        }

        final sink = targetFile.openWrite();
        var fileBytes = 0;
        try {
          await for (final chunk in response) {
            if (_cancelled) {
              throw const _PullRejectedException('已取消拉取');
            }
            sink.add(chunk);
            fileBytes += chunk.length;
            if (mounted && uiThrottle.elapsedMilliseconds >= 100) {
              uiThrottle.reset();
              setState(() {
                _downloadedBytes = bytesBeforeCurrentFile + fileBytes;
              });
            }
          }
          await sink.flush();
          await sink.close();
        } catch (_) {
          try {
            await sink.close();
          } catch (_) {}
          try {
            if (targetFile.existsSync()) {
              await targetFile.delete();
            }
          } catch (_) {}
          rethrow;
        }

        if (entry.lastModified != null) {
          try {
            await targetFile.setLastModified(entry.lastModified!);
          } catch (_) {}
        }

        bytesBeforeCurrentFile += fileBytes;
        _lastSavedFileName = p.relative(targetFile.path, from: destDir);
        if (mounted) {
          setState(() {
            _completedFiles = i + 1;
            _downloadedBytes = bytesBeforeCurrentFile;
          });
        }
      }

      if (mounted) {
        setState(() {
          _stage = _PullStage.done;
        });
      }
    } on _PullRejectedException catch (e) {
      if (mounted) {
        setState(() {
          _stage = _PullStage.error;
          _errorText = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _stage = _PullStage.error;
          _errorText = '拉取中断：$e';
        });
      }
    } finally {
      client.close(force: true);
      if (identical(_activeClient, client)) {
        _activeClient = null;
      }
    }
  }

  String _formatBytes(int bytes) {
    if (bytes < 1000) {
      return '$bytes B';
    }
    if (bytes < 1000 * 1000) {
      return '${(bytes / 1000).toStringAsFixed(1)} KB';
    }
    if (bytes < 1000 * 1000 * 1000) {
      return '${(bytes / (1000 * 1000)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1000 * 1000 * 1000)).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final progress = _totalBytes > 0 ? (_downloadedBytes / _totalBytes).clamp(0.0, 1.0) : null;

    return AlertDialog(
      title: Text('从 ${widget.device.alias} 拉取文件'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_stage == _PullStage.connecting) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 16),
              Text(_statusText),
            ] else if (_stage == _PullStage.downloading) ...[
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 12),
              Text('进度：$_completedFiles / $_totalFiles 个文件'),
              if (_currentFileName.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  '当前：$_currentFileName',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.grey),
                ),
              ],
              const SizedBox(height: 4),
              Text(
                '${_formatBytes(_downloadedBytes)} / ${_formatBytes(_totalBytes)}',
                style: const TextStyle(color: Colors.grey),
              ),
            ] else if (_stage == _PullStage.done) ...[
              const Row(
                children: [
                  Icon(Icons.check_circle, color: Colors.green, size: 28),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '全部拉取完成！',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text('已保存 $_completedFiles 个文件（${_formatBytes(_downloadedBytes)}）'),
              if (_destinationDir != null) ...[
                const SizedBox(height: 6),
                SelectableText(
                  '保存位置：$_destinationDir',
                  style: const TextStyle(color: Colors.grey, fontSize: 13),
                ),
              ],
            ] else ...[
              const Row(
                children: [
                  Icon(Icons.error_outline, color: Colors.red, size: 28),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '拉取未成功',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SelectableText(_errorText ?? '未知错误'),
            ],
          ],
        ),
      ),
      actions: [
        if (_stage == _PullStage.connecting || _stage == _PullStage.downloading)
          TextButton(
            onPressed: () {
              _cancelled = true;
              _activeClient?.close(force: true);
              Navigator.of(context).pop();
            },
            child: const Text('取消'),
          ),
        if (_stage == _PullStage.error) ...[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
          FilledButton(
            onPressed: () => unawaited(_startPull()),
            child: const Text('重试'),
          ),
        ],
        if (_stage == _PullStage.done) ...[
          if (_destinationDir != null)
            TextButton.icon(
              onPressed: () async {
                await openFolder(
                  folderPath: _destinationDir!,
                  fileName: _totalFiles == 1 ? _lastSavedFileName : null,
                );
              },
              icon: const Icon(Icons.folder_open),
              label: const Text('打开文件夹'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('完成'),
          ),
        ],
      ],
    );
  }
}
