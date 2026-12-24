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
import 'package:localsend_app/widget/local_send_logo.dart';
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

        return ResponsiveListView(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 40),
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(t.settingsTab.title, style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
            ),
            const SizedBox(height: 24),
            if (checkPlatformIsDesktop())
              _SettingsSection(
                title: '常规与后台',
                children: [
                  if (checkPlatformHasTray())
                    _BooleanEntry(
                      label: '关闭窗口时最小化到托盘',
                      description: '点击右上角关闭按钮后在后台持续同步，右下角托盘可随时打开',
                      value: vm.settings.minimizeToTray,
                      onChanged: (b) async {
                        await ref.notifier(settingsProvider).setMinimizeToTray(b);
                      },
                    ),
                  _BooleanEntry(
                    label: '开机自动启动',
                    description: '登录 Windows 后自动运行，回到办公室即可无感同步',
                    value: vm.autoStart,
                    onChanged: (_) => vm.onToggleAutoStart(context),
                  ),
                  Visibility(
                    visible: vm.autoStart,
                    maintainAnimation: true,
                    maintainState: true,
                    child: AnimatedOpacity(
                      opacity: vm.autoStart ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 300),
                      child: _BooleanEntry(
                        label: '开机启动时最小化到托盘',
                        value: vm.autoStartLaunchHidden,
                        onChanged: (_) => vm.onToggleAutoStartLaunchHidden(context),
                      ),
                    ),
                  ),
                ],
              ),
            _SettingsSection(
              title: '自动照片与视频同步',
              children: [
                if (checkPlatformWithFileSystem())
                  _SettingsEntry(
                    label: '保存到文件夹',
                    description: '也可直接在首页「接收」界面随时修改或打开',
                    child: TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: Theme.of(context).inputDecorationTheme.fillColor,
                        shape: RoundedRectangleBorder(borderRadius: Theme.of(context).inputDecorationTheme.borderRadius),
                        foregroundColor: Theme.of(context).colorScheme.onSurface,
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
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Text(
                          vm.settings.destination ?? t.settingsTab.receive.downloads,
                          style: Theme.of(context).textTheme.bodyMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                if (checkPlatformIsDesktop()) ...[
                  _BooleanEntry(
                    label: '按日期自动建子文件夹',
                    description: '自动按拍摄日期归档到 YYYY-MM-DD 子目录（例如 2026-12-24）',
                    value: autoSync.organizeByDate,
                    onChanged: (b) async {
                      await ref.notifier(autoPhotoSyncProvider).setOrganizeByDate(b);
                    },
                  ),
                  _BooleanEntry(
                    label: '同时同步相机视频',
                    description: '自动同步手机 DCIM 相册中的新视频（MP4 / MOV 等）',
                    value: autoSync.syncVideos,
                    onChanged: (b) async {
                      await ref.notifier(autoPhotoSyncProvider).setSyncVideos(b);
                    },
                  ),
                ],
                if (checkPlatform([TargetPlatform.android])) ...[
                  _ButtonEntry(
                    label: '后台保活（忽略电池优化）',
                    description: autoSync.batteryOptimizationIgnored ? '已开启：锁屏后仍可稳定响应电脑自动同步' : '建议开启：防止息屏后系统暂停后台同步服务',
                    buttonLabel: autoSync.batteryOptimizationIgnored ? '已允许' : '去设置',
                    onTap: () async {
                      await ref.notifier(autoPhotoSyncProvider).requestAndroidBatteryExemption();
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
                AnimatedCrossFade(
                  crossFadeState: vm.serverState != null && vm.serverState!.alias != vm.settings.alias
                      ? CrossFadeState.showSecond
                      : CrossFadeState.showFirst,
                  duration: const Duration(milliseconds: 200),
                  alignment: Alignment.topLeft,
                  firstChild: Container(),
                  secondChild: Padding(
                    padding: const EdgeInsets.only(bottom: 15),
                    child: Text(t.settingsTab.network.needRestart, style: TextStyle(color: Theme.of(context).colorScheme.warning)),
                  ),
                ),
                _SettingsEntry(
                  label: t.settingsTab.network.alias,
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
                            child: TextButton(
                              style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.onSurface, iconSize: 24),
                              onPressed: () => vm.onTapStartServer(context),
                              child: const Icon(Icons.play_arrow),
                            ),
                          )
                        else
                          Tooltip(
                            message: t.general.restart,
                            child: TextButton(
                              style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.onSurface, iconSize: 24),
                              onPressed: () => vm.onTapRestartServer(context),
                              child: const Icon(Icons.refresh),
                            ),
                          ),
                        Tooltip(
                          message: t.general.stop,
                          child: TextButton(
                            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.onSurface, iconSize: 24),
                            onPressed: vm.serverState == null ? null : vm.onTapStopServer,
                            child: const Icon(Icons.stop),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            const LocalSendLogo(withText: true),
            const SizedBox(height: 6),
            ref
                .watch(versionProvider)
                .maybeWhen(
                  data: (version) => Text(
                    'v${version.version} · Jeff Modified',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    textAlign: TextAlign.center,
                  ),
                  orElse: () => Text(
                    'v1.19.3 · Jeff Modified',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    textAlign: TextAlign.center,
                  ),
                ),
            const SizedBox(height: 4),
            Text(
              '基于 LocalSend 定制 · 局域网免防火墙全自动照片/视频同步',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 60),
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
    return Padding(
      padding: const EdgeInsets.only(bottom: 15),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label),
                if (description != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      description!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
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
    final toggle = Switch(
      value: value,
      onChanged: onChanged,
      activeTrackColor: theme.colorScheme.primary,
      activeThumbColor: theme.colorScheme.onPrimary,
      inactiveThumbColor: theme.colorScheme.outline,
      inactiveTrackColor: theme.colorScheme.surface,
    );

    if (!context.watch(tvProvider)) {
      return _SettingsEntry(
        label: label,
        description: description,
        child: Stack(
          children: [
            Container(
              width: double.infinity,
              height: 50,
              decoration: BoxDecoration(
                color: theme.inputDecorationTheme.fillColor,
                borderRadius: borderRadius,
              ),
            ),
            Positioned.fill(
              child: Center(child: toggle),
            ),
          ],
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
            height: 50,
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
  final void Function() onTap;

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
      child: TextButton(
        style: TextButton.styleFrom(
          backgroundColor: Theme.of(context).inputDecorationTheme.fillColor,
          shape: RoundedRectangleBorder(borderRadius: Theme.of(context).inputDecorationTheme.borderRadius),
          foregroundColor: Theme.of(context).colorScheme.onSurface,
        ),
        onPressed: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Text(
            buttonLabel,
            style: Theme.of(context).textTheme.titleMedium,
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
      padding: const EdgeInsets.only(bottom: 15),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.only(left: 15, right: 15, top: 15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 10),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}
