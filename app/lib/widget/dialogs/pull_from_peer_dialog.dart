import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/util/device_type_ext.dart';
import 'package:localsend_app/util/native/directories.dart';
import 'package:localsend_app/util/native/open_folder.dart';
import 'package:localsend_app/widget/dialogs/pin_dialog.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/util/network_interfaces.dart';
import 'package:path/path.dart' as p;
import 'package:refena_flutter/refena_flutter.dart';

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

Future<HttpClient> _createDirectLanClient({
  required bool https,
  required String host,
  Duration connectTimeout = const Duration(seconds: 6),
}) async {
  final client = HttpClient();
  client.findProxy = (_) => 'DIRECT';
  client.badCertificateCallback = (_, _, _) => true;
  client.connectionTimeout = connectTimeout;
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

Uri _buildPeerUri({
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

/// Lightweight outbound probe (`GET /api/localsend/v2/info`) to check whether a
/// nearby peer currently has files ready for pull (`download: true`), working
/// even when UDP multicast is blocked or the peer switched between HTTP/HTTPS.
Future<bool> probePeerDownloadReady({
  required String host,
  required int port,
  required bool preferHttps,
}) async {
  for (final https in [preferHttps, !preferHttps]) {
    final client = await _createDirectLanClient(
      https: https,
      host: host,
      connectTimeout: const Duration(milliseconds: 900),
    );
    try {
      final uri = _buildPeerUri(
        https: https,
        host: host,
        port: port,
        path: '/api/localsend/v2/info',
      );
      final request = await client.getUrl(uri).timeout(const Duration(milliseconds: 1200));
      final response = await request.close().timeout(const Duration(milliseconds: 1200));
      if (response.statusCode != 200) {
        continue;
      }
      final body = await response.transform(utf8.decoder).join().timeout(const Duration(milliseconds: 1200));
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic> && decoded['download'] == true) {
        return true;
      }
      return false;
    } catch (_) {
      // Try alternate scheme or report not ready.
    } finally {
      client.close(force: true);
    }
  }
  return false;
}

enum _PullStage {
  connecting,
  downloading,
  done,
  notReady,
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

class _NotReadyException implements Exception {
  final String? technicalDetail;
  const _NotReadyException([this.technicalDetail]);
}

class _PullRejectedException implements Exception {
  final String message;
  const _PullRejectedException(this.message);
}

/// Dialog that initiates an outbound HTTP/HTTPS pull from a peer hosting files
/// for download, allowing receivers behind strict inbound firewalls (such as
/// CrowdStrike) to receive files seamlessly over LAN.
class PullFromPeerDialog extends StatefulWidget {
  final Device device;
  final String? nameOverride;

  const PullFromPeerDialog({
    required this.device,
    this.nameOverride,
    super.key,
  });

  static Future<void> open({
    required BuildContext context,
    required Device device,
    String? nameOverride,
  }) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PullFromPeerDialog(
        device: device,
        nameOverride: nameOverride,
      ),
    );
  }

  @override
  State<PullFromPeerDialog> createState() => _PullFromPeerDialogState();
}

class _PullFromPeerDialogState extends State<PullFromPeerDialog> with Refena {
  _PullStage _stage = _PullStage.connecting;
  String? _errorText;
  String? _technicalDetail;
  String? _destinationDir;
  String? _lastSavedFileName;
  int _totalFiles = 0;
  int _completedFiles = 0;
  int _totalBytes = 0;
  int _downloadedBytes = 0;
  double _bytesPerSecond = 0;
  String _currentFileName = '';
  bool _cancelled = false;
  HttpClient? _activeClient;

  String get _displayName => widget.nameOverride ?? widget.device.alias;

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

  Future<_PreparedDownload> _prepareDownload({
    required String host,
    required int port,
    String? pin,
  }) async {
    // Prefer the peer's advertised protocol first (HTTPS for PullSharePage,
    // HTTP for legacy WebSharePage) and automatically fall back to the other.
    final schemes = widget.device.https ? [true, false] : [false, true];
    Object? lastError;

    for (final https in schemes) {
      if (_cancelled) {
        throw const _PullRejectedException('已取消');
      }
      final client = await _createDirectLanClient(https: https, host: host);
      _activeClient = client;
      try {
        final uri = _buildPeerUri(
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
            throw const _NotReadyException();
          }
          if (lower.contains('rejected')) {
            throw const _PullRejectedException('对方拒绝了接收请求');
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
      } on _NotReadyException {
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
      throw _NotReadyException(errorStr);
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
      _technicalDetail = null;
      _completedFiles = 0;
      _totalFiles = 0;
      _downloadedBytes = 0;
      _totalBytes = 0;
      _bytesPerSecond = 0;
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
    } on _NotReadyException catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _stage = _PullStage.notReady;
        _technicalDetail = e.technicalDetail;
      });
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
        _stage = _PullStage.notReady;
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

    final client = await _createDirectLanClient(https: prepared.https, host: host);
    _activeClient = client;
    final uiThrottle = Stopwatch()..start();
    final totalWatch = Stopwatch()..start();

    try {
      var bytesBeforeCurrentFile = 0;
      for (var i = 0; i < prepared.files.length; i++) {
        if (_cancelled) {
          throw const _PullRejectedException('已取消接收');
        }
        final entry = prepared.files[i];
        if (mounted) {
          setState(() {
            _currentFileName = entry.fileName;
          });
        }

        final targetFile = await _resolveUniqueSaveFile(destDir, entry.fileName);
        final uri = _buildPeerUri(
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
              throw const _PullRejectedException('已取消接收');
            }
            sink.add(chunk);
            fileBytes += chunk.length;
            if (mounted && uiThrottle.elapsedMilliseconds >= 100) {
              uiThrottle.reset();
              final downloaded = bytesBeforeCurrentFile + fileBytes;
              final elapsedSec = totalWatch.elapsedMilliseconds / 1000.0;
              setState(() {
                _downloadedBytes = downloaded;
                _bytesPerSecond = elapsedSec > 0.1 ? downloaded / elapsedSec : 0;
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
          final elapsedSec = totalWatch.elapsedMilliseconds / 1000.0;
          setState(() {
            _completedFiles = i + 1;
            _downloadedBytes = bytesBeforeCurrentFile;
            _bytesPerSecond = elapsedSec > 0.1 ? bytesBeforeCurrentFile / elapsedSec : 0;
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
          _errorText = '接收中断：$e';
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
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final progress = _totalBytes > 0 ? (_downloadedBytes / _totalBytes).clamp(0.0, 1.0) : null;
    final percentText = progress != null ? '${(progress * 100).round()}%' : '';

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: _stage == _PullStage.done
                          ? Colors.green.withValues(alpha: 0.14)
                          : _stage == _PullStage.error
                          ? colors.errorContainer
                          : colors.primaryContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      _stage == _PullStage.done
                          ? Icons.check_rounded
                          : _stage == _PullStage.error
                          ? Icons.error_outline_rounded
                          : widget.device.deviceType.icon,
                      color: _stage == _PullStage.done
                          ? Colors.green
                          : _stage == _PullStage.error
                          ? colors.onErrorContainer
                          : colors.onPrimaryContainer,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _stage == _PullStage.done ? '接收完成' : '从 $_displayName 接收',
                          style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${widget.device.ip ?? ''}:${widget.device.port}',
                          style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              if (_stage == _PullStage.connecting) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: const LinearProgressIndicator(minHeight: 6),
                ),
                const SizedBox(height: 14),
                Text(
                  '正在连接 $_displayName…',
                  style: textTheme.bodyMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  '如果对方未开启自动放行，请在手机上点击「接受」。',
                  style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                ),
              ] else if (_stage == _PullStage.downloading) ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '$_completedFiles / $_totalFiles 个文件',
                      style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      percentText,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colors.primary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(value: progress, minHeight: 8),
                ),
                const SizedBox(height: 12),
                if (_currentFileName.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.insert_drive_file_outlined, size: 16, color: colors.onSurfaceVariant),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _currentFileName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${_formatBytes(_downloadedBytes)} / ${_formatBytes(_totalBytes)}',
                      style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                    ),
                    if (_bytesPerSecond > 0)
                      Text(
                        '${_formatBytes(_bytesPerSecond.round())}/s',
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.primary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                  ],
                ),
              ] else if (_stage == _PullStage.done) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '已保存 $_completedFiles 个文件（${_formatBytes(_downloadedBytes)}）',
                        style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                      ),
                      if (_destinationDir != null) ...[
                        const SizedBox(height: 6),
                        SelectableText(
                          _destinationDir!,
                          style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ],
                  ),
                ),
              ] else if (_stage == _PullStage.notReady) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$_displayName 尚未准备好待拉取的文件',
                        style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '1. 在手机 LocalSend「发送」页选好照片\n2. 点击「供对方拉取」（或旧版点击齿轮 → 通过链接分享）\n3. 保持在该页面，然后点下方「重试」',
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.5,
                        ),
                      ),
                      if (_technicalDetail != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _technicalDetail!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant.withValues(alpha: 0.7),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ] else ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colors.errorContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: SelectableText(
                    _errorText ?? '未知错误',
                    style: textTheme.bodySmall?.copyWith(color: colors.onErrorContainer),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (_stage == _PullStage.connecting || _stage == _PullStage.downloading)
                    TextButton(
                      onPressed: () {
                        _cancelled = true;
                        _activeClient?.close(force: true);
                        Navigator.of(context).pop();
                      },
                      child: const Text('取消'),
                    ),
                  if (_stage == _PullStage.notReady || _stage == _PullStage.error) ...[
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('关闭'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: () => unawaited(_startPull()),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('重试'),
                    ),
                  ],
                  if (_stage == _PullStage.done) ...[
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('完成'),
                    ),
                    if (_destinationDir != null) ...[
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: () async {
                          await openFolder(
                            folderPath: _destinationDir!,
                            fileName: _totalFiles == 1 ? _lastSavedFileName : null,
                          );
                        },
                        icon: const Icon(Icons.folder_open_rounded, size: 18),
                        label: const Text('打开文件夹'),
                      ),
                    ],
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
