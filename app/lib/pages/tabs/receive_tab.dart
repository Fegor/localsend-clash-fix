import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/model/state/server/server_state.dart';
import 'package:localsend_app/pages/changelog_page.dart';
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
import 'package:localsend_app/provider/version_provider.dart';
import 'package:localsend_app/provider/whats_new_provider.dart';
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
import 'package:localsend_app/widget/dialogs/whats_new_dialog.dart';
import 'package:localsend_app/widget/local_send_logo.dart';
import 'package:localsend_app/widget/responsive_list_view.dart';
import 'package:localsend_app/widget/rotating_widget.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/util/sleep.dart';
import 'package:refena_flutter/addons.dart';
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
    final versionText = context.watch(versionProvider).maybeWhen(data: (v) => 'v${v.version}', orElse: () => 'v1.19.3');
    final readyDevices = nearbyDevices.where((d) => d.download || _probedReadyFingerprints.contains(d.fingerprint)).toList();

    return Stack(
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: ResponsiveListView.defaultMaxWidth),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 58, 24, 24),
              child: ColumnListView(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: _WifiReminderBanner(
                      online: serverState != null && localIps.isNotEmpty,
                      primaryIp: localIps.isNotEmpty ? localIps.first : null,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(height: 16),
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
                                child: const LocalSendLogo(withText: false),
                              );
                            },
                          ),
                        ),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(serverState?.alias ?? alias, style: const TextStyle(fontSize: 42, fontWeight: FontWeight.w600)),
                        ),
                        InitialFadeTransition(
                          duration: const Duration(milliseconds: 300),
                          delay: const Duration(milliseconds: 400),
                          child: Text(
                            serverState == null ? t.general.offline : localIps.map((ip) => '#${ip.visualId}').toSet().join(' '),
                            style: TextStyle(
                              fontSize: 20,
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                        if (autoSync.running)
                          Padding(
                            padding: const EdgeInsets.only(top: 18),
                            child: _AutoPhotoSyncCard(
                              state: autoSync,
                              onApprove: () => unawaited(ref.notifier(autoPhotoSyncProvider).approvePendingClient()),
                              onReject: () => ref.notifier(autoPhotoSyncProvider).rejectPendingClient(),
                              onRequestPermission: () => unawaited(ref.notifier(autoPhotoSyncProvider).requestAndroidPhotoPermission()),
                              onRequestBatteryExemption: () => unawaited(ref.notifier(autoPhotoSyncProvider).requestAndroidBatteryExemption()),
                              onSyncNow: () => unawaited(ref.notifier(autoPhotoSyncProvider).syncNow()),
                            ),
                          ),
                        if (checkPlatformWithFileSystem())
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: _SaveFolderCard(
                              destination: destination,
                              organizeByDate: autoSync.organizeByDate,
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
                                  padding: const EdgeInsets.only(top: 14),
                                  child: Column(
                                    children: [
                                      for (final device in readyDevices)
                                        Padding(
                                          padding: const EdgeInsets.only(bottom: 10),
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
                        const SizedBox(height: 12),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Center(
                      child: FilledButton.tonalIcon(
                        onPressed: () => unawaited(_onTapManualPull(nearbyDevices, readyDevices)),
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: const Text('从附近设备拉取'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
              ),
            ),
          ),
        ),
        _VersionBrandBadge(versionText: versionText),
        _InfoBox(
          serverState: serverState,
          localIps: localIps,
          showAdvanced: _showAdvanced,
        ),
        _CornerButtons(
          showAdvanced: _showAdvanced,
          showHistoryButton: _showHistoryButton,
          toggleAdvanced: _toggleAdvanced,
        ),
      ],
    );
  }
}

class _VersionBrandBadge extends StatelessWidget {
  final String versionText;

  const _VersionBrandBadge({required this.versionText});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Align(
      alignment: Alignment.topLeft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.6)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.verified_rounded, size: 15, color: colors.primary),
              const SizedBox(width: 6),
              Text(
                '$versionText · Jeff Modified',
                style: textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colors.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WifiReminderBanner extends StatelessWidget {
  final bool online;
  final String? primaryIp;

  const _WifiReminderBanner({
    required this.online,
    required this.primaryIp,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final accentColor = online ? colors.primary : colors.error;
    final bgColor = online ? colors.primaryContainer.withValues(alpha: 0.52) : colors.errorContainer.withValues(alpha: 0.6);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: accentColor.withValues(alpha: 0.25)),
        ),
        child: Row(
          children: [
            Icon(
              online ? Icons.wifi_rounded : Icons.wifi_off_rounded,
              size: 19,
              color: accentColor,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                online ? '请确保电脑与手机连接在同一个 Wi-Fi 下' : '未检测到局域网 Wi-Fi，请检查网络连接',
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: online ? colors.onPrimaryContainer : colors.onErrorContainer,
                ),
              ),
            ),
            if (online && primaryIp != null) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: colors.surface.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  primaryIp!,
                  style: textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SaveFolderCard extends StatelessWidget {
  final String? destination;
  final bool organizeByDate;
  final VoidCallback onChangeFolder;
  final VoidCallback onOpenFolder;

  const _SaveFolderCard({
    required this.destination,
    required this.organizeByDate,
    required this.onChangeFolder,
    required this.onOpenFolder,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final displayPath = destination ?? '默认下载文件夹 (Downloads)';

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(Icons.folder_rounded, color: colors.primary, size: 21),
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
            const SizedBox(width: 8),
            TextButton(
              onPressed: onChangeFolder,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              ),
              child: const Text('更改'),
            ),
            IconButton(
              tooltip: '打开文件夹',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.folder_open_rounded, size: 20),
              onPressed: onOpenFolder,
            ),
          ],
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
  final VoidCallback onSyncNow;

  const _AutoPhotoSyncCard({
    required this.state,
    required this.onApprove,
    required this.onReject,
    required this.onRequestPermission,
    required this.onRequestBatteryExemption,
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
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colors.primaryContainer.withValues(alpha: 0.78),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: colors.primary.withValues(alpha: 0.3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.photo_library_rounded, color: colors.primary, size: 22),
                  const SizedBox(width: 10),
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
              const SizedBox(height: 12),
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
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: [
              Icon(Icons.photo_camera_outlined, color: colors.primary, size: 22),
              const SizedBox(width: 12),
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

    // Desktop: waiting for one-time tap on phone.
    if (!state.isAndroidServer && state.waitingApprovalPhoneAlias != null) {
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: colors.primaryContainer.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: colors.primary.withValues(alpha: 0.25)),
          ),
          child: Row(
            children: [
              Icon(Icons.touch_app_rounded, color: colors.primary, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '请在手机「${state.waitingApprovalPhoneAlias}」上点一次「始终允许」，之后永久全自动同步。',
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
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(18),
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
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: progress, minHeight: 5),
              ),
              if (state.currentFileName.isNotEmpty) ...[
                const SizedBox(height: 6),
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

    // Calm idle status card on both Android and Desktop.
    final bool hasOnlinePhone = state.onlinePhoneAliases.isNotEmpty;
    final String title;
    if (state.isAndroidServer) {
      title = state.trustedClientCount > 0 ? '自动照片/视频同步已就绪' : '自动同步待配对';
    } else if (hasOnlinePhone) {
      title = '已连接手机：${state.onlinePhoneAliases.join('、')}';
    } else {
      title = '自动同步待命中';
    }

    final String subtitle;
    if (state.notice != null) {
      subtitle = state.notice!;
    } else if (state.isAndroidServer) {
      if (state.totalSyncedCount > 0) {
        subtitle = '本次已同步 ${state.totalSyncedCount} 个文件至 ${state.lastPeerAlias ?? '电脑'}';
      } else if (state.trustedClientCount > 0) {
        subtitle = '回到同一 Wi-Fi 后将自动静默同步新照片与视频';
      } else {
        subtitle = '电脑端打开 LocalSend 后将自动发起一次性授权';
      }
    } else {
      final modeTag = state.syncVideos ? '照片+视频' : '仅照片';
      if (state.totalSyncedCount > 0) {
        final timeText = state.lastSyncedAt != null ? ' · ${_formatTime(state.lastSyncedAt!)}' : '';
        final peerText = state.lastPeerAlias != null ? ' · ${state.lastPeerAlias}' : '';
        subtitle = '已自动保存 ${state.totalSyncedCount} 个文件$peerText$timeText ($modeTag)';
      } else {
        subtitle = '手机连入同一 Wi-Fi 后将自动同步$modeTag到下方文件夹';
      }
    }

    final statusDotColor = state.isAndroidServer
        ? (state.trustedClientCount > 0 ? Colors.green : Colors.amber)
        : (hasOnlinePhone ? Colors.green : colors.primary);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(18),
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
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (!state.isAndroidServer)
                  IconButton(
                    tooltip: '立即检查同步',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.sync_rounded, size: 20),
                    onPressed: onSyncNow,
                  ),
              ],
            ),
          ),
          if (state.isAndroidServer && !state.batteryOptimizationIgnored) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: colors.secondaryContainer.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  Icon(Icons.battery_saver_rounded, size: 19, color: colors.onSecondaryContainer),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '建议忽略电池优化，防止锁屏后后台同步被系统暂停',
                      style: textTheme.bodySmall?.copyWith(color: colors.onSecondaryContainer),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    onPressed: onRequestBatteryExemption,
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    ),
                    child: const Text('去设置'),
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
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: colors.primaryContainer.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: colors.primary.withValues(alpha: 0.28),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(device.deviceType.icon, color: colors.primary, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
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
            const SizedBox(width: 10),
            FilledButton(
              onPressed: onReceive,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('立即接收'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Announces the release the app was just updated to, see [whatsNewBannerProvider].
class _WhatsNewBanner extends StatelessWidget {
  const _WhatsNewBanner();

  @override
  Widget build(BuildContext context) {
    final release = context.watch(whatsNewBannerProvider);
    if (release == null) {
      return const SizedBox();
    }

    void dismiss() => context.ref.notifier(whatsNewBannerProvider).setState((_) => null);

    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(right: 8),
      clipBehavior: Clip.antiAlias,
      shape: const StadiumBorder(),
      color: colors.secondaryContainerIfDark,
      child: InkWell(
        onTap: () async {
          final ref = context.ref;
          final showChangelog = await WhatsNewDialog.open(context, release);
          // Dismissing removes this widget, so the context is no longer usable afterwards.
          ref.notifier(whatsNewBannerProvider).setState((_) => null);
          if (showChangelog) {
            await ref.global.dispatchAsync(NavigateAction.push(const ChangelogPage()));
          }
        },
        child: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.auto_awesome, size: 18, color: colors.primary),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  t.whatsNewPage.title(version: release.version),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                onPressed: dismiss,
                tooltip: t.general.close,
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CornerButtons extends StatelessWidget {
  final bool showAdvanced;
  final bool showHistoryButton;
  final Future<void> Function() toggleAdvanced;

  const _CornerButtons({
    required this.showAdvanced,
    required this.showHistoryButton,
    required this.toggleAdvanced,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topRight,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            // The info box would cover the banner, so it is hidden together with the history button.
            if (!showAdvanced)
              Flexible(
                child: AnimatedOpacity(
                  opacity: showHistoryButton ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: const _WhatsNewBanner(),
                ),
              ),
            if (!showAdvanced)
              AnimatedOpacity(
                opacity: showHistoryButton ? 1 : 0,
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
              onPressed: toggleAdvanced,
              child: const Icon(Icons.info),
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
          padding: const EdgeInsets.all(15),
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
