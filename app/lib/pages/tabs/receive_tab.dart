import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/model/state/server/server_state.dart';
import 'package:localsend_app/pages/home_page.dart';
import 'package:localsend_app/pages/home_page_controller.dart';
import 'package:localsend_app/pages/receive_history_page.dart';
import 'package:localsend_app/provider/animation_provider.dart';
import 'package:localsend_app/provider/auto_photo_sync_provider.dart';
import 'package:localsend_app/provider/favorites_provider.dart';
import 'package:localsend_app/provider/local_ip_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/scan_facade.dart';
import 'package:localsend_app/provider/network/server/server_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/util/device_type_ext.dart';
import 'package:localsend_app/util/favorites.dart';
import 'package:localsend_app/util/ip_helper.dart';
import 'package:localsend_app/util/native/macos_channel.dart';
import 'package:localsend_app/util/native/open_folder.dart';
import 'package:localsend_app/util/native/pick_directory_path.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/widget/animations/initial_fade_transition.dart';
import 'package:localsend_app/widget/column_list_view.dart';
import 'package:localsend_app/widget/custom_icon_button.dart';
import 'package:localsend_app/widget/dialogs/pull_from_peer_dialog.dart';
import 'package:localsend_app/widget/local_send_logo.dart';
import 'package:localsend_app/widget/responsive_list_view.dart';
import 'package:localsend_app/widget/rotating_widget.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/util/sleep.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:routerino/routerino.dart';

class ReceiveTab extends StatefulWidget {
  const ReceiveTab();

  @override
  State<ReceiveTab> createState() => _ReceiveTabState();
}

class _ReceiveTabState extends State<ReceiveTab> with Refena {
  /// Whether the advanced network info is shown
  bool _showAdvanced = false;

  /// Whether the history button is shown
  /// This extra boolean is needed to delay the animation
  bool _showHistoryButton = true;

  /// Fingerprints of nearby devices confirmed via lightweight probe to have
  /// files ready for pull (`download: true`).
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

  Future<void> _toggleAdvanced() async {
    if (_showAdvanced) {
      setState(() => _showAdvanced = false);
      await sleepAsync(200);
      if (mounted) {
        setState(() => _showHistoryButton = true);
      }
    } else {
      setState(() {
        _showAdvanced = true;
        _showHistoryButton = false;
      });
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

  Future<void> _showPhoneBindPicker(List<UnpairedPhoneCandidate> phones) async {
    final selected = await showDialog<UnpairedPhoneCandidate>(
      context: context,
      builder: (context) {
        final colors = Theme.of(context).colorScheme;
        return Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '选择要绑定的手机',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '绑定后本电脑只会同步所选手机，不会误连局域网内其他同事的设备。',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  for (final phone in phones)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: colors.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(12),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => Navigator.of(context).pop(phone),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            child: Row(
                              children: [
                                Icon(Icons.smartphone_rounded, size: 22, color: colors.primary),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(phone.alias, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                                      Text(
                                        phone.ip,
                                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(Icons.link_rounded, size: 18, color: colors.primary),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('取消'),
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

  Future<void> _onTapManualPull(List<Device> devices, List<Device> readyDevices) async {
    final favorites = ref.read(favoritesProvider);

    if (readyDevices.length == 1) {
      final target = readyDevices.first;
      await _openPullDialog(target, favorites.findDevice(target)?.alias);
      return;
    }

    if (devices.length == 1) {
      final target = devices.first;
      await _openPullDialog(target, favorites.findDevice(target)?.alias);
      return;
    }

    if (devices.isEmpty) {
      await ref.global.dispatchAsync(StartSmartScan());
      if (!mounted) {
        return;
      }
      final rescanned = ref.read(nearbyDevicesProvider).devices.values.where((d) => d.ip != null).toList();
      if (rescanned.length == 1) {
        final target = rescanned.first;
        await _openPullDialog(target, favorites.findDevice(target)?.alias);
        return;
      }
      if (rescanned.isEmpty) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('暂未发现附近设备'),
            content: const Text('请确保手机与电脑连接在同一 Wi-Fi，并已打开手机端 LocalSend，然后重试。'),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('知道了'),
              ),
            ],
          ),
        );
        return;
      }
      await _showDevicePicker(rescanned);
      return;
    }

    await _showDevicePicker(devices);
  }

  Future<void> _showDevicePicker(List<Device> devices) async {
    final favorites = ref.read(favoritesProvider);
    final selected = await showDialog<Device>(
      context: context,
      builder: (context) {
        final colors = Theme.of(context).colorScheme;
        return Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '选择要拉取的设备',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 12),
                  for (final device in devices)
                    Builder(
                      builder: (context) {
                        final isReady = device.download || _probedReadyFingerprints.contains(device.fingerprint);
                        final alias = favorites.findDevice(device)?.alias ?? device.alias;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Material(
                            color: isReady ? colors.primaryContainer.withValues(alpha: 0.6) : colors.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(14),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => Navigator.of(context).pop(device),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                child: Row(
                                  children: [
                                    Icon(device.deviceType.icon, size: 26),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            alias,
                                            style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                                          ),
                                          Text(
                                            isReady ? '已准备好文件 · ${device.ip}' : '${device.ip}',
                                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                              color: isReady ? colors.primary : colors.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Icon(Icons.download_rounded, size: 20, color: colors.primary),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('取消'),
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
      await _openPullDialog(selected, favorites.findDevice(selected)?.alias);
    }
  }

  @override
  Widget build(BuildContext context) {
    final alias = context.watch(settingsProvider.select((s) => s.alias));
    final destination = context.watch(settingsProvider.select((s) => s.destination));
    final serverState = context.watch(serverProvider);
    final localIps = context.watch(localIpProvider.select((s) => s.localIps));
    final nearbyDevices = context.watch(nearbyDevicesProvider.select((s) => s.devices)).values.where((d) => d.ip != null).toList();
    final favorites = context.watch(favoritesProvider);
    final autoSync = context.watch(autoPhotoSyncProvider);
    final readyDevices = nearbyDevices.where((d) => d.download || _probedReadyFingerprints.contains(d.fingerprint)).toList();

    final bool isPeerConnected = autoSync.isAndroidServer ? autoSync.pcConnected : (autoSync.onlinePhoneAliases.isNotEmpty || autoSync.isSyncing);
    final bool isNarrow = MediaQuery.sizeOf(context).width < 600;

    final cornerIcons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!_showAdvanced)
          AnimatedOpacity(
            opacity: _showHistoryButton ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            child: CustomIconButton(
              onPressed: () async {
                await context.push(() => const ReceiveHistoryPage());
              },
              child: const Icon(Icons.history),
            ),
          ),
        CustomIconButton(
          key: const ValueKey('info-btn'),
          onPressed: _toggleAdvanced,
          child: const Icon(Icons.info),
        ),
      ],
    );

    final wifiBanner = _WifiReminderBanner(
      online: serverState != null && localIps.isNotEmpty,
      connected: isPeerConnected,
      isAndroidServer: autoSync.isAndroidServer,
      primaryIp: localIps.isNotEmpty ? localIps.first : null,
      wifiSsid: autoSync.wifiSsid,
      canRequestWifiName: autoSync.isAndroidServer && !autoSync.hasLocationPermission && autoSync.wifiSsid == null,
      onRequestWifiName: () => unawaited(ref.notifier(autoPhotoSyncProvider).requestAndroidLocationForWifiName()),
    );

    return Stack(
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: ResponsiveListView.defaultMaxWidth),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: ColumnListView(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isNarrow) ...[
                    Align(
                      alignment: Alignment.centerRight,
                      child: cornerIcons,
                    ),
                    const SizedBox(height: 4),
                    wifiBanner,
                  ] else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: wifiBanner),
                        const SizedBox(width: 6),
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: cornerIcons,
                        ),
                      ],
                    ),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(height: 10),
                        InitialFadeTransition(
                          duration: const Duration(milliseconds: 300),
                          delay: const Duration(milliseconds: 200),
                          child: Consumer(
                            builder: (context, ref) {
                              final animations = ref.watch(animationProvider);
                              final activeTab = ref.watch(homePageControllerProvider.select((state) => state.currentTab));
                              return RotatingWidget(
                                duration: const Duration(seconds: 15),
                                spinning: serverState != null && animations && activeTab == HomeTab.receive,
                                child: const LocalSendLogo(withText: false, size: 104),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 6),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(serverState?.alias ?? alias, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w600)),
                        ),
                        InitialFadeTransition(
                          duration: const Duration(milliseconds: 300),
                          delay: const Duration(milliseconds: 350),
                          child: Text(
                            serverState == null ? t.general.offline : localIps.map((ip) => '#${ip.visualId}').toSet().join(' '),
                            style: TextStyle(
                              fontSize: 15,
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                        if (autoSync.running)
                          Padding(
                            padding: const EdgeInsets.only(top: 14),
                            child: _AutoPhotoSyncCard(
                              state: autoSync,
                              onApprove: () => unawaited(ref.notifier(autoPhotoSyncProvider).approvePendingClient()),
                              onReject: () => ref.notifier(autoPhotoSyncProvider).rejectPendingClient(),
                              onRequestPermission: () => unawaited(ref.notifier(autoPhotoSyncProvider).requestAndroidPhotoPermission()),
                              onRequestBatteryExemption: () => unawaited(ref.notifier(autoPhotoSyncProvider).requestAndroidBatteryExemption()),
                              onOpenOemBackgroundSettings: () => unawaited(ref.notifier(autoPhotoSyncProvider).openOemBackgroundSettings()),
                              onSelectPhoneToPair: () => unawaited(_showPhoneBindPicker(autoSync.unpairedPhones)),
                              onSyncNow: () => unawaited(ref.notifier(autoPhotoSyncProvider).syncNow()),
                            ),
                          ),
                        if (checkPlatformWithFileSystem())
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: _SaveFolderCard(
                              destination: destination,
                              isAndroid: autoSync.isAndroidServer,
                              organizeByDate: !autoSync.isAndroidServer && autoSync.organizeByDate,
                              onChangeFolder: () => unawaited(_pickSaveFolder()),
                              onOpenFolder: () => unawaited(_openSaveFolder()),
                            ),
                          ),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 260),
                          curve: Curves.easeOutCubic,
                          child: readyDevices.isEmpty
                              ? const SizedBox.shrink()
                              : Padding(
                                  padding: const EdgeInsets.only(top: 10),
                                  child: Column(
                                    children: [
                                      for (final device in readyDevices)
                                        Padding(
                                          padding: const EdgeInsets.only(bottom: 8),
                                          child: _IncomingReadyCard(
                                            device: device,
                                            nameOverride: favorites.findDevice(device)?.alias,
                                            onReceive: () => unawaited(
                                              _openPullDialog(device, favorites.findDevice(device)?.alias),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                        ),
                        const SizedBox(height: 8),
                      ],
                    ),
                  ),
                  Center(
                    child: FilledButton.tonalIcon(
                      onPressed: () => unawaited(_onTapManualPull(nearbyDevices, readyDevices)),
                      icon: const Icon(Icons.download_rounded, size: 17),
                      label: const Text('从附近设备拉取'),
                    ),
                  ),
                  const SizedBox(height: 4),
                ],
              ),
            ),
          ),
        ),
        _InfoBox(
          serverState: serverState,
          localIps: localIps,
          showAdvanced: _showAdvanced,
        ),
      ],
    );
  }
}

class _WifiReminderBanner extends StatelessWidget {
  final bool online;
  final bool connected;
  final bool isAndroidServer;
  final String? primaryIp;
  final String? wifiSsid;
  final bool canRequestWifiName;
  final VoidCallback onRequestWifiName;

  const _WifiReminderBanner({
    required this.online,
    required this.connected,
    required this.isAndroidServer,
    required this.primaryIp,
    required this.wifiSsid,
    required this.canRequestWifiName,
    required this.onRequestWifiName,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final accentColor = !online ? colors.error : (connected ? Colors.green.shade700 : colors.primary);
    final bgColor = !online ? colors.errorContainer.withValues(alpha: 0.6) : colors.primaryContainer.withValues(alpha: 0.5);

    final String statusLabel;
    final Color statusDotColor;
    final Color statusTextColor;
    if (!online) {
      statusLabel = '未连接';
      statusDotColor = colors.error;
      statusTextColor = colors.error;
    } else if (connected) {
      statusLabel = '已连接';
      statusDotColor = Colors.green;
      statusTextColor = Colors.green.shade800;
    } else {
      statusLabel = '未连接';
      statusDotColor = Colors.orange;
      statusTextColor = Colors.orange.shade900;
    }

    final String wifiLabel;
    if (!online) {
      wifiLabel = '未连接 Wi-Fi';
    } else if (wifiSsid != null && wifiSsid!.isNotEmpty) {
      wifiLabel = 'Wi-Fi：$wifiSsid';
    } else if (isAndroidServer) {
      wifiLabel = 'Wi-Fi 名称未知';
    } else {
      wifiLabel = '有线局域网 / Wi-Fi';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: accentColor.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                online ? Icons.wifi_rounded : Icons.wifi_off_rounded,
                size: 17,
                color: accentColor,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  online ? '请确保电脑与手机连接在同一个 Wi-Fi 下' : '未检测到局域网 Wi-Fi，请检查网络',
                  style: textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: online ? colors.onPrimaryContainer : colors.onErrorContainer,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              Expanded(
                child: canRequestWifiName
                    ? InkWell(
                        onTap: onRequestWifiName,
                        borderRadius: BorderRadius.circular(6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.location_on_outlined, size: 13, color: colors.primary),
                            const SizedBox(width: 3),
                            Flexible(
                              child: Text(
                                '点此显示当前 Wi-Fi 名称',
                                style: textTheme.labelSmall?.copyWith(
                                  color: colors.primary,
                                  fontWeight: FontWeight.w600,
                                  decoration: TextDecoration.underline,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      )
                    : Text(
                        wifiLabel,
                        style: textTheme.labelSmall?.copyWith(
                          color: online ? colors.onPrimaryContainer.withValues(alpha: 0.88) : colors.onErrorContainer,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: colors.surface.withValues(alpha: 0.88),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: statusDotColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      primaryIp != null ? '$primaryIp · $statusLabel' : statusLabel,
                      style: textTheme.labelSmall?.copyWith(
                        color: statusTextColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SaveFolderCard extends StatelessWidget {
  final String? destination;
  final bool isAndroid;
  final bool organizeByDate;
  final VoidCallback onChangeFolder;
  final VoidCallback onOpenFolder;

  const _SaveFolderCard({
    required this.destination,
    required this.isAndroid,
    required this.organizeByDate,
    required this.onChangeFolder,
    required this.onOpenFolder,
  });

  String _formatDisplayPath() {
    if (!isAndroid) {
      return destination ?? '默认下载文件夹 (Downloads)';
    }
    if (destination == null || destination!.isEmpty) {
      return '手机存储 / Download';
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
          final prefix = volume == 'primary' ? '手机存储' : '外部存储';
          return rel.isEmpty ? prefix : '$prefix / $rel';
        }
      }
      return decoded;
    }
    const prefix = '/storage/emulated/0/';
    if (raw.startsWith(prefix)) {
      return '手机存储 / ${raw.substring(prefix.length).replaceAll('/', ' / ')}';
    }
    return raw;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final displayPath = _formatDisplayPath();

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: Material(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpenFolder,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.folder_rounded, color: colors.primary, size: 19),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text('保存到文件夹', style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                          if (organizeByDate) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: colors.primaryContainer.withValues(alpha: 0.75),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '按日期归档',
                                style: textTheme.labelSmall?.copyWith(
                                  color: colors.onPrimaryContainer,
                                  fontSize: 10,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Tooltip(
                        message: displayPath,
                        child: Text(
                          displayPath,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                TextButton(
                  onPressed: onChangeFolder,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  ),
                  child: const Text('更改'),
                ),
                IconButton(
                  tooltip: '打开文件夹',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.folder_open_rounded, size: 19),
                  onPressed: onOpenFolder,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AutoPhotoSyncCard extends StatelessWidget {
  final AutoPhotoSyncState state;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  final VoidCallback onRequestPermission;
  final VoidCallback onRequestBatteryExemption;
  final VoidCallback onOpenOemBackgroundSettings;
  final VoidCallback onSelectPhoneToPair;
  final VoidCallback onSyncNow;

  const _AutoPhotoSyncCard({
    required this.state,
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
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    // Android: one-time pairing approval card when a new PC connects.
    final pending = state.pendingPairing;
    if (state.isAndroidServer && pending != null) {
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colors.primaryContainer.withValues(alpha: 0.78),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: colors.primary.withValues(alpha: 0.3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.photo_library_rounded, color: colors.primary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '允许 ${pending.alias} 自动同步照片和视频？',
                      style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '只需授权一次。之后回到办公室连接同一 Wi-Fi，电脑将自动静默拉取新照片和视频，无需任何操作。',
                style: textTheme.bodySmall?.copyWith(color: colors.onPrimaryContainer.withValues(alpha: 0.85)),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: onReject, child: const Text('拒绝')),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: onApprove, child: const Text('始终允许')),
                ],
              ),
            ],
          ),
        ),
      );
    }

    // Android: missing media permission prompt.
    if (state.isAndroidServer && !state.hasPhotoPermission) {
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              Icon(Icons.photo_camera_outlined, color: colors.primary, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '授予相册与视频权限即可开启回办公室自动同步',
                  style: textTheme.bodySmall,
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(onPressed: onRequestPermission, child: const Text('授权')),
            ],
          ),
        ),
      );
    }

    // Desktop: multiple phones discovered on office LAN before pairing.
    if (!state.isAndroidServer && state.unpairedPhones.isNotEmpty) {
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: colors.primaryContainer.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.primary.withValues(alpha: 0.28)),
          ),
          child: Row(
            children: [
              Icon(Icons.devices_rounded, color: colors.primary, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '发现 ${state.unpairedPhones.length} 台手机，请选择要绑定的设备',
                      style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      '1 对 1 绑定后仅同步您的手机，不会误连同事设备',
                      style: textTheme.bodySmall?.copyWith(color: colors.onPrimaryContainer.withValues(alpha: 0.85)),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: onSelectPhoneToPair,
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                ),
                child: const Text('选择绑定'),
              ),
            ],
          ),
        ),
      );
    }

    // Desktop: waiting for one-time tap on phone.
    if (!state.isAndroidServer && state.waitingApprovalPhoneAlias != null) {
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: colors.primaryContainer.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.primary.withValues(alpha: 0.25)),
          ),
          child: Row(
            children: [
              Icon(Icons.touch_app_rounded, color: colors.primary, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '请在手机「${state.waitingApprovalPhoneAlias}」上点一次「始终允许」，之后永久 1 对 1 全自动同步。',
                  style: textTheme.bodySmall?.copyWith(color: colors.onPrimaryContainer),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // Desktop: actively syncing photos/videos in the background.
    if (!state.isAndroidServer && state.isSyncing) {
      final progress = state.currentBatchTotal > 0 ? (state.currentBatchIndex / state.currentBatchTotal).clamp(0.0, 1.0) : null;
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '正在自动同步 (${state.currentBatchIndex}/${state.currentBatchTotal})',
                    style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: colors.primary),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: progress, minHeight: 5),
              ),
              if (state.currentFileName.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  state.currentFileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                ),
              ],
            ],
          ),
        ),
      );
    }

    // Idle status card on both Android and Desktop.
    final bool hasOnlinePhone = state.onlinePhoneAliases.isNotEmpty;
    final String title;
    if (state.isAndroidServer) {
      if (state.pcConnected) {
        final pcName = state.connectedPeerAlias ?? state.lastPeerAlias ?? '电脑';
        title = '已连接电脑：$pcName';
      } else if (state.trustedClientCount > 0) {
        title = '未连接到电脑';
      } else {
        title = '自动同步待配对';
      }
    } else if (hasOnlinePhone) {
      title = '已连接手机：${state.onlinePhoneAliases.join('、')}';
    } else {
      title = '请打开手机 App 并保持开启状态';
    }

    final String subtitle;
    if (state.notice != null) {
      subtitle = state.notice!;
    } else if (state.isAndroidServer) {
      if (state.pcConnected) {
        if (state.totalSyncedCount > 0) {
          subtitle = '连接成功 · 本次已同步 ${state.totalSyncedCount} 个文件';
        } else {
          subtitle = '连接成功 · 新拍摄的照片与视频将自动同步';
        }
      } else if (state.totalSyncedCount > 0) {
        subtitle = '上次已同步 ${state.totalSyncedCount} 个文件至 ${state.lastPeerAlias ?? '电脑'} · 等待电脑连接';
      } else if (state.trustedClientCount > 0) {
        subtitle = '等待电脑「${state.lastPeerAlias ?? '已配对电脑'}」连接（同一 Wi-Fi 自动同步）';
      } else {
        subtitle = '电脑端打开 LocalSend 后将自动发起一次性授权';
      }
    } else {
      final modeTag = state.syncVideos ? '照片+视频' : '仅照片';
      if (hasOnlinePhone) {
        if (state.totalSyncedCount > 0) {
          final timeText = state.lastSyncedAt != null ? ' · ${_formatTime(state.lastSyncedAt!)}' : '';
          subtitle = '已自动保存 ${state.totalSyncedCount} 个文件$timeText ($modeTag)';
        } else {
          subtitle = '连接正常，有新拍摄的照片或视频将自动同步 ($modeTag)';
        }
      } else if (state.totalSyncedCount > 0) {
        final timeText = state.lastSyncedAt != null ? ' · ${_formatTime(state.lastSyncedAt!)}' : '';
        final peerText = state.lastPeerAlias != null ? ' · ${state.lastPeerAlias}' : '';
        subtitle = '上次已同步 ${state.totalSyncedCount} 个文件$peerText$timeText';
      } else if (state.boundPhoneAliases.isNotEmpty) {
        subtitle = '已绑定「${state.boundPhoneAliases.join('、')}」，打开手机端后自动恢复同步';
      } else {
        subtitle = '手机端打开 LocalSend 并连入同一 Wi-Fi 后自动同步$modeTag';
      }
    }

    final statusDotColor = state.isAndroidServer
        ? (state.pcConnected ? Colors.green : Colors.orange)
        : (hasOnlinePhone ? Colors.green : Colors.orange);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: statusDotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (!state.isAndroidServer)
                  IconButton(
                    tooltip: '立即检查同步',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.sync_rounded, size: 19),
                    onPressed: onSyncNow,
                  ),
              ],
            ),
          ),
          if (state.isAndroidServer) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: colors.secondaryContainer.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Row(
                children: [
                  Icon(Icons.shield_rounded, size: 18, color: colors.onSecondaryContainer),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      state.batteryOptimizationIgnored ? '锁屏保活：请在系统耗电管理开启「允许完全后台行为、允许自启动」并在多任务上锁' : '防锁屏断开：先关闭电池优化，再开启「允许完全后台行为」并多任务上锁',
                      style: textTheme.bodySmall?.copyWith(color: colors.onSecondaryContainer),
                    ),
                  ),
                  const SizedBox(width: 6),
                  FilledButton.tonal(
                    onPressed: state.batteryOptimizationIgnored ? onOpenOemBackgroundSettings : onRequestBatteryExemption,
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    ),
                    child: Text(state.batteryOptimizationIgnored ? '后台设置' : '去设置'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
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
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final displayName = nameOverride ?? device.alias;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: colors.primaryContainer.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: colors.primary.withValues(alpha: 0.28),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(device.deviceType.icon, color: colors.primary, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: const BoxDecoration(
                          color: Colors.green,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          displayName,
                          style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '已准备好文件，点击即可接收',
                    style: textTheme.bodySmall?.copyWith(color: colors.onPrimaryContainer.withValues(alpha: 0.8)),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: onReceive,
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('立即接收'),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoBox extends StatelessWidget {
  final ServerState? serverState;
  final List<String> localIps;
  final bool showAdvanced;

  const _InfoBox({
    required this.serverState,
    required this.localIps,
    required this.showAdvanced,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedCrossFade(
      crossFadeState: showAdvanced ? CrossFadeState.showSecond : CrossFadeState.showFirst,
      duration: const Duration(milliseconds: 200),
      firstChild: Container(),
      secondChild: Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 56, 15, 15),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(15),
              child: Table(
                columnWidths: const {
                  0: IntrinsicColumnWidth(),
                  1: IntrinsicColumnWidth(),
                  2: IntrinsicColumnWidth(),
                },
                children: [
                  TableRow(
                    children: [
                      Text(t.receiveTab.infoBox.alias),
                      const SizedBox(width: 10),
                      Padding(
                        padding: const EdgeInsets.only(right: 30),
                        child: SelectableText(serverState?.alias ?? '-'),
                      ),
                    ],
                  ),
                  TableRow(
                    children: [
                      Text(t.receiveTab.infoBox.ip),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (localIps.isEmpty) Text(t.general.unknown),
                          ...localIps.map((ip) => SelectableText(ip)),
                        ],
                      ),
                    ],
                  ),
                  TableRow(
                    children: [
                      Text(t.receiveTab.infoBox.port),
                      const SizedBox(width: 10),
                      SelectableText(serverState?.port.toString() ?? '-'),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
