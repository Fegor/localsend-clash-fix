import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:localsend_app/provider/device_info_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/scan_facade.dart';
import 'package:localsend_app/provider/security_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/util/native/channel/android_channel.dart';
import 'package:localsend_app/util/native/directories.dart';
import 'package:localsend_app/util/native/tray_helper.dart';
import 'package:localsend_app/util/native/windows_notify_helper.dart';
import 'package:localsend_isolates/constants.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/util/network_interfaces.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:refena_flutter/refena_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _logger = Logger('AutoPhotoSync');

const _prefTrustedClientsKey = 'ls_auto_sync_trusted_clients_v1';
const _prefClientTokenKey = 'ls_auto_sync_client_token_v1';
const _prefDesktopLedgerKey = 'ls_auto_sync_desktop_ledger_v1';
const _prefOrganizeByDateKey = 'ls_auto_sync_organize_by_date_v1';
const _prefSyncVideosKey = 'ls_auto_sync_include_videos_v1';

const _headerClientId = 'x-localsend-client-id';
const _headerClientAlias = 'x-localsend-client-alias';
const _headerSyncToken = 'x-localsend-sync-token';

class PendingSyncPairing {
  final String clientId;
  final String alias;
  final String token;
  final String remoteIp;

  const PendingSyncPairing({
    required this.clientId,
    required this.alias,
    required this.token,
    required this.remoteIp,
  });
}

class UnpairedPhoneCandidate {
  final String fingerprint;
  final String alias;
  final String ip;

  const UnpairedPhoneCandidate({
    required this.fingerprint,
    required this.alias,
    required this.ip,
  });
}

class AutoPhotoSyncState {
  final bool running;
  final bool isAndroidServer;
  final bool hasPhotoPermission;
  final bool hasLocationPermission;
  final bool batteryOptimizationIgnored;
  final bool pcConnected;
  final String? connectedPeerAlias;
  final String? wifiSsid;
  final bool organizeByDate;
  final bool syncVideos;
  final bool isSyncing;
  final int currentBatchIndex;
  final int currentBatchTotal;
  final String currentFileName;
  final int totalSyncedCount;
  final int lastBatchCount;
  final int trustedClientCount;
  final List<String> onlinePhoneAliases;
  final List<String> boundPhoneAliases;
  final List<UnpairedPhoneCandidate> unpairedPhones;
  final String? lastPeerAlias;
  final DateTime? lastSyncedAt;
  final String? waitingApprovalPhoneAlias;
  final PendingSyncPairing? pendingPairing;
  final String? notice;

  const AutoPhotoSyncState({
    this.running = false,
    this.isAndroidServer = false,
    this.hasPhotoPermission = true,
    this.hasLocationPermission = true,
    this.batteryOptimizationIgnored = true,
    this.pcConnected = false,
    this.connectedPeerAlias,
    this.wifiSsid,
    this.organizeByDate = true,
    this.syncVideos = true,
    this.isSyncing = false,
    this.currentBatchIndex = 0,
    this.currentBatchTotal = 0,
    this.currentFileName = '',
    this.totalSyncedCount = 0,
    this.lastBatchCount = 0,
    this.trustedClientCount = 0,
    this.onlinePhoneAliases = const [],
    this.boundPhoneAliases = const [],
    this.unpairedPhones = const [],
    this.lastPeerAlias,
    this.lastSyncedAt,
    this.waitingApprovalPhoneAlias,
    this.pendingPairing,
    this.notice,
  });

  AutoPhotoSyncState copyWith({
    bool? running,
    bool? isAndroidServer,
    bool? hasPhotoPermission,
    bool? hasLocationPermission,
    bool? batteryOptimizationIgnored,
    bool? pcConnected,
    String? connectedPeerAlias,
    bool clearConnectedPeerAlias = false,
    String? wifiSsid,
    bool clearWifiSsid = false,
    bool? organizeByDate,
    bool? syncVideos,
    bool? isSyncing,
    int? currentBatchIndex,
    int? currentBatchTotal,
    String? currentFileName,
    int? totalSyncedCount,
    int? lastBatchCount,
    int? trustedClientCount,
    List<String>? onlinePhoneAliases,
    List<String>? boundPhoneAliases,
    List<UnpairedPhoneCandidate>? unpairedPhones,
    String? lastPeerAlias,
    DateTime? lastSyncedAt,
    String? waitingApprovalPhoneAlias,
    bool clearWaitingApproval = false,
    PendingSyncPairing? pendingPairing,
    bool clearPendingPairing = false,
    String? notice,
    bool clearNotice = false,
  }) {
    return AutoPhotoSyncState(
      running: running ?? this.running,
      isAndroidServer: isAndroidServer ?? this.isAndroidServer,
      hasPhotoPermission: hasPhotoPermission ?? this.hasPhotoPermission,
      hasLocationPermission: hasLocationPermission ?? this.hasLocationPermission,
      batteryOptimizationIgnored: batteryOptimizationIgnored ?? this.batteryOptimizationIgnored,
      pcConnected: pcConnected ?? this.pcConnected,
      connectedPeerAlias: clearConnectedPeerAlias ? null : (connectedPeerAlias ?? this.connectedPeerAlias),
      wifiSsid: clearWifiSsid ? null : (wifiSsid ?? this.wifiSsid),
      organizeByDate: organizeByDate ?? this.organizeByDate,
      syncVideos: syncVideos ?? this.syncVideos,
      isSyncing: isSyncing ?? this.isSyncing,
      currentBatchIndex: currentBatchIndex ?? this.currentBatchIndex,
      currentBatchTotal: currentBatchTotal ?? this.currentBatchTotal,
      currentFileName: currentFileName ?? this.currentFileName,
      totalSyncedCount: totalSyncedCount ?? this.totalSyncedCount,
      lastBatchCount: lastBatchCount ?? this.lastBatchCount,
      trustedClientCount: trustedClientCount ?? this.trustedClientCount,
      onlinePhoneAliases: onlinePhoneAliases ?? this.onlinePhoneAliases,
      boundPhoneAliases: boundPhoneAliases ?? this.boundPhoneAliases,
      unpairedPhones: unpairedPhones ?? this.unpairedPhones,
      lastPeerAlias: lastPeerAlias ?? this.lastPeerAlias,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      waitingApprovalPhoneAlias: clearWaitingApproval ? null : (waitingApprovalPhoneAlias ?? this.waitingApprovalPhoneAlias),
      pendingPairing: clearPendingPairing ? null : (pendingPairing ?? this.pendingPairing),
      notice: clearNotice ? null : (notice ?? this.notice),
    );
  }
}

class _TrackedPhone {
  final String fingerprint;
  String alias;
  String lastIp;
  int basePort;
  int baselineMillis;
  final List<String> syncedIds;

  _TrackedPhone({
    required this.fingerprint,
    required this.alias,
    required this.lastIp,
    required this.basePort,
    required this.baselineMillis,
    required this.syncedIds,
  });

  Map<String, dynamic> toJson() => {
    'fingerprint': fingerprint,
    'alias': alias,
    'lastIp': lastIp,
    'basePort': basePort,
    'baselineMillis': baselineMillis,
    'syncedIds': syncedIds,
  };

  factory _TrackedPhone.fromJson(Map<String, dynamic> json) {
    final rawPort = (json['basePort'] as num?)?.toInt();
    final migratedPort = (rawPort == null || rawPort == 53317) ? defaultPort : rawPort;
    return _TrackedPhone(
      fingerprint: json['fingerprint'] as String,
      alias: json['alias'] as String? ?? 'Phone',
      lastIp: json['lastIp'] as String? ?? '',
      basePort: migratedPort,
      baselineMillis: (json['baselineMillis'] as num?)?.toInt() ?? DateTime.now().subtract(const Duration(hours: 24)).millisecondsSinceEpoch,
      syncedIds: (json['syncedIds'] as List?)?.cast<String>().toList() ?? <String>[],
    );
  }
}

class _SyncCandidate {
  final String fingerprint;
  final String alias;
  final String ip;
  final int syncPort;
  final int basePort;

  const _SyncCandidate({
    required this.fingerprint,
    required this.alias,
    required this.ip,
    required this.syncPort,
    required this.basePort,
  });
}

final autoPhotoSyncProvider = NotifierProvider<AutoPhotoSyncNotifier, AutoPhotoSyncState>((ref) {
  return AutoPhotoSyncNotifier();
});

/// Zero-touch LAN photo sync built directly into LocalSend:
/// - Android runs a persistent background TLS server on `port + 1` (53318) with
///   ForegroundService keep-alive and one-time pairing approval.
/// - Desktop (Windows/macOS/Linux) silently polls & pulls new DCIM photos via
///   outbound LAN connections (bypassing inbound firewalls like CrowdStrike and
///   proxy/TUN adapters like Clash Verge) straight into the configured save folder.
class AutoPhotoSyncNotifier extends Notifier<AutoPhotoSyncState> {
  // Android native keep-alive service UI sync fields
  Timer? _androidStatusTimer;
  StreamSubscription? _settingsSub;

  // Desktop client fields
  String? _clientToken;
  final Map<String, _TrackedPhone> _trackedPhones = {};
  String? _pairingTargetFingerprint;
  Timer? _pollTimer;
  StreamSubscription? _deviceSub;
  bool _syncInFlight = false;
  int _idleTicksWithoutReachablePhone = 0;

  @override
  AutoPhotoSyncState init() => const AutoPhotoSyncState();

  Future<void> start() async {
    if (kIsWeb || state.running) {
      return;
    }

    if (Platform.isAndroid) {
      await _startAndroidServer();
    } else if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      await _startDesktopSync();
    }
  }

  // ---------------------------------------------------------------------------
  // Android Side: Pure Native Kotlin Keep-Alive Service (:53318)
  // ---------------------------------------------------------------------------

  Future<void> _startAndroidServer() async {
    // Request notification permission first so the persistent keep-alive
    // notification is visible (required by ColorOS / Android 13+ to avoid freezing).
    await requestNotificationPermissionAndroid();

    var hasPerm = await hasPhotoPermissionAndroid();
    if (!hasPerm) {
      hasPerm = await requestPhotoPermissionAndroid();
    }

    await _pushConfigToNativeAndroidService(includeLegacyTrusted: true);

    final batteryIgnored = await isBatteryOptimizationIgnoredAndroid();

    state = state.copyWith(
      running: true,
      isAndroidServer: true,
      hasPhotoPermission: hasPerm,
      batteryOptimizationIgnored: batteryIgnored,
    );

    await _pollNativeAndroidStatus();

    _androidStatusTimer?.cancel();
    _androidStatusTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(_pollNativeAndroidStatus());
    });

    await _settingsSub?.cancel();
    _settingsSub = ref.stream(settingsProvider).listen((event) {
      if (event.prev.alias != event.next.alias || event.prev.port != event.next.port || event.prev.multicastGroup != event.next.multicastGroup) {
        unawaited(_pushConfigToNativeAndroidService(includeLegacyTrusted: false));
      }
    });
  }

  Future<void> _pushConfigToNativeAndroidService({required bool includeLegacyTrusted}) async {
    final settings = ref.read(settingsProvider);
    final security = ref.read(securityProvider);
    final deviceInfo = ref.read(deviceInfoProvider);

    String? legacyTrustedJson;
    if (includeLegacyTrusted) {
      try {
        final prefs = await SharedPreferences.getInstance();
        legacyTrustedJson = prefs.getString(_prefTrustedClientsKey);
      } catch (_) {}
    }

    await startNativeAutoSyncServiceAndroid(
      syncPort: settings.port + 1,
      basePort: settings.port,
      alias: settings.alias,
      phoneId: security.certificateHash,
      deviceModel: deviceInfo.deviceModel ?? 'Android',
      multicastGroup: settings.multicastGroup,
      trustedClientsJson: legacyTrustedJson,
    );
  }

  Future<void> _pollNativeAndroidStatus() async {
    if (kIsWeb || !Platform.isAndroid) {
      return;
    }
    final snapshot = await getNativeAutoSyncStatusAndroid();
    if (snapshot == null) {
      return;
    }

    final rawPending = snapshot['pendingPairing'];
    PendingSyncPairing? pending;
    if (rawPending is Map) {
      final pMap = rawPending.cast<String, dynamic>();
      final cid = pMap['clientId'] as String?;
      final token = pMap['token'] as String?;
      if (cid != null && token != null) {
        pending = PendingSyncPairing(
          clientId: cid,
          alias: (pMap['alias'] as String?) ?? 'Windows PC',
          token: token,
          remoteIp: (pMap['remoteIp'] as String?) ?? '',
        );
      }
    }

    final syncedCount = (snapshot['totalSyncedCount'] as num?)?.toInt() ?? state.totalSyncedCount;
    final trustedCount = (snapshot['trustedClientCount'] as num?)?.toInt() ?? state.trustedClientCount;
    final hasPerm = snapshot['hasPhotoPermission'] == true;
    final pcConnected = snapshot['pcConnected'] == true;
    final connectedPeerAlias = snapshot['connectedPeerAlias'] as String?;
    final peerAlias = snapshot['lastPeerAlias'] as String?;
    final lastAtMs = (snapshot['lastSyncedAtMillis'] as num?)?.toInt() ?? 0;
    final lastFile = (snapshot['lastFileName'] as String?) ?? state.currentFileName;

    final wifiInfo = await getWifiSsidAndroid();
    final resolvedSsid = wifiInfo.ssid ?? (snapshot['wifiSsid'] as String?);

    state = state.copyWith(
      running: true,
      isAndroidServer: true,
      hasPhotoPermission: hasPerm,
      hasLocationPermission: wifiInfo.hasLocationPermission,
      pcConnected: pcConnected,
      connectedPeerAlias: connectedPeerAlias,
      clearConnectedPeerAlias: !pcConnected || connectedPeerAlias == null,
      wifiSsid: resolvedSsid,
      clearWifiSsid: resolvedSsid == null,
      trustedClientCount: trustedCount,
      totalSyncedCount: syncedCount,
      lastPeerAlias: peerAlias ?? state.lastPeerAlias,
      lastSyncedAt: lastAtMs > 0 ? DateTime.fromMillisecondsSinceEpoch(lastAtMs) : state.lastSyncedAt,
      currentFileName: lastFile,
      pendingPairing: pending,
      clearPendingPairing: pending == null,
    );
  }

  Future<void> refreshAndroidBatteryStatus() async {
    if (kIsWeb || !Platform.isAndroid) {
      return;
    }
    final ignored = await isBatteryOptimizationIgnoredAndroid();
    state = state.copyWith(batteryOptimizationIgnored: ignored);
    // Also ensure the native service is alive whenever returning to the app.
    await _pushConfigToNativeAndroidService(includeLegacyTrusted: false);
    await _pollNativeAndroidStatus();
  }

  Future<void> requestAndroidBatteryExemption() async {
    if (kIsWeb || !Platform.isAndroid) {
      return;
    }
    await requestIgnoreBatteryOptimizationAndroid();
    await Future<void>.delayed(const Duration(milliseconds: 800));
    await refreshAndroidBatteryStatus();
  }

  Future<void> openOemBackgroundSettings() async {
    if (kIsWeb || !Platform.isAndroid) {
      return;
    }
    await openOemBackgroundSettingsAndroid();
  }

  Future<void> requestAndroidLocationForWifiName() async {
    if (kIsWeb || !Platform.isAndroid) {
      return;
    }
    await requestLocationPermissionAndroid();
    await _pollNativeAndroidStatus();
  }

  Future<void> setOrganizeByDate(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefOrganizeByDateKey, enabled);
    state = state.copyWith(organizeByDate: enabled);
  }

  Future<void> setSyncVideos(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefSyncVideosKey, enabled);
    state = state.copyWith(syncVideos: enabled);
  }

  Future<void> requestAndroidPhotoPermission() async {
    if (kIsWeb || !Platform.isAndroid) {
      return;
    }
    final granted = await requestPhotoPermissionAndroid();
    state = state.copyWith(hasPhotoPermission: granted);
  }

  Future<void> approvePendingClient() async {
    final pending = state.pendingPairing;
    if (pending == null) {
      return;
    }
    await approveNativeSyncClientAndroid();

    var hasPerm = await hasPhotoPermissionAndroid();
    if (!hasPerm) {
      hasPerm = await requestPhotoPermissionAndroid();
    }

    state = state.copyWith(
      hasPhotoPermission: hasPerm,
      lastPeerAlias: pending.alias,
      clearPendingPairing: true,
      clearNotice: true,
    );
    await _pollNativeAndroidStatus();
  }

  void rejectPendingClient() {
    final pending = state.pendingPairing;
    if (pending == null) {
      return;
    }
    unawaited(rejectNativeSyncClientAndroid());
    state = state.copyWith(clearPendingPairing: true);
  }

  // ---------------------------------------------------------------------------
  // Desktop Side: Zero-Touch Background Photo Pull Engine
  // ---------------------------------------------------------------------------

  Future<void> _startDesktopSync() async {
    await _loadDesktopState();
    state = state.copyWith(
      running: true,
      isAndroidServer: false,
    );

    // Trigger an initial sync shortly after startup.
    unawaited(
      Future<void>.delayed(const Duration(seconds: 3), () async {
        await syncNow();
      }),
    );

    // Poll every 15 seconds silently in the background.
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(_runDesktopSyncCycle(manual: false));
    });

    // React immediately when a new mobile device appears on the LAN.
    await _deviceSub?.cancel();
    _deviceSub = ref.stream(nearbyDevicesProvider).listen((event) {
      final prevKeys = event.prev.devices.keys.toSet();
      final hasNewMobile = event.next.devices.entries.any(
        (entry) => !prevKeys.contains(entry.key) && entry.value.deviceType == DeviceType.mobile && entry.value.ip != null,
      );
      if (hasNewMobile) {
        unawaited(_runDesktopSyncCycle(manual: false));
      }
    });
  }

  Future<void> syncNow() async {
    if (kIsWeb || Platform.isAndroid) {
      return;
    }
    await _runDesktopSyncCycle(manual: true);
  }

  /// Explicitly bind to a chosen phone when multiple phones are present on the
  /// same office Wi-Fi before any phone has been paired.
  Future<void> selectPhoneToPair(String fingerprint) async {
    if (kIsWeb || Platform.isAndroid) {
      return;
    }
    _pairingTargetFingerprint = fingerprint;
    state = state.copyWith(unpairedPhones: const []);
    await _runDesktopSyncCycle(manual: true);
  }

  /// Clears existing bound phone(s) so the user can pair a new phone.
  Future<void> unbindAllPhones() async {
    if (kIsWeb || Platform.isAndroid) {
      return;
    }
    _trackedPhones.clear();
    _pairingTargetFingerprint = null;
    await _saveDesktopLedger();
    state = state.copyWith(
      boundPhoneAliases: const [],
      onlinePhoneAliases: const [],
      unpairedPhones: const [],
      clearWaitingApproval: true,
      clearNotice: true,
    );
    await _runDesktopSyncCycle(manual: true);
  }

  Future<String> getDestinationDir() async {
    return ref.read(settingsProvider).destination ?? await getDefaultDestinationDirectory();
  }

  String _generateRandomToken() {
    final rng = Random.secure();
    final bytes = List<int>.generate(24, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes);
  }

  Future<void> _loadDesktopState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var token = prefs.getString(_prefClientTokenKey);
      if (token == null || token.isEmpty) {
        token = _generateRandomToken();
        await prefs.setString(_prefClientTokenKey, token);
      }
      _clientToken = token;

      final organizeByDate = prefs.getBool(_prefOrganizeByDateKey) ?? true;
      final syncVideos = prefs.getBool(_prefSyncVideosKey) ?? true;

      final rawLedger = prefs.getString(_prefDesktopLedgerKey);
      if (rawLedger != null && rawLedger.isNotEmpty) {
        final decoded = jsonDecode(rawLedger) as Map<String, dynamic>;
        final phonesMap = (decoded['phones'] as Map?)?.cast<String, dynamic>() ?? const {};
        _trackedPhones.clear();
        for (final entry in phonesMap.entries) {
          _trackedPhones[entry.key] = _TrackedPhone.fromJson((entry.value as Map).cast<String, dynamic>());
        }
        final totalCount = (decoded['totalSyncedCount'] as num?)?.toInt() ?? 0;
        final lastAt = (decoded['lastSyncedAtMillis'] as num?)?.toInt();
        final lastAlias = decoded['lastSyncedPhoneAlias'] as String?;
        state = state.copyWith(
          organizeByDate: organizeByDate,
          syncVideos: syncVideos,
          totalSyncedCount: totalCount,
          boundPhoneAliases: _trackedPhones.values.map((e) => e.alias).toList(),
          lastPeerAlias: lastAlias,
          lastSyncedAt: lastAt != null ? DateTime.fromMillisecondsSinceEpoch(lastAt) : null,
        );
        if (totalCount > 0) {
          unawaited(updateTrayTooltip('LanDrop · Synced $totalCount items'));
        }
      } else {
        state = state.copyWith(
          organizeByDate: organizeByDate,
          syncVideos: syncVideos,
        );
      }
    } catch (e) {
      _logger.warning('Failed to load desktop auto-sync state', e);
    }
  }

  Future<void> _saveDesktopLedger() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = {
        'phones': {
          for (final entry in _trackedPhones.entries) entry.key: entry.value.toJson(),
        },
        'totalSyncedCount': state.totalSyncedCount,
        'lastSyncedAtMillis': state.lastSyncedAt?.millisecondsSinceEpoch,
        'lastSyncedPhoneAlias': state.lastPeerAlias,
      };
      await prefs.setString(_prefDesktopLedgerKey, jsonEncode(payload));
    } catch (e) {
      _logger.warning('Failed to save desktop auto-sync ledger', e);
    }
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
    } catch (_) {}
    return null;
  }

  Future<HttpClient> _createSyncClient({
    required bool https,
    required String host,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    client.badCertificateCallback = (_, _, _) => true;
    client.connectionTimeout = timeout;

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

  Map<String, String> _authHeaders() {
    final myId = ref.read(securityProvider).certificateHash;
    final myAlias = Uri.encodeComponent(ref.read(settingsProvider).alias);
    final token = _clientToken ?? '';
    return {
      _headerClientId: myId,
      _headerClientAlias: myAlias,
      _headerSyncToken: token,
    };
  }

  Uri _buildSyncUri({
    required bool https,
    required String host,
    required int port,
    required String path,
    Map<String, String>? query,
  }) {
    final cleanHost = host.contains('%') ? host.split('%').first : host;
    return Uri(
      scheme: https ? 'https' : 'http',
      host: cleanHost,
      port: port,
      path: path,
      queryParameters: query != null && query.isNotEmpty ? query : null,
    );
  }

  ({List<_SyncCandidate> candidates, List<UnpairedPhoneCandidate> multipleUnpaired}) _collectCandidates() {
    final nearbyByFingerprint = <String, Device>{};
    for (final Device device in ref.read(nearbyDevicesProvider).devices.values) {
      if (device.ip != null && device.ip!.isNotEmpty) {
        nearbyByFingerprint[device.fingerprint] = device;
      }
    }

    // Strict 1-to-1 binding: once bound to one or more phones, ONLY sync with
    // bound phone fingerprints so colleagues' phones on the same office Wi-Fi
    // are never contacted or prompted.
    if (_trackedPhones.isNotEmpty) {
      final boundCandidates = <_SyncCandidate>[];
      for (final tracked in _trackedPhones.values) {
        final discovered = nearbyByFingerprint[tracked.fingerprint];
        final ip = discovered?.ip ?? tracked.lastIp;
        if (ip.isEmpty) {
          continue;
        }
        final basePort = discovered?.port ?? tracked.basePort;
        boundCandidates.add(
          _SyncCandidate(
            fingerprint: tracked.fingerprint,
            alias: discovered?.alias ?? tracked.alias,
            ip: ip,
            syncPort: basePort + 1,
            basePort: basePort,
          ),
        );
      }
      return (candidates: boundCandidates, multipleUnpaired: const []);
    }

    // Not yet bound: inspect nearby mobile devices.
    final nearbyPhones = nearbyByFingerprint.values.where((d) => d.deviceType == DeviceType.mobile).toList();
    if (_pairingTargetFingerprint != null) {
      final chosen = nearbyByFingerprint[_pairingTargetFingerprint!];
      if (chosen == null) {
        return (candidates: const [], multipleUnpaired: const []);
      }
      return (
        candidates: [
          _SyncCandidate(
            fingerprint: chosen.fingerprint,
            alias: chosen.alias,
            ip: chosen.ip!,
            syncPort: chosen.port + 1,
            basePort: chosen.port,
          ),
        ],
        multipleUnpaired: const [],
      );
    }

    if (nearbyPhones.length > 1) {
      // Multiple phones on the office LAN: wait for explicit user choice
      // instead of prompting every colleague's phone.
      return (
        candidates: const [],
        multipleUnpaired: [
          for (final phone in nearbyPhones)
            UnpairedPhoneCandidate(
              fingerprint: phone.fingerprint,
              alias: phone.alias,
              ip: phone.ip!,
            ),
        ],
      );
    }

    return (
      candidates: [
        for (final phone in nearbyPhones)
          _SyncCandidate(
            fingerprint: phone.fingerprint,
            alias: phone.alias,
            ip: phone.ip!,
            syncPort: phone.port + 1,
            basePort: phone.port,
          ),
      ],
      multipleUnpaired: const [],
    );
  }

  Future<void> _runDesktopSyncCycle({required bool manual}) async {
    if (_syncInFlight) {
      return;
    }
    _syncInFlight = true;
    try {
      final desktopWifiSsid = await getWindowsWifiSsid();
      if (desktopWifiSsid != state.wifiSsid) {
        state = state.copyWith(
          wifiSsid: desktopWifiSsid,
          clearWifiSsid: desktopWifiSsid == null,
        );
      }

      var collected = _collectCandidates();
      if (collected.candidates.isEmpty && collected.multipleUnpaired.isEmpty && (manual || _idleTicksWithoutReachablePhone >= 2)) {
        _idleTicksWithoutReachablePhone = 0;
        try {
          await ref.global.dispatchAsync(StartSmartScan());
        } catch (_) {}
        collected = _collectCandidates();
      }

      if (collected.multipleUnpaired.isNotEmpty) {
        state = state.copyWith(
          onlinePhoneAliases: const [],
          unpairedPhones: collected.multipleUnpaired,
        );
        return;
      }

      var anyReached = false;
      final onlineAliases = <String>[];
      String? pendingApprovalAlias;

      for (final candidate in collected.candidates) {
        final outcome = await _syncSinglePhone(candidate);
        if (outcome.reached) {
          anyReached = true;
          if (outcome.onlineAlias != null) {
            onlineAliases.add(outcome.onlineAlias!);
          }
        }
        if (outcome.pendingApprovalAlias != null) {
          pendingApprovalAlias = outcome.pendingApprovalAlias;
        }
      }

      if (!anyReached) {
        _idleTicksWithoutReachablePhone++;
        if (!manual && _idleTicksWithoutReachablePhone >= 2) {
          // Phone may have returned to the office with a new DHCP IP; quietly re-scan.
          unawaited(ref.global.dispatchAsync(StartSmartScan()));
        }
      } else {
        _idleTicksWithoutReachablePhone = 0;
      }

      // Tolerate 1 transient missed poll while a locked phone wakes its Wi-Fi radio.
      final keepGrace = onlineAliases.isEmpty && !manual && state.onlinePhoneAliases.isNotEmpty && _idleTicksWithoutReachablePhone < 2;
      final effectiveOnlineAliases = keepGrace ? state.onlinePhoneAliases : onlineAliases;

      state = state.copyWith(
        onlinePhoneAliases: effectiveOnlineAliases,
        boundPhoneAliases: _trackedPhones.values.map((e) => e.alias).toList(),
        unpairedPhones: const [],
        waitingApprovalPhoneAlias: pendingApprovalAlias,
        clearWaitingApproval: pendingApprovalAlias == null && anyReached,
      );
    } finally {
      _syncInFlight = false;
    }
  }

  Future<({bool reached, String? onlineAlias, String? pendingApprovalAlias})> _syncSinglePhone(_SyncCandidate candidate) async {
    final headers = _authHeaders();
    bool? workingHttps;
    Map<String, dynamic>? statusJson;
    int? statusCode;

    for (final https in [false, true]) {
      final client = await _createSyncClient(https: https, host: candidate.ip, timeout: const Duration(seconds: 5));
      try {
        final uri = _buildSyncUri(
          https: https,
          host: candidate.ip,
          port: candidate.syncPort,
          path: '/api/auto-sync/status',
        );
        final req = await client.getUrl(uri).timeout(const Duration(seconds: 5));
        headers.forEach(req.headers.set);
        final res = await req.close().timeout(const Duration(seconds: 5));
        final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 5));
        statusCode = res.statusCode;
        workingHttps = https;
        try {
          statusJson = jsonDecode(body) as Map<String, dynamic>;
        } catch (_) {}
        break;
      } catch (_) {
        // Try alternate scheme.
      } finally {
        client.close(force: true);
      }
    }

    if (workingHttps == null || statusCode == null) {
      return (reached: false, onlineAlias: null, pendingApprovalAlias: null);
    }

    // Verify cryptographic phone identity to guard against DHCP IP reassignment
    // on an office Wi-Fi where a colleague's phone might reuse an old IP.
    final reportedPhoneId = statusJson?['phoneId'] as String?;
    if (reportedPhoneId != null && reportedPhoneId.isNotEmpty && reportedPhoneId != candidate.fingerprint) {
      _logger.info('Ignoring IP ${candidate.ip}: phoneId mismatch (expected ${candidate.fingerprint}, got $reportedPhoneId)');
      return (reached: false, onlineAlias: null, pendingApprovalAlias: null);
    }

    if (statusCode == HttpStatus.accepted) {
      final phoneAlias = (statusJson?['alias'] as String?) ?? candidate.alias;
      return (reached: true, onlineAlias: null, pendingApprovalAlias: phoneAlias);
    }

    if (statusCode != HttpStatus.ok) {
      return (reached: true, onlineAlias: null, pendingApprovalAlias: null);
    }

    final phoneAlias = (statusJson?['alias'] as String?) ?? candidate.alias;
    final hasPerm = statusJson?['hasPermission'] == true;

    // Immediately show connected status before querying or transferring files.
    if (!state.onlinePhoneAliases.contains(phoneAlias)) {
      state = state.copyWith(
        onlinePhoneAliases: [...state.onlinePhoneAliases, phoneAlias],
        clearWaitingApproval: true,
      );
    }

    if (!hasPerm) {
      state = state.copyWith(
        notice: '请在手机「$phoneAlias」上授予相册读取权限',
        clearWaitingApproval: true,
      );
      return (reached: true, onlineAlias: phoneAlias, pendingApprovalAlias: null);
    }

    // Track phone persistently; first-time baseline covers the last 24 hours so
    // today's photos sync immediately without dumping years of old gallery photos.
    final isNewlyBound = !_trackedPhones.containsKey(candidate.fingerprint);
    final tracked = _trackedPhones.putIfAbsent(
      candidate.fingerprint,
      () => _TrackedPhone(
        fingerprint: candidate.fingerprint,
        alias: phoneAlias,
        lastIp: candidate.ip,
        basePort: candidate.basePort,
        baselineMillis: DateTime.now().subtract(const Duration(hours: 24)).millisecondsSinceEpoch,
        syncedIds: <String>[],
      ),
    );
    tracked.alias = phoneAlias;
    tracked.lastIp = candidate.ip;
    tracked.basePort = candidate.basePort;
    _pairingTargetFingerprint = null;
    if (isNewlyBound) {
      await _saveDesktopLedger();
    }

    final client = await _createSyncClient(
      https: workingHttps,
      host: candidate.ip,
      timeout: const Duration(seconds: 10),
    );

    try {
      final listUri = _buildSyncUri(
        https: workingHttps,
        host: candidate.ip,
        port: candidate.syncPort,
        path: '/api/auto-sync/photos',
        query: {
          'since': tracked.baselineMillis.toString(),
          'videos': state.syncVideos ? '1' : '0',
        },
      );
      final listReq = await client.getUrl(listUri).timeout(const Duration(seconds: 8));
      headers.forEach(listReq.headers.set);
      final listRes = await listReq.close().timeout(const Duration(seconds: 8));
      if (listRes.statusCode != HttpStatus.ok) {
        return (reached: true, onlineAlias: phoneAlias, pendingApprovalAlias: null);
      }
      final listBody = await listRes.transform(utf8.decoder).join();
      final decoded = jsonDecode(listBody) as Map<String, dynamic>;
      final rawPhotos = (decoded['photos'] as List?) ?? const [];

      final baseDestDir = await getDestinationDir();
      final organizeByDate = state.organizeByDate;

      final syncedSet = tracked.syncedIds.toSet();
      final pendingPhotos = <Map<String, dynamic>>[];
      var skippedExistingOnDisk = false;
      for (final item in rawPhotos) {
        final map = (item as Map).cast<String, dynamic>();
        final id = map['id'] as String?;
        if (id == null) {
          continue;
        }
        final legacyId = id.startsWith('img_') ? id.substring(4) : id;
        if (syncedSet.contains(id) || syncedSet.contains(legacyId)) {
          continue;
        }

        // Disk-level deduplication: if a file with the exact same name and size
        // already exists in the target folder, record it as synced and skip so
        // photos are never duplicated as "xxx (1).jpg" after reinstalls/updates.
        final rawFileName = (map['fileName'] as String?) ?? 'photo_$id.jpg';
        final modifiedMillis = (map['modifiedMillis'] as num?)?.toInt();
        final expectedSize = (map['size'] as num?)?.toInt() ?? 0;
        final targetDir = organizeByDate ? _dateSubfolder(baseDestDir, modifiedMillis) : baseDestDir;
        final safeName = _sanitizeFileName(rawFileName);
        final existingFile = File(p.join(targetDir, safeName));
        if (existingFile.existsSync()) {
          final existingLen = existingFile.lengthSync();
          if (expectedSize <= 0 || existingLen == expectedSize) {
            tracked.syncedIds.add(id);
            syncedSet.add(id);
            skippedExistingOnDisk = true;
            continue;
          }
        }

        pendingPhotos.add(map);
      }

      if (pendingPhotos.isEmpty) {
        if (state.notice != null) {
          state = state.copyWith(clearNotice: true);
        }
        if (skippedExistingOnDisk || isNewlyBound) {
          await _saveDesktopLedger();
        }
        return (reached: true, onlineAlias: phoneAlias, pendingApprovalAlias: null);
      }

      state = state.copyWith(
        isSyncing: true,
        currentBatchIndex: 0,
        currentBatchTotal: pendingPhotos.length,
        clearWaitingApproval: true,
        clearNotice: true,
      );

      var downloadedPhotos = 0;
      var downloadedVideos = 0;

      for (var i = 0; i < pendingPhotos.length; i++) {
        final photo = pendingPhotos[i];
        final id = photo['id'] as String;
        final fileName = (photo['fileName'] as String?) ?? 'photo_$id.jpg';
        final modifiedMillis = (photo['modifiedMillis'] as num?)?.toInt();
        final isVideo = photo['isVideo'] == true;

        state = state.copyWith(
          currentBatchIndex: i + 1,
          currentFileName: fileName,
        );

        final fileUri = _buildSyncUri(
          https: workingHttps,
          host: candidate.ip,
          port: candidate.syncPort,
          path: '/api/auto-sync/file',
          query: {'id': id},
        );
        final fileReq = await client.getUrl(fileUri);
        headers.forEach(fileReq.headers.set);
        final fileRes = await fileReq.close();
        if (fileRes.statusCode != HttpStatus.ok) {
          continue;
        }

        final targetDir = organizeByDate ? _dateSubfolder(baseDestDir, modifiedMillis) : baseDestDir;
        final targetFile = await _resolveUniqueFile(targetDir, fileName);
        final partFile = File('${targetFile.path}.localsend_part');
        final sink = partFile.openWrite();
        try {
          await for (final chunk in fileRes) {
            sink.add(chunk);
          }
          await sink.flush();
          await sink.close();
          if (modifiedMillis != null && modifiedMillis > 0) {
            try {
              await partFile.setLastModified(DateTime.fromMillisecondsSinceEpoch(modifiedMillis));
            } catch (_) {}
          }
          await partFile.rename(targetFile.path);
        } catch (e) {
          try {
            await sink.close();
          } catch (_) {}
          try {
            if (partFile.existsSync()) {
              await partFile.delete();
            }
          } catch (_) {}
          _logger.warning('Failed downloading auto-sync media $fileName', e);
          continue;
        }

        if (isVideo) {
          downloadedVideos++;
        } else {
          downloadedPhotos++;
        }

        tracked.syncedIds.add(id);
        if (tracked.syncedIds.length > 5000) {
          tracked.syncedIds.removeRange(0, tracked.syncedIds.length - 4000);
        }

        state = state.copyWith(
          totalSyncedCount: state.totalSyncedCount + 1,
          lastPeerAlias: phoneAlias,
          lastSyncedAt: DateTime.now(),
        );
        await _saveDesktopLedger();
      }

      final totalBatchDownloaded = downloadedPhotos + downloadedVideos;
      state = state.copyWith(
        isSyncing: false,
        currentFileName: '',
        lastBatchCount: totalBatchDownloaded > 0 ? totalBatchDownloaded : state.lastBatchCount,
      );

      if (totalBatchDownloaded > 0) {
        final summaryParts = <String>[];
        if (downloadedPhotos > 0) {
          summaryParts.add('$downloadedPhotos ${downloadedPhotos == 1 ? 'photo' : 'photos'}');
        }
        if (downloadedVideos > 0) {
          summaryParts.add('$downloadedVideos ${downloadedVideos == 1 ? 'video' : 'videos'}');
        }
        final summary = summaryParts.join(' & ');
        unawaited(
          showWindowsSyncNotification(
            title: 'LanDrop · Auto Sync Complete',
            body: 'Synced $summary from $phoneAlias\nSaved to: $baseDestDir',
          ),
        );
        unawaited(updateTrayTooltip('LanDrop · Synced ${state.totalSyncedCount} items'));
      }

      return (reached: true, onlineAlias: phoneAlias, pendingApprovalAlias: null);
    } catch (e) {
      _logger.warning('Error during auto photo sync with ${candidate.ip}', e);
      state = state.copyWith(isSyncing: false);
      return (reached: true, onlineAlias: phoneAlias, pendingApprovalAlias: null);
    } finally {
      client.close(force: true);
    }
  }

  String _dateSubfolder(String baseDestDir, int? modifiedMillis) {
    final dt = modifiedMillis != null && modifiedMillis > 0 ? DateTime.fromMillisecondsSinceEpoch(modifiedMillis) : DateTime.now();
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return p.join(baseDestDir, '$y-$m-$d');
  }

  String _sanitizeFileName(String rawFileName) {
    final cleaned = p.basename(rawFileName.replaceAll('\\', '/'));
    final safeName = Platform.isWindows ? cleaned.replaceAll(RegExp(r'[<>:"|?*]'), '_') : cleaned;
    return safeName.isEmpty ? 'photo.jpg' : safeName;
  }

  Future<File> _resolveUniqueFile(String destDir, String rawFileName) async {
    final finalName = _sanitizeFileName(rawFileName);

    final dir = Directory(destDir);
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }

    final initialPath = p.join(destDir, finalName);
    if (!File(initialPath).existsSync()) {
      return File(initialPath);
    }

    final ext = p.extension(initialPath);
    final base = p.basenameWithoutExtension(initialPath);
    var counter = 1;
    while (true) {
      final candidate = p.join(destDir, '$base ($counter)$ext');
      if (!File(candidate).existsSync()) {
        return File(candidate);
      }
      counter++;
    }
  }

  Future<void> stop() async {
    _androidStatusTimer?.cancel();
    _androidStatusTimer = null;
    await _settingsSub?.cancel();
    _settingsSub = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    await _deviceSub?.cancel();
    _deviceSub = null;
  }
}
