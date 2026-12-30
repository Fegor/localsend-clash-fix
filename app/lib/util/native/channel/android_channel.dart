import 'package:dart_mappable/dart_mappable.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

part 'android_channel.mapper.dart';

const _methodChannel = MethodChannel('org.localsend.localsend_app/localsend');
final _logger = Logger('AndroidSaf');

/// From Android 10 and above, we need to use the Storage Access Framework (SAF) to access files due to the scoped storage.
/// SAF itself is available from Android 4.4 (API level 19).
/// We implemented our own algorithm to build encode and decode content URIs.
/// Older versions might also work but the encoded content URI is not guaranteed to work with our algorithm.
const contentUriMinSdk = 27;

Future<PickDirectoryResult?> pickDirectoryAndroid() async {
  final result = await _methodChannel.invokeMethod<Map>('pickDirectory');
  if (result == null) {
    return null;
  }

  return PickDirectoryResultMapper.fromJson({
    'directoryUri': result['directoryUri'],
    'files': (result['files'] as List).map((e) => FileInfoMapper.fromJson((e as Map).cast<String, dynamic>())).toList(),
  });
}

Future<String?> pickDirectoryPathAndroid() async {
  final result = await _methodChannel.invokeMethod<String>('pickDirectoryPath');
  return result;
}

Future<List<FileInfo>?> pickFilesAndroid() async {
  final result = await _methodChannel.invokeMethod<List>('pickFiles');
  if (result == null) {
    return null;
  }

  return result.map((e) => FileInfoMapper.fromJson((e as Map).cast<String, dynamic>())).toList();
}

/// Returns the global "Download" directory, e.g. /storage/emulated/0/Download.
Future<String?> getDownloadsDirectoryAndroid() async {
  try {
    return await _methodChannel.invokeMethod<String>('getDownloadsDirectory');
  } catch (e) {
    _logger.warning('Could not get downloads directory', e);
    return null;
  }
}

Future<bool> getSystemAnimationsStatusAndroid() async {
  return await _methodChannel.invokeMethod('isAnimationsEnabled') ?? true;
}

/// Requests the "Nearby devices" permission gating local network access on Android 17+.
/// Returns true when granted or when running on an older Android version.
Future<bool> requestLocalNetworkPermissionAndroid() async {
  try {
    return await _methodChannel.invokeMethod<bool>('requestLocalNetworkPermission') ?? false;
  } catch (e) {
    _logger.warning('Could not request local network permission', e);
    return false;
  }
}

Future<void> openContentUri({
  required String uri,
}) async {
  _logger.info('Opening content URI: $uri');
  await _methodChannel.invokeMethod('openContentUri', {
    'uri': uri,
  });
}

Future<bool> openFolderAndroid({
  required String path,
}) async {
  try {
    final opened = await _methodChannel.invokeMethod<bool>('openFolder', {
      'path': path,
    });
    return opened ?? false;
  } catch (e) {
    _logger.warning('Could not open Android folder: $path', e);
    return false;
  }
}

/// Tells MainActivity that the Dart side is now subscribed to the share_handler media stream,
/// so share intents that were held back during app start can be replayed.
Future<void> flushPendingShareIntentsAndroid() async {
  try {
    await _methodChannel.invokeMethod('shareIntentReady');
  } catch (e) {
    _logger.warning('Could not flush pending share intents', e);
  }
}

Future<void> openGallery() async {
  _logger.info('Opening gallery');
  await _methodChannel.invokeMethod('openGallery');
}

Future<bool> hasPhotoPermissionAndroid() async {
  try {
    return await _methodChannel.invokeMethod<bool>('hasPhotoPermission') ?? false;
  } catch (e) {
    _logger.warning('Could not check photo permission', e);
    return false;
  }
}

Future<bool> requestPhotoPermissionAndroid() async {
  try {
    return await _methodChannel.invokeMethod<bool>('requestPhotoPermission') ?? false;
  } catch (e) {
    _logger.warning('Could not request photo permission', e);
    return false;
  }
}

class AndroidCameraPhoto {
  final String id;
  final String fileName;
  final int size;
  final int modifiedMillis;
  final String uri;
  final String? path;
  final bool isVideo;

  const AndroidCameraPhoto({
    required this.id,
    required this.fileName,
    required this.size,
    required this.modifiedMillis,
    required this.uri,
    required this.path,
    this.isVideo = false,
  });
}

Future<List<AndroidCameraPhoto>> listCameraPhotosAndroid({
  required int sinceMillis,
  bool includeVideos = true,
}) async {
  try {
    final result = await _methodChannel.invokeMethod<List>('listCameraPhotos', {
      'sinceMillis': sinceMillis,
      'includeVideos': includeVideos,
    });
    if (result == null) {
      return const [];
    }
    return result.map((raw) {
      final map = (raw as Map).cast<String, dynamic>();
      return AndroidCameraPhoto(
        id: map['id'] as String,
        fileName: map['fileName'] as String,
        size: (map['size'] as num).toInt(),
        modifiedMillis: (map['modifiedMillis'] as num).toInt(),
        uri: map['uri'] as String,
        path: map['path'] as String?,
        isVideo: map['isVideo'] == true,
      );
    }).toList();
  } catch (e) {
    _logger.warning('Could not list camera photos', e);
    return const [];
  }
}

Future<bool> isBatteryOptimizationIgnoredAndroid() async {
  try {
    return await _methodChannel.invokeMethod<bool>('isBatteryOptimizationIgnored') ?? true;
  } catch (e) {
    _logger.warning('Could not check battery optimization status', e);
    return true;
  }
}

Future<void> requestIgnoreBatteryOptimizationAndroid() async {
  try {
    await _methodChannel.invokeMethod<void>('requestIgnoreBatteryOptimization');
  } catch (e) {
    _logger.warning('Could not open battery optimization settings', e);
  }
}

Future<bool> requestNotificationPermissionAndroid() async {
  try {
    return await _methodChannel.invokeMethod<bool>('requestNotificationPermission') ?? true;
  } catch (e) {
    _logger.warning('Could not request notification permission', e);
    return true;
  }
}

Future<bool> startNativeAutoSyncServiceAndroid({
  required int syncPort,
  required int basePort,
  required String alias,
  required String phoneId,
  required String deviceModel,
  required String multicastGroup,
  String? trustedClientsJson,
}) async {
  try {
    final ok = await _methodChannel.invokeMethod<bool>('startNativeAutoSyncService', {
      'syncPort': syncPort,
      'basePort': basePort,
      'alias': alias,
      'phoneId': phoneId,
      'deviceModel': deviceModel,
      'multicastGroup': multicastGroup,
      'trustedClientsJson': trustedClientsJson,
    });
    return ok ?? false;
  } catch (e) {
    _logger.warning('Could not start native auto-sync keep-alive service', e);
    return false;
  }
}

Future<Map<String, dynamic>?> getNativeAutoSyncStatusAndroid() async {
  try {
    final result = await _methodChannel.invokeMethod<Map>('getNativeAutoSyncStatus');
    return result?.cast<String, dynamic>();
  } catch (e) {
    _logger.warning('Could not read native auto-sync status', e);
    return null;
  }
}

Future<bool> approveNativeSyncClientAndroid() async {
  try {
    return await _methodChannel.invokeMethod<bool>('approveNativeSyncClient') ?? false;
  } catch (e) {
    _logger.warning('Could not approve native sync client', e);
    return false;
  }
}

Future<void> rejectNativeSyncClientAndroid() async {
  try {
    await _methodChannel.invokeMethod<void>('rejectNativeSyncClient');
  } catch (e) {
    _logger.warning('Could not reject native sync client', e);
  }
}

Future<void> openOemBackgroundSettingsAndroid() async {
  try {
    await _methodChannel.invokeMethod<void>('openOemBackgroundSettings');
  } catch (e) {
    _logger.warning('Could not open OEM background settings', e);
  }
}

Future<({String? ssid, bool hasLocationPermission})> getWifiSsidAndroid() async {
  try {
    final result = await _methodChannel.invokeMethod<Map>('getWifiSsid');
    if (result == null) {
      return (ssid: null, hasLocationPermission: false);
    }
    final map = result.cast<String, dynamic>();
    final raw = (map['ssid'] as String?)?.trim();
    return (
      ssid: (raw != null && raw.isNotEmpty) ? raw : null,
      hasLocationPermission: map['hasLocationPermission'] == true,
    );
  } catch (e) {
    _logger.warning('Could not read Android Wi-Fi SSID', e);
    return (ssid: null, hasLocationPermission: false);
  }
}

Future<bool> requestLocationPermissionAndroid() async {
  try {
    final granted = await _methodChannel.invokeMethod<bool>('requestLocationPermission');
    return granted ?? false;
  } catch (e) {
    _logger.warning('Could not request Android location permission', e);
    return false;
  }
}

Future<List<String>> getSupportedAbisAndroid() async {
  try {
    final list = await _methodChannel.invokeMethod<List>('getSupportedAbis');
    return list?.cast<String>().toList() ?? const [];
  } catch (e) {
    _logger.warning('Could not read Android supported ABIs', e);
    return const [];
  }
}

Future<String?> fetchHttpsTextAndroid(String url) async {
  try {
    return await _methodChannel.invokeMethod<String>('fetchHttpsText', {'url': url});
  } catch (e) {
    _logger.warning('Android native HTTPS fetch failed', e);
    return null;
  }
}

Future<bool> downloadUpdateFileAndroid({
  required String url,
  required String savePath,
  required void Function(int receivedBytes, int totalBytes) onProgress,
}) async {
  _methodChannel.setMethodCallHandler((call) async {
    if (call.method == 'updateDownloadProgress') {
      final args = (call.arguments as Map?)?.cast<String, dynamic>();
      if (args != null) {
        final received = (args['received'] as num?)?.toInt() ?? 0;
        final total = (args['total'] as num?)?.toInt() ?? 0;
        onProgress(received, total);
      }
    }
  });
  try {
    final ok = await _methodChannel.invokeMethod<bool>('downloadUpdateFile', {
      'url': url,
      'savePath': savePath,
    });
    return ok ?? false;
  } finally {
    _methodChannel.setMethodCallHandler(null);
  }
}

@MappableClass()
class PickDirectoryResult with PickDirectoryResultMappable {
  final String directoryUri;
  final List<FileInfo> files;

  PickDirectoryResult({
    required this.directoryUri,
    required this.files,
  });
}

@MappableClass()
class FileInfo with FileInfoMappable {
  final String name;
  final int size;
  final String uri;

  /// RFC 3339 in UTC. Null when the document provider does not know it.
  final String? lastModified;

  FileInfo({
    required this.name,
    required this.size,
    required this.uri,
    required this.lastModified,
  });
}
