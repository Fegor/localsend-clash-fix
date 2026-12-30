import 'package:flutter/material.dart';
import 'package:localsend_app/config/landrop_design.dart';
import 'package:localsend_app/pages/receive_history_page.dart';
import 'package:localsend_app/pages/tabs/settings_tab_controller.dart';
import 'package:localsend_app/provider/auto_photo_sync_provider.dart';
import 'package:localsend_app/provider/local_ip_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/provider/version_provider.dart';
import 'package:localsend_app/util/alias_generator.dart';
import 'package:localsend_app/util/native/app_update_helper.dart';
import 'package:localsend_app/util/native/device_info_helper.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:routerino/routerino.dart';

class SettingsTab extends StatelessWidget {
  const SettingsTab();

  Future<void> _showAliasDialog(
    BuildContext context,
    TextEditingController controller,
    Future<void> Function(String) onConfirm,
  ) async {
    final originalText = controller.text;
    final confirmed = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final c = LanDropColors.of(dialogContext);
        return AlertDialog(
          title: Text(
            'Device Name',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.textPrimary),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  LanDropTintedPill(
                    label: 'Hostname',
                    icon: Icons.desktop_windows_rounded,
                    height: 30,
                    onPressed: () async {
                      final systemName = await getDeviceName();
                      if (systemName == null || !dialogContext.mounted) {
                        return;
                      }
                      if (ModalRoute.of(dialogContext)?.isCurrent ?? false) {
                        controller.text = systemName;
                      }
                    },
                  ),
                  const SizedBox(width: 8),
                  LanDropTintedPill(
                    label: 'Random',
                    icon: Icons.casino_rounded,
                    height: 30,
                    onPressed: () {
                      controller.text = generateRandomAlias();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: controller,
                autofocus: true,
                onFieldSubmitted: (text) {
                  if (text.trim().isNotEmpty) {
                    dialogContext.pop(text);
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => dialogContext.pop(),
              child: const Text('Cancel'),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, _) => LanDropPrimaryPill(
                label: 'Save',
                onPressed: value.text.trim().isNotEmpty ? () => dialogContext.pop(controller.text) : null,
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != null && confirmed.trim().isNotEmpty) {
      final clean = confirmed.trim();
      controller.text = clean;
      await onConfirm(clean);
    } else {
      controller.text = originalText;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ViewModelBuilder(
      provider: (ref) => settingsTabControllerProvider,
      builder: (context, vm) {
        final ref = context.ref;
        final c = LanDropColors.of(context);
        final autoSync = context.watch(autoPhotoSyncProvider);
        final localIps = context.watch(localIpProvider.select((s) => s.localIps));
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final isDesktop = checkPlatformIsDesktop();
        final isCompact = MediaQuery.sizeOf(context).width < 600;
        final versionLabel = context
            .watch(versionProvider)
            .maybeWhen(
              data: (v) => 'v${v.version}',
              orElse: () => 'v2.0.0',
            );

        final serverAddress = vm.serverState != null && localIps.isNotEmpty
            ? '${localIps.first}:${vm.serverState!.port}'
            : (vm.serverState != null ? 'Port ${vm.serverState!.port}' : 'Offline');

        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  'Settings',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    color: c.textPrimary,
                  ),
                ),
                const Spacer(),
                LanDropTintedPill(
                  label: 'About',
                  icon: Icons.info_outline_rounded,
                  height: isCompact ? 30 : 32,
                  onPressed: () => showLanDropAboutDialog(context, versionLabel: versionLabel),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (isDesktop) ...[
              _InsetGroup(
                title: 'GENERAL',
                rows: [
                  if (checkPlatformHasTray())
                    _SettingRow(
                      label: 'Minimize to tray on close',
                      trailing: LanDropSwitch(
                        value: vm.settings.minimizeToTray,
                        onChanged: (b) async {
                          await ref.notifier(settingsProvider).setMinimizeToTray(b);
                        },
                      ),
                    ),
                  _SettingRow(
                    label: 'Launch at startup',
                    trailing: LanDropSwitch(
                      value: vm.autoStart,
                      onChanged: (_) => vm.onToggleAutoStart(context),
                    ),
                  ),
                  _SettingRow(
                    label: 'Transfer history',
                    trailing: LanDropTintedPill(
                      label: 'View',
                      icon: Icons.history_rounded,
                      height: 30,
                      onPressed: () async {
                        await context.push(() => const ReceiveHistoryPage());
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 13),
              _InsetGroup(
                title: 'AUTO PHOTO & VIDEO SYNC',
                rows: [
                  _SettingRow(
                    label: 'Organize by date (YYYY-MM-DD)',
                    trailing: LanDropSwitch(
                      value: autoSync.organizeByDate,
                      onChanged: (b) async {
                        await ref.notifier(autoPhotoSyncProvider).setOrganizeByDate(b);
                      },
                    ),
                  ),
                  _SettingRow(
                    label: 'Include videos',
                    trailing: LanDropSwitch(
                      value: autoSync.syncVideos,
                      onChanged: (b) async {
                        await ref.notifier(autoPhotoSyncProvider).setSyncVideos(b);
                      },
                    ),
                  ),
                  _SettingRow(
                    label: 'Paired phone',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 190),
                          child: Text(
                            autoSync.boundPhoneAliases.isNotEmpty ? autoSync.boundPhoneAliases.join(', ') : 'Not paired',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.textSecondary),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (autoSync.boundPhoneAliases.isNotEmpty) ...[
                          const SizedBox(width: 10),
                          LanDropTintedPill(
                            label: 'Unpair',
                            danger: true,
                            height: 29,
                            onPressed: () async {
                              await ref.notifier(autoPhotoSyncProvider).unbindAllPhones();
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 13),
              _InsetGroup(
                title: 'DEVICE & NETWORK',
                rows: [
                  _SettingRow(
                    label: 'Device name',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 190),
                          child: Text(
                            vm.settings.alias,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.textSecondary),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 10),
                        LanDropTintedPill(
                          label: 'Edit',
                          height: 29,
                          onPressed: () async {
                            await _showAliasDialog(context, vm.aliasController, (newAlias) async {
                              await ref.notifier(settingsProvider).setAlias(newAlias);
                            });
                          },
                        ),
                      ],
                    ),
                  ),
                  _SettingRow(
                    label: 'Local server',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: vm.serverState != null ? c.green : c.dangerText,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          serverAddress,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: c.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 10),
                        LanDropTintedPill(
                          label: vm.serverState == null ? 'Start' : 'Restart',
                          icon: vm.serverState == null ? Icons.play_arrow_rounded : Icons.sync_rounded,
                          height: 29,
                          onPressed: () => vm.serverState == null ? vm.onTapStartServer(context) : vm.onTapRestartServer(context),
                        ),
                      ],
                    ),
                  ),
                  _SettingRow(
                    label: 'Software update',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          versionLabel,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: c.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 10),
                        LanDropTintedPill(
                          label: 'Check',
                          icon: Icons.system_update_alt_rounded,
                          height: 29,
                          onPressed: () => showLanDropUpdateDialog(context),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ] else ...[
              _InsetGroup(
                title: 'AUTO SYNC & KEEP-ALIVE',
                rows: [
                  if (checkPlatform([TargetPlatform.android])) ...[
                    _SettingRow(
                      label: 'Battery optimization',
                      trailing: autoSync.batteryOptimizationIgnored
                          ? Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: c.greenSoft,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Allowed',
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.greenText),
                              ),
                            )
                          : LanDropTintedPill(
                              label: 'Allow',
                              height: 29,
                              onPressed: () async {
                                await ref.notifier(autoPhotoSyncProvider).requestAndroidBatteryExemption();
                              },
                            ),
                    ),
                    _SettingRow(
                      label: 'Background settings',
                      trailing: LanDropTintedPill(
                        label: 'Open',
                        height: 29,
                        onPressed: () async {
                          await ref.notifier(autoPhotoSyncProvider).openOemBackgroundSettings();
                        },
                      ),
                    ),
                  ],
                  if (checkPlatformWithGallery())
                    _SettingRow(
                      label: 'Save to gallery',
                      trailing: LanDropSwitch(
                        value: vm.settings.saveToGallery,
                        onChanged: (b) async {
                          await ref.notifier(settingsProvider).setSaveToGallery(b);
                        },
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              _InsetGroup(
                title: 'APPEARANCE & DEVICE',
                rows: [
                  _SettingRow(
                    label: 'Dark Mode',
                    trailing: LanDropSwitch(
                      value: isDark,
                      onChanged: (dark) async {
                        await ref.notifier(settingsProvider).setTheme(dark ? ThemeMode.dark : ThemeMode.light);
                      },
                    ),
                  ),
                  _SettingRow(
                    label: 'Device name',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 145),
                          child: Text(
                            vm.settings.alias,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.textSecondary),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        LanDropTintedPill(
                          label: 'Edit',
                          height: 28,
                          onPressed: () async {
                            await _showAliasDialog(context, vm.aliasController, (newAlias) async {
                              await ref.notifier(settingsProvider).setAlias(newAlias);
                            });
                          },
                        ),
                      ],
                    ),
                  ),
                  _SettingRow(
                    label: 'Transfer history',
                    trailing: LanDropTintedPill(
                      label: 'View',
                      height: 28,
                      onPressed: () async {
                        await context.push(() => const ReceiveHistoryPage());
                      },
                    ),
                  ),
                  _SettingRow(
                    label: 'Software update',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          versionLabel,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: c.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 8),
                        LanDropTintedPill(
                          label: 'Check',
                          height: 28,
                          onPressed: () => showLanDropUpdateDialog(context),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
            const Spacer(),
            Center(
              child: TextButton(
                onPressed: () => showLanDropAboutDialog(context, versionLabel: versionLabel),
                style: TextButton.styleFrom(
                  foregroundColor: c.textTertiary,
                  minimumSize: Size.zero,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  'LanDrop $versionLabel · by Jeff',
                  style: TextStyle(fontSize: 11, color: c.textTertiary),
                ),
              ),
            ),
          ],
        );

        return LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(isCompact ? 16 : 28, isCompact ? 14 : 20, isCompact ? 16 : 28, 14),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (constraints.maxHeight - (isCompact ? 28 : 34)).clamp(0, double.infinity),
                ),
                child: IntrinsicHeight(child: content),
              ),
            );
          },
        );
      },
    );
  }
}

class _InsetGroup extends StatelessWidget {
  final String title;
  final List<Widget> rows;

  const _InsetGroup({
    required this.title,
    required this.rows,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 14, bottom: 6),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.55,
              color: c.textTertiary,
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: c.cardBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.borderHairline),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (int i = 0; i < rows.length; i++) ...[
                if (i > 0) Divider(height: 1, thickness: 1, color: c.divider),
                rows[i],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _SettingRow extends StatelessWidget {
  final String label;
  final Widget trailing;

  const _SettingRow({
    required this.label,
    required this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 5),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: c.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            trailing,
          ],
        ),
      ),
    );
  }
}
