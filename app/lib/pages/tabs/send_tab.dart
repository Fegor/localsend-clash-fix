import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/config/landrop_design.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/model/send_mode.dart';
import 'package:localsend_app/pages/device_details_page.dart';
import 'package:localsend_app/pages/pull_share_page.dart';
import 'package:localsend_app/pages/selected_files_page.dart';
import 'package:localsend_app/pages/tabs/send_tab_vm.dart';
import 'package:localsend_app/pages/troubleshoot_page.dart';
import 'package:localsend_app/provider/animation_provider.dart';
import 'package:localsend_app/provider/file_transfer_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/scan_facade.dart';
import 'package:localsend_app/provider/network/send_provider.dart';
import 'package:localsend_app/provider/selection/selected_sending_files_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/util/favorites.dart';
import 'package:localsend_app/util/native/file_picker.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/widget/dialogs/add_file_dialog.dart';
import 'package:localsend_app/widget/dialogs/pull_from_peer_dialog.dart';
import 'package:localsend_app/widget/dialogs/send_mode_help_dialog.dart';
import 'package:localsend_app/widget/file_thumbnail.dart';
import 'package:localsend_app/widget/list_tile/device_list_tile.dart';
import 'package:localsend_app/widget/list_tile/device_placeholder_list_tile.dart';
import 'package:localsend_app/widget/rotating_widget.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/model/session_status.dart';
import 'package:localsend_isolates/util/file_size_helper.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:routerino/routerino.dart';

final pickerOptions = FilePickerOption.getOptionsForPlatform();

class SendTab extends StatelessWidget {
  const SendTab();

  @override
  Widget build(BuildContext context) {
    return ViewModelBuilder(
      provider: (ref) => sendTabVmProvider,
      init: (context) async => context.global.dispatchAsync(SendTabInitAction(context)), // ignore: discarded_futures
      builder: (context, vm) {
        final ref = context.ref;
        final c = LanDropColors.of(context);
        final isCompact = MediaQuery.sizeOf(context).width < 600;
        final padH = isCompact ? 16.0 : 28.0;
        final totalBytes = vm.selectedFiles.fold<int>(0, (prev, curr) => prev + curr.size);

        return ListView(
          padding: EdgeInsets.fromLTRB(padH, isCompact ? 14 : 20, padH, 24),
          children: [
            Row(
              children: [
                Text(
                  'Send Files',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    color: c.textPrimary,
                  ),
                ),
                const Spacer(),
                if (vm.selectedFiles.isNotEmpty)
                  LanDropTintedPill(
                    label: 'Clear',
                    height: 30,
                    onPressed: () => ref.redux(selectedSendingFilesProvider).dispatch(ClearSelectionAction()),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            if (vm.selectedFiles.isEmpty)
              LanDropCard(
                borderRadius: 18,
                borderColor: c.accentBorder,
                padding: EdgeInsets.symmetric(horizontal: isCompact ? 14 : 20, vertical: isCompact ? 18 : 22),
                onTap: pickerOptions.isNotEmpty
                    ? () async => ref.global.dispatchAsync(
                        PickFileAction(
                          option: pickerOptions.first,
                          context: context,
                        ),
                      )
                    : null,
                child: Column(
                  children: [
                    LanDropIconBadge(
                      icon: Icons.add_rounded,
                      backgroundColor: c.accentSoft,
                      iconColor: c.accent,
                      size: 46,
                      iconSize: 24,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      checkPlatformIsDesktop() ? 'Drop files here or click to select' : 'Select photos, videos, or files',
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: c.textPrimary),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Photos, videos, documents, or entire folders',
                      style: TextStyle(fontSize: 12, color: c.textSecondary),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: pickerOptions.map((option) {
                        return LanDropTintedPill(
                          label: option.label,
                          icon: option.icon,
                          height: 32,
                          onPressed: () async => ref.global.dispatchAsync(
                            PickFileAction(
                              option: option,
                              context: context,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              )
            else
              LanDropCard(
                borderRadius: 16,
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${vm.selectedFiles.length} ${vm.selectedFiles.length == 1 ? 'file' : 'files'} ready · '
                                '${totalBytes.asReadableFileSize}',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: c.textPrimary,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Click Send on any nearby device below',
                                style: TextStyle(fontSize: 12, color: c.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        LanDropTintedPill(
                          label: 'Add More',
                          icon: Icons.add_rounded,
                          height: 30,
                          onPressed: () async {
                            if (pickerOptions.length == 1) {
                              await ref.global.dispatchAsync(
                                PickFileAction(
                                  option: pickerOptions.first,
                                  context: context,
                                ),
                              );
                              return;
                            }
                            await AddFileDialog.open(
                              context: context,
                              options: pickerOptions,
                            );
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: defaultThumbnailSize,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        itemCount: vm.selectedFiles.length,
                        itemBuilder: (context, index) {
                          final file = vm.selectedFiles[index];
                          return Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: SmartFileThumbnail.fromCrossFile(file),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        LanDropTintedPill(
                          label: 'Edit',
                          icon: Icons.edit_outlined,
                          height: 30,
                          onPressed: () async {
                            await context.push(() => const SelectedFilesPage());
                          },
                        ),
                        if (!checkPlatformIsDesktop())
                          LanDropTintedPill(
                            label: 'Ready for PC to Pull',
                            icon: Icons.laptop_windows_rounded,
                            height: 30,
                            onPressed: () async {
                              await context.push(() => PullSharePage(files: vm.selectedFiles));
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 18),
            Row(
              children: [
                Text(
                  'NEARBY DEVICES · SAME WI-FI',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.55,
                    color: c.textTertiary,
                  ),
                ),
                const Spacer(),
                _ScanButton(ips: vm.localIps),
                const SizedBox(width: 6),
                LanDropTintedIconButton(
                  icon: Icons.ads_click_rounded,
                  tooltip: 'Send by IP address',
                  width: 32,
                  height: 30,
                  iconSize: 16,
                  onPressed: () async => vm.onTapAddress(context),
                ),
                const SizedBox(width: 6),
                LanDropTintedIconButton(
                  icon: Icons.favorite_border_rounded,
                  tooltip: 'Favorites',
                  width: 32,
                  height: 30,
                  iconSize: 16,
                  onPressed: () async => await vm.onTapFavorite(context),
                ),
                const SizedBox(width: 6),
                _SendModeButton(
                  onSelect: (mode) async => vm.onTapSendMode(context, mode),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (vm.nearbyDevices.isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Opacity(
                  opacity: 0.35,
                  child: DevicePlaceholderListTile(),
                ),
              ),
            for (final device in vm.nearbyDevices)
              Builder(
                builder: (context) {
                  final favoriteEntry = vm.favoriteDevices.findDevice(device);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Hero(
                      tag: 'device-${device.ip}',
                      child: vm.sendMode == SendMode.multiple
                          ? _MultiSendDeviceListTile(
                              device: device,
                              isFavorite: favoriteEntry != null,
                              nameOverride: favoriteEntry?.alias,
                              vm: vm,
                            )
                          : DeviceListTile(
                              device: device,
                              isFavorite: favoriteEntry != null,
                              nameOverride: favoriteEntry?.alias,
                              onSendTap: () async => await vm.onTapDevice(context, device),
                              onDetailsTap: () async => await context.push(() => DeviceDetailsPage(device: device)),
                              onPullTap: device.ip != null && device.download
                                  ? () async => await PullFromPeerDialog.open(
                                      context: context,
                                      device: device,
                                      nameOverride: favoriteEntry?.alias,
                                    )
                                  : null,
                              onTap: () async => await vm.onTapDevice(context, device),
                            ),
                    ),
                  );
                },
              ),
            const SizedBox(height: 6),
            Center(
              child: TextButton(
                onPressed: () async {
                  await context.push(() => const TroubleshootPage());
                },
                style: TextButton.styleFrom(
                  foregroundColor: c.textTertiary,
                  textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                ),
                child: const Text('Troubleshoot'),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ScanButton extends StatelessWidget {
  final List<String> ips;

  const _ScanButton({required this.ips});

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    final (scanningFavorites, scanningIps) = context.ref.watch(nearbyDevicesProvider.select((s) => (s.runningFavoriteScan, s.runningIps)));
    final animations = context.ref.watch(animationProvider);
    final spinning = (scanningFavorites || scanningIps.isNotEmpty) && animations;

    if (ips.length <= StartSmartScan.maxInterfaces) {
      return RotatingWidget(
        duration: const Duration(seconds: 2),
        spinning: spinning,
        reverse: true,
        child: LanDropTintedIconButton(
          icon: Icons.sync_rounded,
          tooltip: 'Rescan nearby devices',
          width: 32,
          height: 30,
          iconSize: 16,
          onPressed: () async {
            context.redux(nearbyDevicesProvider).dispatch(ClearFoundDevicesAction());
            await context.global.dispatchAsync(StartSmartScan());
          },
        ),
      );
    }

    return PopupMenuButton<String>(
      tooltip: 'Rescan subnet',
      offset: const Offset(0, 36),
      onSelected: (ip) async {
        context.redux(nearbyDevicesProvider).dispatch(ClearFoundDevicesAction());
        await context.global.dispatchAsync(StartLegacySubnetScan(subnets: [ip]));
      },
      itemBuilder: (_) => [
        for (final ip in ips)
          PopupMenuItem(
            value: ip,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _RotatingSyncIcon(ip),
                const SizedBox(width: 10),
                Text(ip),
              ],
            ),
          ),
      ],
      child: Container(
        width: 32,
        height: 30,
        decoration: BoxDecoration(
          color: c.accentSoft,
          borderRadius: BorderRadius.circular(999),
        ),
        child: RotatingWidget(
          duration: const Duration(seconds: 2),
          spinning: spinning,
          reverse: true,
          child: Icon(Icons.sync_rounded, size: 16, color: c.accent),
        ),
      ),
    );
  }
}

class _RotatingSyncIcon extends StatelessWidget {
  final String ip;

  const _RotatingSyncIcon(this.ip);

  @override
  Widget build(BuildContext context) {
    final scanningIps = context.ref.watch(nearbyDevicesProvider.select((s) => s.runningIps));
    return RotatingWidget(
      duration: const Duration(seconds: 2),
      spinning: scanningIps.contains(ip),
      reverse: true,
      child: const Icon(Icons.sync_rounded, size: 18),
    );
  }
}

class _SendModeButton extends StatelessWidget {
  final void Function(SendMode mode) onSelect;

  const _SendModeButton({required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    return PopupMenuButton<int>(
      tooltip: 'Send mode',
      offset: const Offset(0, 36),
      onSelected: (mode) async {
        switch (mode) {
          case 0:
            onSelect(SendMode.single);
            break;
          case 1:
            onSelect(SendMode.multiple);
            break;
          case 2:
            onSelect(SendMode.link);
            break;
          case -1:
            await showDialog<void>(context: context, builder: (_) => const SendModeHelpDialog());
            break;
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 0,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Consumer(
                builder: (context, ref) {
                  final sendMode = ref.watch(settingsProvider.select((s) => s.sendMode));
                  return Visibility(
                    visible: sendMode == SendMode.single,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: Icon(Icons.check_circle_rounded, size: 18, color: c.accent),
                  );
                },
              ),
              const SizedBox(width: 10),
              const Text('Single recipient'),
            ],
          ),
        ),
        PopupMenuItem(
          value: 1,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Consumer(
                builder: (context, ref) {
                  final sendMode = ref.watch(settingsProvider.select((s) => s.sendMode));
                  return Visibility(
                    visible: sendMode == SendMode.multiple,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: Icon(Icons.check_circle_rounded, size: 18, color: c.accent),
                  );
                },
              ),
              const SizedBox(width: 10),
              const Text('Multiple recipients'),
            ],
          ),
        ),
        PopupMenuItem(
          value: 2,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: 18),
              const SizedBox(width: 10),
              const Text('Share via link'),
            ],
          ),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: -1,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.help_outline_rounded, size: 18),
              SizedBox(width: 10),
              Text('Mode help'),
            ],
          ),
        ),
      ],
      child: Container(
        width: 32,
        height: 30,
        decoration: BoxDecoration(
          color: c.accentSoft,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Icon(Icons.tune_rounded, size: 16, color: c.accent),
      ),
    );
  }
}

class _MultiSendDeviceListTile extends StatelessWidget {
  final Device device;
  final bool isFavorite;
  final String? nameOverride;
  final SendTabVm vm;

  const _MultiSendDeviceListTile({
    required this.device,
    required this.isFavorite,
    required this.nameOverride,
    required this.vm,
  });

  @override
  Widget build(BuildContext context) {
    final ref = context.ref;
    final session = ref.watch(sendProvider).values.firstWhereOrNull((s) => s.target.ip == device.ip);
    final String? info;
    final double? progress;
    if (session != null) {
      final files = session.files.values.where((f) => f.token != null);
      final transferNotifier = ref.watch(fileTransferProvider);
      final currBytes = files.fold<int>(
        0,
        (prev, curr) => prev + ((transferNotifier.getProgress(sessionId: session.sessionId, fileId: curr.file.id) * curr.file.size).round()),
      );
      final totalBytes = files.fold<int>(0, (prev, curr) => prev + curr.file.size);
      progress = totalBytes == 0 ? 0 : currBytes / totalBytes;
      info = session.hashedFileCount < session.files.length
          ? t.sendPage.calculatingChecksum(curr: session.hashedFileCount, n: session.files.length)
          : session.status.humanString;
    } else {
      progress = null;
      info = null;
    }
    return DeviceListTile(
      device: device,
      info: info,
      progress: progress,
      isFavorite: isFavorite,
      nameOverride: nameOverride,
      onSendTap: () async => await vm.onTapDeviceMultiSend(context, device),
      onDetailsTap: () async => await context.push(() => DeviceDetailsPage(device: device)),
      onTap: () async => await vm.onTapDeviceMultiSend(context, device),
    );
  }
}

extension on SessionStatus {
  String? get humanString {
    switch (this) {
      case SessionStatus.waiting:
        return 'Waiting…';
      case SessionStatus.recipientBusy:
        return 'Recipient busy';
      case SessionStatus.declined:
        return 'Declined';
      case SessionStatus.tooManyAttempts:
        return 'Too many attempts';
      case SessionStatus.sending:
        return null;
      case SessionStatus.finished:
        return 'Sent';
      case SessionStatus.finishedWithErrors:
        return 'Finished with errors';
      case SessionStatus.canceledBySender:
        return 'Canceled';
      case SessionStatus.canceledByReceiver:
        return 'Canceled by recipient';
    }
  }
}
