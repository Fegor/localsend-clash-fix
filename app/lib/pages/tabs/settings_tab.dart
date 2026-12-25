import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/pages/tabs/settings_tab_controller.dart';
import 'package:localsend_app/provider/auto_photo_sync_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/provider/tv_provider.dart';
import 'package:localsend_app/provider/version_provider.dart';
import 'package:localsend_app/util/alias_generator.dart';
import 'package:localsend_app/util/native/device_info_helper.dart';
import 'package:localsend_app/util/native/macos_channel.dart';
import 'package:localsend_app/util/native/pick_directory_path.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/widget/dialogs/text_field_with_actions.dart';
import 'package:localsend_app/widget/responsive_list_view.dart';
import 'package:localsend_app/widget/tv_focus_ring.dart';
import 'package:refena_flutter/refena_flutter.dart';

class SettingsTab extends StatelessWidget {
  const SettingsTab();

  @override
  Widget build(BuildContext context) {
    return ViewModelBuilder(
      provider: (ref) => settingsTabControllerProvider,
      builder: (context, vm) {
        final ref = context.ref;
        final autoSync = context.watch(autoPhotoSyncProvider);
        final colors = Theme.of(context).colorScheme;
        final boundLabel = autoSync.boundPhoneAliases.isNotEmpty
            ? '仅同步：${autoSync.boundPhoneAliases.join('、')}（不会误连局域网其他手机）'
            : '首次连接手机并授权后将自动 1 对 1 绑定';

        return ResponsiveListView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          children: [
            if (checkPlatformIsDesktop())
              _SettingsSection(
                title: '常规与后台',
                children: [
                  if (checkPlatformHasTray())
                    _BooleanEntry(
                      label: '关闭窗口时最小化到托盘',
                      description: '关闭后在后台持续同步，右下角托盘可随时打开',
                      value: vm.settings.minimizeToTray,
                      onChanged: (b) async {
                        await ref.notifier(settingsProvider).setMinimizeToTray(b);
                      },
                    ),
                  _BooleanEntry(
                    label: '开机自动启动',
                    description: '登录 Windows 后自动运行，回到办公室无感同步',
                    value: vm.autoStart,
                    onChanged: (_) => vm.onToggleAutoStart(context),
                  ),
                  if (vm.autoStart)
                    _BooleanEntry(
                      label: '开机启动时最小化到托盘',
                      value: vm.autoStartLaunchHidden,
                      onChanged: (_) => vm.onToggleAutoStartLaunchHidden(context),
                    ),
                ],
              ),
            _SettingsSection(
              title: '自动照片与视频同步',
              children: [
                if (checkPlatformWithFileSystem())
                  _SettingsEntry(
                    label: '保存到文件夹',
                    description: '也可在首页直接修改或打开',
                    child: SizedBox(
                      height: 36,
                      child: TextButton(
                        style: TextButton.styleFrom(
                          backgroundColor: Theme.of(context).inputDecorationTheme.fillColor,
                          shape: RoundedRectangleBorder(borderRadius: Theme.of(context).inputDecorationTheme.borderRadius),
                          foregroundColor: colors.onSurface,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: () async {
                          final directory = await pickDirectoryPath();
                          if (directory != null) {
                            if (defaultTargetPlatform == TargetPlatform.macOS) {
                              await persistDestinationFolderAccess(directory);
                            }
                            await ref.notifier(settingsProvider).setDestination(directory);
                          }
                        },
                        child: Text(
                          vm.settings.destination ?? t.settingsTab.receive.downloads,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w500),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                if (checkPlatformIsDesktop()) ...[
                  _BooleanEntry(
                    label: '按日期自动建子文件夹',
                    description: '自动归档到 YYYY-MM-DD 子目录（例如 2026-12-25）',
                    value: autoSync.organizeByDate,
                    onChanged: (b) async {
                      await ref.notifier(autoPhotoSyncProvider).setOrganizeByDate(b);
                    },
                  ),
                  _BooleanEntry(
                    label: '同时同步相机视频',
                    description: '同步手机 DCIM 相册中的新视频（MP4 / MOV 等）',
                    value: autoSync.syncVideos,
                    onChanged: (b) async {
                      await ref.notifier(autoPhotoSyncProvider).setSyncVideos(b);
                    },
                  ),
                  _ButtonEntry(
                    label: '已绑定手机',
                    description: boundLabel,
                    buttonLabel: autoSync.boundPhoneAliases.isNotEmpty ? '解绑重配' : '未绑定',
                    onTap: autoSync.boundPhoneAliases.isNotEmpty
                        ? () async {
                            await ref.notifier(autoPhotoSyncProvider).unbindAllPhones();
                          }
                        : null,
                  ),
                ],
                if (checkPlatform([TargetPlatform.android])) ...[
                  _ButtonEntry(
                    label: '忽略电池优化',
                    description: autoSync.batteryOptimizationIgnored ? '已允许：不限制基础电池优化' : '建议允许：避免锁屏后系统休眠网络',
                    buttonLabel: autoSync.batteryOptimizationIgnored ? '已允许' : '去设置',
                    onTap: () async {
                      await ref.notifier(autoPhotoSyncProvider).requestAndroidBatteryExemption();
                    },
                  ),
                  _ButtonEntry(
                    label: '系统后台保活设置（防锁屏断开）',
                    description: 'OPPO / ColorOS 请开启「允许完全后台行为」与「允许自启动」',
                    buttonLabel: '打开设置',
                    onTap: () async {
                      await ref.notifier(autoPhotoSyncProvider).openOemBackgroundSettings();
                    },
                  ),
                ],
                if (checkPlatformWithGallery())
                  _BooleanEntry(
                    label: t.settingsTab.receive.saveToGallery,
                    value: vm.settings.saveToGallery,
                    onChanged: (b) async {
                      await ref.notifier(settingsProvider).setSaveToGallery(b);
                    },
                  ),
              ],
            ),
            _SettingsSection(
              title: '设备与局域网服务',
              children: [
                if (vm.serverState != null && vm.serverState!.alias != vm.settings.alias)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      t.settingsTab.network.needRestart,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.warning),
                    ),
                  ),
                _SettingsEntry(
                  label: t.settingsTab.network.alias,
                  description: '默认获取本机设备名称，支持修改并持久化保存',
                  child: TextFieldWithActions(
                    name: t.settingsTab.network.alias,
                    controller: vm.aliasController,
                    allowEmpty: false,
                    onSubmitted: (confirmedAlias) async {
                      final alias = confirmedAlias.trim();
                      vm.aliasController.text = alias;
                      await ref.notifier(settingsProvider).setAlias(alias);
                    },
                    actions: [
                      Tooltip(
                        message: t.settingsTab.network.generateRandomAlias,
                        child: IconButton(
                          onPressed: () {
                            final randomAlias = generateRandomAlias();
                            vm.aliasController.text = randomAlias;
                          },
                          icon: const Icon(Icons.casino),
                        ),
                      ),
                      Builder(
                        builder: (dialogContext) => Tooltip(
                          message: t.settingsTab.network.useSystemName,
                          child: IconButton(
                            onPressed: () async {
                              final systemName = await getDeviceName();
                              if (systemName == null || !dialogContext.mounted) {
                                return;
                              }

                              final isDialogOpen = ModalRoute.of(dialogContext)?.isCurrent ?? false;
                              if (!isDialogOpen) {
                                return;
                              }

                              vm.aliasController.text = systemName;
                            },
                            icon: const Icon(Icons.desktop_windows_rounded),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                _SettingsEntry(
                  label: '${t.settingsTab.network.server}${vm.serverState == null ? ' (${t.general.offline})' : ''}',
                  child: SizedBox(
                    height: 36,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Theme.of(context).inputDecorationTheme.fillColor,
                        borderRadius: Theme.of(context).inputDecorationTheme.borderRadius,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          if (vm.serverState == null)
                            Tooltip(
                              message: t.general.start,
                              child: IconButton(
                                visualDensity: VisualDensity.compact,
                                iconSize: 20,
                                onPressed: () => vm.onTapStartServer(context),
                                icon: const Icon(Icons.play_arrow),
                              ),
                            )
                          else
                            Tooltip(
                              message: t.general.restart,
                              child: IconButton(
                                visualDensity: VisualDensity.compact,
                                iconSize: 20,
                                onPressed: () => vm.onTapRestartServer(context),
                                icon: const Icon(Icons.refresh),
                              ),
                            ),
                          Tooltip(
                            message: t.general.stop,
                            child: IconButton(
                              visualDensity: VisualDensity.compact,
                              iconSize: 20,
                              onPressed: vm.serverState == null ? null : vm.onTapStopServer,
                              icon: const Icon(Icons.stop),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ref
                .watch(versionProvider)
                .maybeWhen(
                  data: (version) => Text(
                    'LocalSend v${version.version} · Jeff Modified · 局域网免防火墙全自动同步',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                    textAlign: TextAlign.center,
                  ),
                  orElse: () => Text(
                    'LocalSend v1.19.8 · Jeff Modified · 局域网免防火墙全自动同步',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                    textAlign: TextAlign.center,
                  ),
                ),
          ],
        );
      },
    );
  }
}

class _SettingsEntry extends StatelessWidget {
  final String label;
  final Widget child;
  final String? description;

  const _SettingsEntry({required this.label, required this.child, this.description});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                ),
                if (description != null)
                  Text(
                    description!,
                    style: textTheme.bodySmall?.copyWith(
                      fontSize: 11.5,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 150,
            child: child,
          ),
        ],
      ),
    );
  }
}

/// A specialized version of [_SettingsEntry].
class _BooleanEntry extends StatelessWidget {
  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? description;

  const _BooleanEntry({
    required this.label,
    required this.value,
    required this.onChanged,
    this.description,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final borderRadius = theme.inputDecorationTheme.borderRadius;
    final toggle = Transform.scale(
      scale: 0.85,
      child: Switch(
        value: value,
        onChanged: onChanged,
        activeTrackColor: theme.colorScheme.primary,
        activeThumbColor: theme.colorScheme.onPrimary,
        inactiveThumbColor: theme.colorScheme.outline,
        inactiveTrackColor: theme.colorScheme.surface,
      ),
    );

    if (!context.watch(tvProvider)) {
      return _SettingsEntry(
        label: label,
        description: description,
        child: Container(
          width: double.infinity,
          height: 36,
          decoration: BoxDecoration(
            color: theme.inputDecorationTheme.fillColor,
            borderRadius: borderRadius,
          ),
          child: Center(child: toggle),
        ),
      );
    }

    return _SettingsEntry(
      label: label,
      description: description,
      child: InkWell(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        borderRadius: borderRadius,
        child: TvFocusRing(
          shape: RoundedRectangleBorder(borderRadius: borderRadius),
          child: Ink(
            height: 36,
            decoration: BoxDecoration(
              color: theme.inputDecorationTheme.fillColor,
              borderRadius: borderRadius,
            ),
            child: Center(child: ExcludeFocus(child: toggle)),
          ),
        ),
      ),
    );
  }
}

/// A specialized version of [_SettingsEntry].
class _ButtonEntry extends StatelessWidget {
  final String label;
  final String buttonLabel;
  final String? description;
  final void Function()? onTap;

  const _ButtonEntry({
    required this.label,
    required this.buttonLabel,
    required this.onTap,
    this.description,
  });

  @override
  Widget build(BuildContext context) {
    return _SettingsEntry(
      label: label,
      description: description,
      child: SizedBox(
        height: 36,
        child: TextButton(
          style: TextButton.styleFrom(
            backgroundColor: Theme.of(context).inputDecorationTheme.fillColor,
            shape: RoundedRectangleBorder(borderRadius: Theme.of(context).inputDecorationTheme.borderRadius),
            foregroundColor: Theme.of(context).colorScheme.onSurface,
            padding: const EdgeInsets.symmetric(horizontal: 10),
          ),
          onPressed: onTap,
          child: Text(
            buttonLabel,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w500),
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _SettingsSection({
    required this.title,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}
