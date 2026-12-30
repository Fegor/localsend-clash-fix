import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/config/landrop_design.dart';
import 'package:localsend_app/model/state/server/server_state.dart';
import 'package:localsend_app/pages/home_page.dart';
import 'package:localsend_app/pages/home_page_controller.dart';
import 'package:localsend_app/provider/animation_provider.dart';
import 'package:localsend_app/provider/auto_photo_sync_provider.dart';
import 'package:localsend_app/provider/favorites_provider.dart';
import 'package:localsend_app/provider/local_ip_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/server/server_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/provider/version_provider.dart';
import 'package:localsend_app/util/device_type_ext.dart';
import 'package:localsend_app/util/favorites.dart';
import 'package:localsend_app/util/native/macos_channel.dart';
import 'package:localsend_app/util/native/open_folder.dart';
import 'package:localsend_app/util/native/pick_directory_path.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/widget/dialogs/pull_from_peer_dialog.dart';
import 'package:localsend_isolates/constants.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:refena_flutter/refena_flutter.dart';

class ReceiveTab extends StatefulWidget {
  const ReceiveTab();

  @override
  State<ReceiveTab> createState() => _ReceiveTabState();
}

class _ReceiveTabState extends State<ReceiveTab> with Refena {
  Set<String> _probedReadyFingerprints = const {};
  Timer? _probeTimer;
  bool _probing = false;
  bool _pullDialogOpen = false;

  @override
  void initState() {
    super.initState();
    _probeTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      unawaited(_probeNearbyDevices());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_probeNearbyDevices());
    });
  }

  @override
  void dispose() {
    _probeTimer?.cancel();
    super.dispose();
  }

  Future<void> _probeNearbyDevices() async {
    if (!mounted || _probing || _pullDialogOpen) {
      return;
    }
    final activeTab = ref.read(homePageControllerProvider).currentTab;
    if (activeTab != HomeTab.receive) {
      return;
    }

    final devices = ref.read(nearbyDevicesProvider).devices.values.where((d) => d.ip != null).toList();
    if (devices.isEmpty) {
      if (_probedReadyFingerprints.isNotEmpty && mounted) {
        setState(() => _probedReadyFingerprints = const {});
      }
      return;
    }

    _probing = true;
    try {
      final results = await Future.wait(
        devices.map((device) async {
          if (device.download) {
            return (device.fingerprint, true);
          }
          final ready = await probePeerDownloadReady(
            host: device.ip!,
            port: device.port,
            preferHttps: device.https,
          );
          return (device.fingerprint, ready);
        }),
      );
      if (!mounted) {
        return;
      }
      final readySet = {
        for (final (fp, ready) in results)
          if (ready) fp,
      };
      if (readySet.length != _probedReadyFingerprints.length || !readySet.containsAll(_probedReadyFingerprints)) {
        setState(() => _probedReadyFingerprints = readySet);
      }
    } finally {
      _probing = false;
    }
  }

  Future<void> _pickSaveFolder() async {
    final directory = await pickDirectoryPath();
    if (directory != null) {
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        await persistDestinationFolderAccess(directory);
      }
      await ref.notifier(settingsProvider).setDestination(directory);
    }
  }

  Future<void> _openSaveFolder() async {
    final dir = await ref.notifier(autoPhotoSyncProvider).getDestinationDir();
    await openFolder(folderPath: dir);
  }

  Future<void> _showNetworkDetailsDialog({
    required String deviceName,
    required ServerState? serverState,
    required List<String> localIps,
    required String? wifiSsid,
  }) async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.28),
      builder: (dialogContext) {
        final c = LanDropColors.of(dialogContext);
        final port = serverState?.port ?? defaultPort;
        return Dialog(
          backgroundColor: c.cardElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: c.borderHairline),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Network Details',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.textPrimary),
                  ),
                  const SizedBox(height: 12),
                  _DetailRow(label: 'Device', value: deviceName),
                  if (wifiSsid != null && wifiSsid.isNotEmpty) _DetailRow(label: 'Wi-Fi', value: wifiSsid),
                  _DetailRow(label: 'LAN IP', value: localIps.isEmpty ? 'Unavailable' : localIps.join(', ')),
                  _DetailRow(label: 'Port', value: '$port / ${port + 1}'),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: LanDropPrimaryPill(
                      label: 'Done',
                      height: 30,
                      onPressed: () => Navigator.of(dialogContext).pop(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _showPhoneBindPicker(List<UnpairedPhoneCandidate> phones) async {
    final selected = await showDialog<UnpairedPhoneCandidate>(
      context: context,
      builder: (dialogContext) {
        final c = LanDropColors.of(dialogContext);
        return Dialog(
          backgroundColor: c.cardElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: c.borderHairline),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 390),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Select Phone to Pair',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.textPrimary),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Only your paired phone will auto-sync with this PC.',
                    style: TextStyle(fontSize: 12, color: c.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  for (final phone in phones)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: LanDropCard(
                        borderRadius: 13,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        onTap: () => Navigator.of(dialogContext).pop(phone),
                        child: Row(
                          children: [
                            LanDropIconBadge(
                              icon: Icons.smartphone_rounded,
                              backgroundColor: c.accentSoft,
                              iconColor: c.accent,
                              size: 36,
                              iconSize: 19,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    phone.alias,
                                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.textPrimary),
                                  ),
                                  Text(
                                    phone.ip,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: c.textSecondary,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(Icons.link_rounded, size: 18, color: c.accent),
                          ],
                        ),
                      ),
                    ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.of(dialogContext).pop(),
                      child: const Text('Cancel'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (selected != null && mounted) {
      await ref.notifier(autoPhotoSyncProvider).selectPhoneToPair(selected.fingerprint);
    }
  }

  Future<void> _openPullDialog(Device device, String? nameOverride) async {
    _pullDialogOpen = true;
    try {
      await PullFromPeerDialog.open(
        context: context,
        device: device,
        nameOverride: nameOverride,
      );
    } finally {
      _pullDialogOpen = false;
      if (mounted) {
        unawaited(_probeNearbyDevices());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    final alias = context.watch(settingsProvider.select((s) => s.alias));
    final destination = context.watch(settingsProvider.select((s) => s.destination));
    final serverState = context.watch(serverProvider);
    final localIps = context.watch(localIpProvider.select((s) => s.localIps));
    final nearbyDevices = context.watch(nearbyDevicesProvider.select((s) => s.devices)).values.where((d) => d.ip != null).toList();
    final favorites = context.watch(favoritesProvider);
    final autoSync = context.watch(autoPhotoSyncProvider);
    final animations = context.watch(animationProvider);
    final activeTab = context.watch(homePageControllerProvider.select((s) => s.currentTab));
    final versionLabel = context
        .watch(versionProvider)
        .maybeWhen(
          data: (v) => 'v${v.version}',
          orElse: () => 'v2.0.0',
        );

    final readyDevices = nearbyDevices.where((d) => d.download || _probedReadyFingerprints.contains(d.fingerprint)).toList();
    final bool isOnline = serverState != null && localIps.isNotEmpty;
    final bool isPeerConnected = autoSync.isAndroidServer ? autoSync.pcConnected : (autoSync.onlinePhoneAliases.isNotEmpty || autoSync.isSyncing);
    final bool isNarrow = MediaQuery.sizeOf(context).width < 600;
    final String deviceDisplayName = serverState?.alias ?? alias;

    final wifiBar = _LanDropNetworkBar(
      stacked: isNarrow,
      online: isOnline,
      connected: isPeerConnected,
      isAndroidServer: autoSync.isAndroidServer,
      primaryIp: localIps.isNotEmpty ? localIps.first : null,
      wifiSsid: autoSync.wifiSsid,
      canRequestWifiName: autoSync.isAndroidServer && !autoSync.hasLocationPermission && autoSync.wifiSsid == null,
      onRequestWifiName: () => unawaited(ref.notifier(autoPhotoSyncProvider).requestAndroidLocationForWifiName()),
      onShowDetails: () => unawaited(
        _showNetworkDetailsDialog(
          deviceName: deviceDisplayName,
          serverState: serverState,
          localIps: localIps,
          wifiSsid: autoSync.wifiSsid,
        ),
      ),
    );

    final hero = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LanDropBeacon(
          connected: isPeerConnected,
          syncing: autoSync.isSyncing,
          animate: animations && activeTab == HomeTab.receive && isOnline,
          outerSize: isNarrow ? 94 : 114,
          coreSize: isNarrow ? 58 : 68,
          glyphSize: isNarrow ? 27 : 32,
        ),
        SizedBox(height: isNarrow ? 6 : 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            deviceDisplayName,
            style: TextStyle(
              fontSize: isNarrow ? 21 : 26,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
              color: c.textPrimary,
              height: 1.15,
            ),
          ),
        ),
      ],
    );

    final cards = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: isNarrow ? double.infinity : 508),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (autoSync.running) ...[
            _AutoPhotoSyncCard(
              state: autoSync,
              compact: isNarrow,
              onApprove: () => unawaited(ref.notifier(autoPhotoSyncProvider).approvePendingClient()),
              onReject: () => ref.notifier(autoPhotoSyncProvider).rejectPendingClient(),
              onRequestPermission: () => unawaited(ref.notifier(autoPhotoSyncProvider).requestAndroidPhotoPermission()),
              onRequestBatteryExemption: () => unawaited(ref.notifier(autoPhotoSyncProvider).requestAndroidBatteryExemption()),
              onOpenOemBackgroundSettings: () => unawaited(ref.notifier(autoPhotoSyncProvider).openOemBackgroundSettings()),
              onSelectPhoneToPair: () => unawaited(_showPhoneBindPicker(autoSync.unpairedPhones)),
              onSyncNow: () => unawaited(ref.notifier(autoPhotoSyncProvider).syncNow()),
            ),
            const SizedBox(height: 10),
          ],
          if (checkPlatformWithFileSystem())
            _SaveFolderCard(
              destination: destination,
              isAndroid: autoSync.isAndroidServer,
              compact: isNarrow,
              onChangeFolder: () => unawaited(_pickSaveFolder()),
              onOpenFolder: () => unawaited(_openSaveFolder()),
            ),
          if (readyDevices.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final device in readyDevices)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _IncomingReadyCard(
                  device: device,
                  nameOverride: favorites.findDevice(device)?.alias,
                  onReceive: () => unawaited(_openPullDialog(device, favorites.findDevice(device)?.alias)),
                ),
              ),
          ],
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final padH = isNarrow ? 16.0 : 28.0;
        final padTop = isNarrow ? 10.0 : 20.0;
        final padBottom = isNarrow ? 12.0 : 18.0;
        final minHeight = (constraints.maxHeight - padTop - padBottom).clamp(0.0, double.infinity);

        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(padH, padTop, padH, padBottom),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: IntrinsicHeight(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isNarrow) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            'LanDrop',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.35,
                              color: c.textPrimary,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '$versionLabel · by Jeff',
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: c.textTertiary),
                          ),
                        ],
                      ),
                    ),
                  ],
                  wifiBar,
                  Expanded(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: hero,
                      ),
                    ),
                  ),
                  Center(child: cards),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;

  const _DetailRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(label, style: TextStyle(fontSize: 12, color: c.textTertiary)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: c.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LanDropNetworkBar extends StatelessWidget {
  final bool stacked;
  final bool online;
  final bool connected;
  final bool isAndroidServer;
  final String? primaryIp;
  final String? wifiSsid;
  final bool canRequestWifiName;
  final VoidCallback onRequestWifiName;
  final VoidCallback onShowDetails;

  const _LanDropNetworkBar({
    required this.stacked,
    required this.online,
    required this.connected,
    required this.isAndroidServer,
    required this.primaryIp,
    required this.wifiSsid,
    required this.canRequestWifiName,
    required this.onRequestWifiName,
    required this.onShowDetails,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    final Color chipBg = !online ? c.dangerSoft : (connected ? c.greenSoft : c.orangeSoft);
    final Color chipFg = !online ? c.dangerText : (connected ? c.greenText : c.orangeText);

    final String statusText;
    if (!online) {
      statusText = 'Offline';
    } else if (connected) {
      statusText = primaryIp != null ? '$primaryIp · Connected' : 'Connected';
    } else {
      statusText = primaryIp != null ? '$primaryIp · Waiting' : 'Waiting';
    }

    final String ssidText;
    if (!online) {
      ssidText = 'No Wi-Fi Network';
    } else if (wifiSsid != null && wifiSsid!.isNotEmpty) {
      ssidText = wifiSsid!;
    } else if (isAndroidServer) {
      ssidText = 'Tap to show Wi-Fi name';
    } else {
      ssidText = 'Local Wi-Fi / LAN';
    }

    final String hintText;
    final bool isActionHint;
    if (!online) {
      hintText = 'Connect PC and phone to the same Wi-Fi';
      isActionHint = true;
    } else if (connected) {
      hintText = 'Keep PC and phone on the same Wi-Fi';
      isActionHint = false;
    } else {
      hintText = isAndroidServer ? 'Open LanDrop on your PC to connect' : 'Open LanDrop on your phone to connect';
      isActionHint = true;
    }

    final ssidWidget = canRequestWifiName && online
        ? InkWell(
            onTap: onRequestWifiName,
            borderRadius: BorderRadius.circular(6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.location_on_outlined, size: 14, color: c.accent),
                const SizedBox(width: 3),
                Flexible(
                  child: Text(
                    ssidText,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.accent),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          )
        : Text(
            ssidText,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.textPrimary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          );

    final hintWidget = Text(
      hintText,
      style: TextStyle(
        fontSize: 11,
        fontWeight: isActionHint ? FontWeight.w600 : FontWeight.w400,
        color: !online ? c.dangerText : (isActionHint ? c.orangeText : c.textTertiary),
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );

    final statusPill = LanDropStatusPill(
      label: statusText,
      connected: connected,
      offline: !online,
      fontSize: stacked ? 11 : 11.5,
      onTap: onShowDetails,
    );

    if (!stacked) {
      return LanDropCard(
        borderRadius: 14,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            LanDropIconBadge(
              icon: online ? Icons.wifi_rounded : Icons.wifi_off_rounded,
              backgroundColor: chipBg,
              iconColor: chipFg,
              size: 34,
              iconSize: 19,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ssidWidget,
                  const SizedBox(height: 1),
                  hintWidget,
                ],
              ),
            ),
            const SizedBox(width: 12),
            statusPill,
          ],
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: c.cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.borderHairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 9),
            child: Row(
              children: [
                LanDropIconBadge(
                  icon: online ? Icons.wifi_rounded : Icons.wifi_off_rounded,
                  backgroundColor: chipBg,
                  iconColor: chipFg,
                  size: 32,
                  iconSize: 18,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ssidWidget,
                      const SizedBox(height: 1),
                      hintWidget,
                    ],
                  ),
                ),
              ],
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: c.isDark ? Colors.white.withValues(alpha: 0.02) : Colors.black.withValues(alpha: 0.015),
              border: Border(top: BorderSide(color: c.divider)),
            ),
            padding: const EdgeInsets.fromLTRB(12, 7, 10, 8),
            child: Row(
              children: [
                statusPill,
                const Spacer(),
                InkWell(
                  onTap: onShowDetails,
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Details',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: c.textTertiary),
                        ),
                        const SizedBox(width: 2),
                        Icon(Icons.chevron_right_rounded, size: 15, color: c.textTertiary),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SaveFolderCard extends StatelessWidget {
  final String? destination;
  final bool isAndroid;
  final bool compact;
  final VoidCallback onChangeFolder;
  final VoidCallback onOpenFolder;

  const _SaveFolderCard({
    required this.destination,
    required this.isAndroid,
    required this.compact,
    required this.onChangeFolder,
    required this.onOpenFolder,
  });

  String _formatDisplayPath() {
    if (!isAndroid) {
      return destination ?? 'Downloads (Default)';
    }
    if (destination == null || destination!.isEmpty) {
      return 'Storage / Download';
    }
    final raw = destination!;
    if (raw.startsWith('content://')) {
      final decoded = Uri.decodeFull(raw);
      final treeIdx = decoded.indexOf('/tree/');
      if (treeIdx >= 0) {
        final tail = decoded.substring(treeIdx + 6);
        final colonIdx = tail.indexOf(':');
        if (colonIdx >= 0) {
          final volume = tail.substring(0, colonIdx);
          final rel = tail.substring(colonIdx + 1).replaceAll('/', ' / ');
          final prefix = volume == 'primary' ? 'Storage' : 'SD Card';
          return rel.isEmpty ? prefix : '$prefix / $rel';
        }
      }
      return decoded;
    }
    const prefix = '/storage/emulated/0/';
    if (raw.startsWith(prefix)) {
      return 'Storage / ${raw.substring(prefix.length).replaceAll('/', ' / ')}';
    }
    return raw;
  }

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    final displayPath = _formatDisplayPath();

    return LanDropCard(
      padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 14, vertical: compact ? 10 : 11),
      onTap: onOpenFolder,
      child: Row(
        children: [
          LanDropIconBadge(
            icon: Icons.folder_rounded,
            backgroundColor: c.accentSoft,
            iconColor: c.accent,
            size: compact ? 36 : 38,
            iconSize: compact ? 19 : 20,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Save Folder',
                  style: TextStyle(fontSize: compact ? 13 : 13.5, fontWeight: FontWeight.w600, color: c.textPrimary),
                ),
                const SizedBox(height: 2),
                Tooltip(
                  message: displayPath,
                  child: Text(
                    displayPath,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 11.5 : 12,
                      color: c.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          LanDropTintedPill(
            label: 'Change',
            height: compact ? 30 : 32,
            onPressed: onChangeFolder,
          ),
          const SizedBox(width: 6),
          LanDropTintedIconButton(
            icon: Icons.folder_open_rounded,
            tooltip: 'Open folder',
            width: compact ? 32 : 34,
            height: compact ? 30 : 32,
            iconSize: compact ? 16 : 17,
            onPressed: onOpenFolder,
          ),
        ],
      ),
    );
  }
}

class _AutoPhotoSyncCard extends StatelessWidget {
  final AutoPhotoSyncState state;
  final bool compact;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  final VoidCallback onRequestPermission;
  final VoidCallback onRequestBatteryExemption;
  final VoidCallback onOpenOemBackgroundSettings;
  final VoidCallback onSelectPhoneToPair;
  final VoidCallback onSyncNow;

  const _AutoPhotoSyncCard({
    required this.state,
    required this.compact,
    required this.onApprove,
    required this.onReject,
    required this.onRequestPermission,
    required this.onRequestBatteryExemption,
    required this.onOpenOemBackgroundSettings,
    required this.onSelectPhoneToPair,
    required this.onSyncNow,
  });

  String _formatTime(DateTime dt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);

    // Android: one-time pairing approval card.
    final pending = state.pendingPairing;
    if (state.isAndroidServer && pending != null) {
      return LanDropCard(
        color: c.accentSoft,
        borderColor: c.accentBorder,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                LanDropIconBadge(
                  icon: Icons.photo_library_rounded,
                  backgroundColor: c.accent.withValues(alpha: 0.16),
                  iconColor: c.accent,
                  size: 34,
                  iconSize: 18,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Allow ${pending.alias} to auto-sync?',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.textPrimary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'One-time approval. Future photos & videos sync silently on office Wi-Fi.',
              style: TextStyle(fontSize: 12, color: c.textSecondary),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                LanDropTintedPill(label: 'Decline', danger: true, height: 30, onPressed: onReject),
                const SizedBox(width: 8),
                LanDropPrimaryPill(label: 'Always Allow', height: 30, onPressed: onApprove),
              ],
            ),
          ],
        ),
      );
    }

    // Android: missing media permission prompt.
    if (state.isAndroidServer && !state.hasPhotoPermission) {
      return LanDropCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            LanDropIconBadge(
              icon: Icons.photo_camera_outlined,
              backgroundColor: c.accentSoft,
              iconColor: c.accent,
              size: 36,
              iconSize: 19,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Allow Photos & Videos access for auto-sync',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.textPrimary),
              ),
            ),
            const SizedBox(width: 8),
            LanDropPrimaryPill(label: 'Allow', height: 30, onPressed: onRequestPermission),
          ],
        ),
      );
    }

    // Desktop: multiple phones discovered on office LAN before pairing.
    if (!state.isAndroidServer && state.unpairedPhones.isNotEmpty) {
      return LanDropCard(
        color: c.accentSoft,
        borderColor: c.accentBorder,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            LanDropIconBadge(
              icon: Icons.devices_rounded,
              backgroundColor: c.accent.withValues(alpha: 0.16),
              iconColor: c.accent,
              size: 38,
              iconSize: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Found ${state.unpairedPhones.length} phones — select yours',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.textPrimary),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '1-to-1 pairing ignores other phones on Wi-Fi',
                    style: TextStyle(fontSize: 12, color: c.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            LanDropPrimaryPill(label: 'Pair', onPressed: onSelectPhoneToPair),
          ],
        ),
      );
    }

    // Desktop: waiting for one-time tap on phone.
    if (!state.isAndroidServer && state.waitingApprovalPhoneAlias != null) {
      return LanDropCard(
        color: c.accentSoft,
        borderColor: c.accentBorder,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            LanDropIconBadge(
              icon: Icons.touch_app_rounded,
              backgroundColor: c.accent.withValues(alpha: 0.16),
              iconColor: c.accent,
              size: 38,
              iconSize: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Tap "Always Allow" on ${state.waitingApprovalPhoneAlias} once for automatic 1-to-1 sync.',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.textPrimary),
              ),
            ),
          ],
        ),
      );
    }

    // Desktop: actively syncing photos/videos.
    if (!state.isAndroidServer && state.isSyncing) {
      final progress = state.currentBatchTotal > 0 ? (state.currentBatchIndex / state.currentBatchTotal).clamp(0.0, 1.0) : null;
      final pct = progress != null ? '${(progress * 100).round()}%' : '';
      final peerLabel = state.onlinePhoneAliases.isNotEmpty ? state.onlinePhoneAliases.first : 'Phone';

      return LanDropCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                LanDropIconBadge(
                  icon: Icons.sync_rounded,
                  backgroundColor: c.accentSoft,
                  iconColor: c.accent,
                  size: 38,
                  iconSize: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Syncing from $peerLabel (${state.currentBatchIndex}/${state.currentBatchTotal})',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: c.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (state.currentFileName.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          state.currentFileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: c.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (pct.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      pct,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: c.accent,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 9),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 5,
                backgroundColor: c.controlBg,
                valueColor: AlwaysStoppedAnimation<Color>(c.accent),
              ),
            ),
          ],
        ),
      );
    }

    // Idle connected / offline status card (PC & Phone).
    final bool hasOnlinePhone = state.onlinePhoneAliases.isNotEmpty;
    final bool isConnected = state.isAndroidServer ? state.pcConnected : hasOnlinePhone;
    final String modeTag = state.syncVideos ? 'Photos & Videos' : 'Photos Only';

    final String title;
    final String subtitle;
    if (state.isAndroidServer) {
      final pcName = state.connectedPeerAlias ?? state.lastPeerAlias ?? 'PC';
      title = isConnected ? 'Connected to $pcName' : '$pcName · Offline';
      if (state.notice != null) {
        subtitle = state.notice!;
      } else if (isConnected) {
        subtitle = state.totalSyncedCount > 0 ? 'Synced ${state.totalSyncedCount} items · $modeTag' : 'Ready · $modeTag';
      } else if (state.totalSyncedCount > 0) {
        final timePart = state.lastSyncedAt != null ? ' · Last at ${_formatTime(state.lastSyncedAt!)}' : '';
        subtitle = 'Synced ${state.totalSyncedCount} items$timePart';
      } else {
        subtitle = 'No items synced yet';
      }
    } else {
      final knownPhone = state.onlinePhoneAliases.isNotEmpty
          ? state.onlinePhoneAliases.join(', ')
          : (state.boundPhoneAliases.isNotEmpty ? state.boundPhoneAliases.join(', ') : (state.lastPeerAlias ?? 'Phone'));
      title = isConnected ? 'Connected to $knownPhone' : '$knownPhone · Offline';
      if (state.notice != null) {
        subtitle = state.notice!;
      } else if (state.totalSyncedCount > 0) {
        final timePart = state.lastSyncedAt != null ? ' · Last at ${_formatTime(state.lastSyncedAt!)}' : '';
        subtitle = 'Synced ${state.totalSyncedCount} items$timePart ($modeTag)';
      } else {
        subtitle = isConnected ? 'Ready for new media ($modeTag)' : 'No items synced yet ($modeTag)';
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LanDropCard(
          padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 14, vertical: compact ? 10 : 11),
          child: Row(
            children: [
              LanDropIconBadge(
                icon: state.isAndroidServer ? Icons.laptop_windows_rounded : Icons.smartphone_rounded,
                backgroundColor: isConnected ? c.greenSoft : c.orangeSoft,
                iconColor: isConnected ? c.greenText : c.orangeText,
                size: compact ? 36 : 38,
                iconSize: compact ? 19 : 20,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(fontSize: compact ? 13 : 13.5, fontWeight: FontWeight.w600, color: c.textPrimary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: compact ? 11.5 : 12,
                        color: c.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (!state.isAndroidServer) ...[
                const SizedBox(width: 10),
                if (isConnected)
                  LanDropPrimaryPill(
                    label: 'Sync Now',
                    icon: Icons.sync_rounded,
                    onPressed: onSyncNow,
                  )
                else
                  LanDropTintedPill(
                    label: 'Check',
                    icon: Icons.sync_rounded,
                    onPressed: onSyncNow,
                  ),
              ],
            ],
          ),
        ),
        if (state.isAndroidServer) ...[
          const SizedBox(height: 10),
          LanDropCard(
            color: c.accentSoft,
            borderColor: c.accentBorder,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            onTap: state.batteryOptimizationIgnored ? onOpenOemBackgroundSettings : onRequestBatteryExemption,
            child: Row(
              children: [
                LanDropIconBadge(
                  icon: Icons.shield_outlined,
                  backgroundColor: c.accent.withValues(alpha: 0.14),
                  iconColor: c.accent,
                  size: 36,
                  iconSize: 19,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        state.batteryOptimizationIgnored ? 'Background Keep-Alive Active' : 'Enable Background Keep-Alive',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.textPrimary),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        'Allow background activity & lock in Recents',
                        style: TextStyle(fontSize: 11, color: c.textSecondary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 18, color: c.accent),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _IncomingReadyCard extends StatelessWidget {
  final Device device;
  final String? nameOverride;
  final VoidCallback onReceive;

  const _IncomingReadyCard({
    required this.device,
    required this.nameOverride,
    required this.onReceive,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    return LanDropCard(
      color: c.accentSoft,
      borderColor: c.accentBorder,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      onTap: onReceive,
      child: Row(
        children: [
          LanDropIconBadge(
            icon: device.deviceType.icon,
            backgroundColor: c.accent.withValues(alpha: 0.16),
            iconColor: c.accent,
            size: 38,
            iconSize: 20,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  nameOverride ?? device.alias,
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  'Ready to send files',
                  style: TextStyle(fontSize: 12, color: c.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          LanDropPrimaryPill(
            label: 'Receive',
            icon: Icons.download_rounded,
            onPressed: onReceive,
          ),
        ],
      ),
    );
  }
}
