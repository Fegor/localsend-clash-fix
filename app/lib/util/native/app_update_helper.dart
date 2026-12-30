import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/config/landrop_design.dart';
import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:localsend_app/provider/version_provider.dart';
import 'package:localsend_app/util/native/channel/android_channel.dart';
import 'package:localsend_app/util/native/exit_helper.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:open_file/open_file.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:refena_flutter/refena_flutter.dart';

const _releaseApiUrl = 'https://api.github.com/repos/Fegor/localsend-clash-fix/releases/latest';

const _allowedHosts = <String>{
  'api.github.com',
  'github.com',
  'objects.githubusercontent.com',
  'release-assets.githubusercontent.com',
};

class LanDropReleaseInfo {
  final String version;
  final String tagName;
  final String releaseNotes;
  final String assetName;
  final String downloadUrl;
  final int assetSizeBytes;

  const LanDropReleaseInfo({
    required this.version,
    required this.tagName,
    required this.releaseNotes,
    required this.assetName,
    required this.downloadUrl,
    required this.assetSizeBytes,
  });
}

class LanDropUpdateCheckResult {
  final String currentVersion;
  final LanDropReleaseInfo? latest;
  final bool hasUpdate;
  final String? error;

  const LanDropUpdateCheckResult({
    required this.currentVersion,
    required this.latest,
    required this.hasUpdate,
    this.error,
  });
}

bool _isAllowedUpdateUrl(Uri uri) {
  if (uri.scheme != 'https') {
    return false;
  }
  final host = uri.host.toLowerCase();
  return _allowedHosts.contains(host) || host.endsWith('.githubusercontent.com');
}

String _normalizeVersion(String raw) {
  final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '');
  final match = RegExp(r'^(\d+\.\d+\.\d+)').firstMatch(cleaned);
  return match?.group(1) ?? cleaned;
}

int compareSemVer(String a, String b) {
  final pa = _normalizeVersion(a).split('.').map((e) => int.tryParse(e) ?? 0).toList();
  final pb = _normalizeVersion(b).split('.').map((e) => int.tryParse(e) ?? 0).toList();
  while (pa.length < 3) {
    pa.add(0);
  }
  while (pb.length < 3) {
    pb.add(0);
  }
  for (int i = 0; i < 3; i++) {
    if (pa[i] != pb[i]) {
      return pa[i].compareTo(pb[i]);
    }
  }
  return 0;
}

Future<String> _fetchReleaseJson() async {
  if (checkPlatform([TargetPlatform.android])) {
    final nativeBody = await fetchHttpsTextAndroid(_releaseApiUrl);
    if (nativeBody != null && nativeBody.isNotEmpty) {
      return nativeBody;
    }
  }

  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..findProxy = HttpClient.findProxyFromEnvironment;
  try {
    final uri = Uri.parse(_releaseApiUrl);
    final req = await client.getUrl(uri);
    req.headers.set(HttpHeaders.userAgentHeader, 'LanDrop-Updater');
    req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    final res = await req.close().timeout(const Duration(seconds: 20));
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) {
      throw HttpException('GitHub API returned HTTP ${res.statusCode}');
    }
    return body;
  } finally {
    client.close(force: true);
  }
}

Future<LanDropUpdateCheckResult> checkForLanDropUpdate({required String currentVersion}) async {
  try {
    final raw = await _fetchReleaseJson();
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final tagName = (json['tag_name'] as String? ?? '').trim();
    final latestVersion = _normalizeVersion(tagName);
    if (latestVersion.isEmpty) {
      return LanDropUpdateCheckResult(
        currentVersion: currentVersion,
        latest: null,
        hasUpdate: false,
        error: 'Could not read latest release version.',
      );
    }

    final assets = (json['assets'] as List? ?? const []).whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    Map<String, dynamic>? matchedAsset;

    if (checkPlatform([TargetPlatform.windows])) {
      for (final asset in assets) {
        final name = (asset['name'] as String? ?? '').toLowerCase();
        if (name.endsWith('-windows-setup.exe') || name.endsWith('-setup.exe')) {
          matchedAsset = asset;
          break;
        }
      }
    } else if (checkPlatform([TargetPlatform.android])) {
      final abis = await getSupportedAbisAndroid();
      final preferred = abis.isNotEmpty ? abis : const ['arm64-v8a', 'armeabi-v7a', 'x86_64'];
      for (final abi in preferred) {
        final needle = '${abi.toLowerCase()}.apk';
        for (final asset in assets) {
          final name = (asset['name'] as String? ?? '').toLowerCase();
          if (name.endsWith(needle)) {
            matchedAsset = asset;
            break;
          }
        }
        if (matchedAsset != null) {
          break;
        }
      }
    }

    final hasUpdate = compareSemVer(latestVersion, currentVersion) > 0;
    if (matchedAsset == null) {
      return LanDropUpdateCheckResult(
        currentVersion: currentVersion,
        latest: null,
        hasUpdate: false,
        error: hasUpdate ? 'New version v$latestVersion found, but no matching installer asset was published.' : null,
      );
    }

    final downloadUrl = (matchedAsset['browser_download_url'] as String? ?? '').trim();
    final parsedUri = Uri.tryParse(downloadUrl);
    if (parsedUri == null || !_isAllowedUpdateUrl(parsedUri)) {
      return LanDropUpdateCheckResult(
        currentVersion: currentVersion,
        latest: null,
        hasUpdate: false,
        error: 'Blocked unexpected download host.',
      );
    }

    final release = LanDropReleaseInfo(
      version: latestVersion,
      tagName: tagName,
      releaseNotes: (json['body'] as String? ?? '').trim(),
      assetName: matchedAsset['name'] as String? ?? 'LanDrop-Update',
      downloadUrl: downloadUrl,
      assetSizeBytes: (matchedAsset['size'] as num?)?.toInt() ?? 0,
    );

    return LanDropUpdateCheckResult(
      currentVersion: currentVersion,
      latest: release,
      hasUpdate: hasUpdate,
    );
  } catch (e) {
    return LanDropUpdateCheckResult(
      currentVersion: currentVersion,
      latest: null,
      hasUpdate: false,
      error: 'Unable to reach GitHub Releases ($e)',
    );
  }
}

Future<String> _downloadUpdatePackage({
  required LanDropReleaseInfo release,
  required void Function(int receivedBytes, int totalBytes) onProgress,
}) async {
  final dir = await getTemporaryDirectory();
  final safeName = release.assetName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  final destPath = p.join(dir.path, safeName);
  final destFile = File(destPath);
  if (await destFile.exists()) {
    await destFile.delete();
  }

  if (checkPlatform([TargetPlatform.android])) {
    final downloaded = await downloadUpdateFileAndroid(
      url: release.downloadUrl,
      savePath: destPath,
      onProgress: onProgress,
    );
    if (!downloaded) {
      throw const HttpException('Android update download failed');
    }
    return destPath;
  }

  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..findProxy = HttpClient.findProxyFromEnvironment;
  try {
    Uri currentUri = Uri.parse(release.downloadUrl);
    HttpClientResponse? finalRes;

    for (int hop = 0; hop < 6; hop++) {
      if (!_isAllowedUpdateUrl(currentUri)) {
        throw HttpException('Blocked redirect host: ${currentUri.host}');
      }
      final req = await client.getUrl(currentUri);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.userAgentHeader, 'LanDrop-Updater');
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.isRedirect) {
        final location = res.headers.value(HttpHeaders.locationHeader);
        await res.drain<void>();
        if (location == null || location.isEmpty) {
          throw const HttpException('Redirect missing Location header');
        }
        currentUri = currentUri.resolve(location);
        continue;
      }
      finalRes = res;
      break;
    }

    if (finalRes == null || finalRes.statusCode != 200) {
      throw HttpException('Download failed with HTTP ${finalRes?.statusCode ?? 'unknown'}');
    }

    final total = finalRes.contentLength > 0 ? finalRes.contentLength : release.assetSizeBytes;
    int received = 0;
    final sink = destFile.openWrite();
    try {
      await for (final chunk in finalRes) {
        sink.add(chunk);
        received += chunk.length;
        onProgress(received, total);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    if (received < 1024 * 100) {
      throw const HttpException('Downloaded file looks incomplete');
    }
    return destPath;
  } finally {
    client.close(force: true);
  }
}

Future<void> _installDownloadedPackage({
  required String filePath,
  required bool isPortableWindows,
}) async {
  if (checkPlatform([TargetPlatform.windows])) {
    final args = isPortableWindows
        ? const <String>[]
        : const <String>['/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-', '/CLOSEAPPLICATIONS'];
    await Process.start(
      filePath,
      args,
      mode: ProcessStartMode.detached,
    );
    await exitApp();
    return;
  }

  if (checkPlatform([TargetPlatform.android])) {
    final result = await OpenFile.open(
      filePath,
      type: 'application/vnd.android.package-archive',
    );
    if (result.type != ResultType.done) {
      throw Exception(result.message.isNotEmpty ? result.message : 'Could not launch Android package installer');
    }
  }
}

/// Opens the Apple frosted manual update dialog triggered strictly by user tap.
Future<void> showLanDropUpdateDialog(BuildContext context) async {
  final ref = context.ref;
  final currentVersion = ref
      .read(versionProvider)
      .maybeWhen(
        data: (v) => v.version,
        orElse: () => '2.1.0',
      );
  final isPortableWindows = checkPlatform([TargetPlatform.windows]) && ref.read(persistenceProvider).isPortableMode();

  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierColor: Colors.black.withValues(alpha: 0.36),
    builder: (dialogContext) => _LanDropUpdateDialog(
      currentVersion: currentVersion,
      isPortableWindows: isPortableWindows,
    ),
  );
}

class _LanDropUpdateDialog extends StatefulWidget {
  final String currentVersion;
  final bool isPortableWindows;

  const _LanDropUpdateDialog({
    required this.currentVersion,
    required this.isPortableWindows,
  });

  @override
  State<_LanDropUpdateDialog> createState() => _LanDropUpdateDialogState();
}

class _LanDropUpdateDialogState extends State<_LanDropUpdateDialog> {
  bool _checking = true;
  bool _downloading = false;
  bool _installing = false;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  LanDropUpdateCheckResult? _result;
  String? _installError;

  @override
  void initState() {
    super.initState();
    unawaited(_runCheck());
  }

  Future<void> _runCheck() async {
    setState(() {
      _checking = true;
      _installError = null;
    });
    final res = await checkForLanDropUpdate(currentVersion: widget.currentVersion);
    if (!mounted) {
      return;
    }
    setState(() {
      _checking = false;
      _result = res;
    });
  }

  Future<void> _downloadAndInstall(LanDropReleaseInfo release) async {
    setState(() {
      _downloading = true;
      _installing = false;
      _installError = null;
      _receivedBytes = 0;
      _totalBytes = release.assetSizeBytes;
    });
    try {
      final path = await _downloadUpdatePackage(
        release: release,
        onProgress: (received, total) {
          if (!mounted) {
            return;
          }
          setState(() {
            _receivedBytes = received;
            _totalBytes = total > 0 ? total : release.assetSizeBytes;
          });
        },
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _downloading = false;
        _installing = true;
      });
      await _installDownloadedPackage(
        filePath: path,
        isPortableWindows: widget.isPortableWindows,
      );
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _downloading = false;
        _installing = false;
        _installError = '$e';
      });
    }
  }

  String _formatMb(int bytes) {
    if (bytes <= 0) {
      return '0.0 MB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    final result = _result;
    final latest = result?.latest;
    final progress = (_totalBytes > 0) ? (_receivedBytes / _totalBytes).clamp(0.0, 1.0) : null;

    return PopScope(
      canPop: !_downloading && !_installing,
      child: Dialog(
        backgroundColor: c.cardElevated,
        elevation: 16,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: c.borderHairline),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    LanDropIconBadge(
                      icon: Icons.system_update_alt_rounded,
                      backgroundColor: c.accentSoft,
                      iconColor: c.accent,
                      size: 40,
                      iconSize: 21,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Software Update',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                              color: c.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            'Current version v${widget.currentVersion}',
                            style: TextStyle(fontSize: 12, color: c.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (_checking)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2.2, color: c.accent),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Checking GitHub Releases…',
                          style: TextStyle(fontSize: 13, color: c.textSecondary),
                        ),
                      ],
                    ),
                  )
                else if (_downloading || _installing)
                  LanDropCard(
                    borderRadius: 14,
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _installing
                                    ? (checkPlatform([TargetPlatform.windows]) ? 'Installing & restarting LanDrop…' : 'Opening Android installer…')
                                    : 'Downloading v${latest?.version ?? ''}…',
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.textPrimary),
                              ),
                            ),
                            if (!_installing)
                              Text(
                                '${_formatMb(_receivedBytes)} / ${_formatMb(_totalBytes)}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: c.textSecondary,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: _installing ? null : progress,
                            minHeight: 5,
                            backgroundColor: c.controlBg,
                            valueColor: AlwaysStoppedAnimation<Color>(c.accent),
                          ),
                        ),
                      ],
                    ),
                  )
                else if (_installError != null)
                  LanDropCard(
                    borderRadius: 14,
                    color: c.dangerSoft,
                    borderColor: c.dangerText.withValues(alpha: 0.25),
                    child: Text(
                      'Update failed: $_installError',
                      style: TextStyle(fontSize: 12.5, color: c.dangerText),
                    ),
                  )
                else if (result?.error != null)
                  LanDropCard(
                    borderRadius: 14,
                    color: c.orangeSoft,
                    borderColor: c.orange.withValues(alpha: 0.28),
                    child: Text(
                      result!.error!,
                      style: TextStyle(fontSize: 12.5, color: c.orangeText),
                    ),
                  )
                else if (result != null && result.hasUpdate && latest != null)
                  LanDropCard(
                    borderRadius: 14,
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                              decoration: BoxDecoration(
                                color: c.accentSoft,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'v${widget.currentVersion} → v${latest.version}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: c.accent,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                            const Spacer(),
                            if (latest.assetSizeBytes > 0)
                              Text(
                                _formatMb(latest.assetSizeBytes),
                                style: TextStyle(fontSize: 11.5, color: c.textTertiary),
                              ),
                          ],
                        ),
                        if (latest.releaseNotes.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 140),
                            child: SingleChildScrollView(
                              child: Text(
                                latest.releaseNotes,
                                style: TextStyle(fontSize: 12, color: c.textSecondary, height: 1.45),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  )
                else
                  LanDropCard(
                    borderRadius: 14,
                    color: c.greenSoft,
                    borderColor: c.green.withValues(alpha: 0.26),
                    child: Row(
                      children: [
                        Icon(Icons.check_circle_rounded, size: 19, color: c.greenText),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'LanDrop is up to date (v${widget.currentVersion}).',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.greenText),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (!_downloading && !_installing)
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text((result?.hasUpdate ?? false) ? 'Later' : 'Close'),
                      ),
                    if (!_checking && !_downloading && !_installing && (result?.error != null || _installError != null)) ...[
                      const SizedBox(width: 8),
                      LanDropTintedPill(
                        label: 'Retry',
                        icon: Icons.refresh_rounded,
                        onPressed: _runCheck,
                      ),
                    ],
                    if (!_checking && !_downloading && !_installing && (result?.hasUpdate ?? false) && latest != null) ...[
                      const SizedBox(width: 8),
                      LanDropPrimaryPill(
                        label: 'Download & Install',
                        icon: Icons.download_rounded,
                        onPressed: () => unawaited(_downloadAndInstall(latest)),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
