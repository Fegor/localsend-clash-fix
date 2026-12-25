import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/config/theme.dart';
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
import 'package:localsend_app/widget/responsive_list_view.dart';
import 'package:localsend_app/widget/tv_focus_ring.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:routerino/routerino.dart';

class SettingsTab extends StatelessWidget {
  const SettingsTab();

  String _formatFolderButtonLabel(String? destination) {
    if (destination == null || destination.isEmpty) {
      return checkPlatform([TargetPlatform.android]) ? 'Internal / Download' : 'Downloads (Default)';
    }
    if (destination.startsWith('content://')) {
      final decoded = Uri.decodeFull(destination);
      final idx = decoded.indexOf('/tree/');
      if (idx >= 0) {
        final tail = decoded.substring(idx + 6);
        final colonIdx = tail.indexOf(':');
        if (colonIdx >= 0) {
          final rel = tail.substring(colonIdx + 1);
          return rel.isEmpty ? 'Internal Storage' : rel;
        }
      }
    }
    return destination;
  }

  Future<void> _showAliasDialog(BuildContext context, TextEditingController controller, Future<void> Function(String) onConfirm) async {
    final originalText = controller.text;
    final confirmed = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Device Name'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.start,
                children: [
                  Tooltip(
                    message: 'Random name',
                    child: IconButton(
                      onPressed: () {
                        controller.text = generateRandomAlias();
                      },
                      icon: const Icon(Icons.casino),
                    ),
                  ),
                  Tooltip(
                    message: 'Use computer / device hostname',
                    child: IconButton(
                      onPressed: () async {
                        final systemName = await getDeviceName();
                        if (systemName == null || !dialogContext.mounted) {
                          return;
                        }
                        if (ModalRoute.of(dialogContext)?.isCurrent ?? false) {
                          controller.text = systemName;
                        }
                      },
                      icon: const Icon(Icons.desktop_windows_rounded),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: controller,
                textAlign: TextAlign.center,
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
              builder: (context, value, _) => FilledButton(
                onPressed: value.text.trim().isNotEmpty ? () => dialogContext.pop(controller.text) : null,
                child: const Text('Save'),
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
        final autoSync = context.watch(autoPhotoSyncProvider);
        final colors = Theme.of(context).colorScheme;
        final boundLabel = autoSync.boundPhoneAliases.isNotEmpty
            ? 'Bound to ${autoSync.boundPhoneAliases.join(', ')} (ignores other phones on Wi-Fi)'
            : 'Automatically binds 1-to-1 on first phone approval';

        return ResponsiveListView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          children: [
            if (checkPlatformIsDesktop())
              _SettingsSection(
                title: 'General',
                children: [
                  if (checkPlatformHasTray())
                    _BooleanEntry(
                      label: 'Minimize to tray on close',
                      description: 'Keep auto-sync running in the background when closed',
                      value: vm.settings.minimizeToTray,
                      onChanged: (b) async {
                        await ref.notifier(settingsProvider).setMinimizeToTray(b);
                      },
                    ),
                  _BooleanEntry(
                    label: 'Launch at startup',
                    description: 'Start LocalSend automatically when signing in',
                    value: vm.autoStart,
                    onChanged: (_) => vm.onToggleAutoStart(context),
                  ),
                  if (vm.autoStart)
                    _BooleanEntry(
                      label: 'Start minimized to tray',
                      value: vm.autoStartLaunchHidden,
                      onChanged: (_) => vm.onToggleAutoStartLaunchHidden(context),
                    ),
                ],
              ),
            _SettingsSection(
              title: 'Auto Photo & Video Sync',
              children: [
                if (checkPlatformWithFileSystem())
                  _ButtonEntry(
                    label: 'Save folder',
                    description: 'Also configurable directly on the Receive screen',
                    buttonLabel: _formatFolderButtonLabel(vm.settings.destination),
                    onTap: () async {
                      final directory = await pickDirectoryPath();
                      if (directory != null) {
                        if (defaultTargetPlatform == TargetPlatform.macOS) {
                          await persistDestinationFolderAccess(directory);
                        }
                        await ref.notifier(settingsProvider).setDestination(directory);
                      }
                    },
                  ),
                if (checkPlatformIsDesktop()) ...[
                  _BooleanEntry(
                    label: 'Organize by date (YYYY-MM-DD)',
                    description: 'Sort synced photos & videos into daily subfolders',
                    value: autoSync.organizeByDate,
                    onChanged: (b) async {
                      await ref.notifier(autoPhotoSyncProvider).setOrganizeByDate(b);
                    },
                  ),
                  _BooleanEntry(
                    label: 'Sync videos',
                    description: 'Include videos from Camera, WeChat & Screenshots',
                    value: autoSync.syncVideos,
                    onChanged: (b) async {
                      await ref.notifier(autoPhotoSyncProvider).setSyncVideos(b);
                    },
                  ),
                  _ButtonEntry(
                    label: 'Paired phone',
                    description: boundLabel,
                    buttonLabel: autoSync.boundPhoneAliases.isNotEmpty ? 'Unpair' : 'Not paired',
                    onTap: autoSync.boundPhoneAliases.isNotEmpty
                        ? () async {
                            await ref.notifier(autoPhotoSyncProvider).unbindAllPhones();
                          }
                        : null,
                  ),
                ],
                if (checkPlatform([TargetPlatform.android])) ...[
                  _ButtonEntry(
                    label: 'Battery optimization',
                    description: autoSync.batteryOptimizationIgnored
                        ? 'Unrestricted: background network allowed while locked'
                        : 'Allow unrestricted battery to prevent lock-screen drops',
                    buttonLabel: autoSync.batteryOptimizationIgnored ? 'Allowed' : 'Allow',
                    onTap: () async {
                      await ref.notifier(autoPhotoSyncProvider).requestAndroidBatteryExemption();
                    },
                  ),
                  _ButtonEntry(
                    label: 'System background keep-alive',
                    description: 'Enable background activity & auto-launch in App Info',
                    buttonLabel: 'Open Settings',
                    onTap: () async {
                      await ref.notifier(autoPhotoSyncProvider).openOemBackgroundSettings();
                    },
                  ),
                ],
                if (checkPlatformWithGallery())
                  _BooleanEntry(
                    label: 'Save media to gallery',
                    value: vm.settings.saveToGallery,
                    onChanged: (b) async {
                      await ref.notifier(settingsProvider).setSaveToGallery(b);
                    },
                  ),
              ],
            ),
            _SettingsSection(
              title: 'Device & Network',
              children: [
                if (vm.serverState != null && vm.serverState!.alias != vm.settings.alias)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      'Restart the local server to apply the new device name.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.warning, fontSize: 11.5),
                    ),
                  ),
                _ButtonEntry(
                  label: 'Device name',
                  description: 'Defaults to this device hostname; click to rename',
                  buttonLabel: vm.settings.alias,
                  onTap: () async {
                    await _showAliasDialog(context, vm.aliasController, (newAlias) async {
                      await ref.notifier(settingsProvider).setAlias(newAlias);
                    });
                  },
                ),
                _SettingsEntry(
                  label: vm.serverState == null ? 'Local server (Offline)' : 'Local server (Online)',
                  description: 'Restart or stop the LAN discovery & receive service',
                  child: SizedBox(
                    height: 32,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Theme.of(context).inputDecorationTheme.fillColor,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          if (vm.serverState == null)
                            Tooltip(
                              message: 'Start server',
                              child: IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 36, minHeight: 32),
                                iconSize: 18,
                                onPressed: () => vm.onTapStartServer(context),
                                icon: const Icon(Icons.play_arrow_rounded),
                              ),
                            )
                          else
                            Tooltip(
                              message: 'Restart server',
                              child: IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 36, minHeight: 32),
                                iconSize: 18,
                                onPressed: () => vm.onTapRestartServer(context),
                                icon: const Icon(Icons.refresh_rounded),
                              ),
                            ),
                          Tooltip(
                            message: 'Stop server',
                            child: IconButton(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 36, minHeight: 32),
                              iconSize: 18,
                              onPressed: vm.serverState == null ? null : vm.onTapStopServer,
                              icon: const Icon(Icons.stop_rounded),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            ref
                .watch(versionProvider)
                .maybeWhen(
                  data: (version) => Text(
                    'LocalSend v${version.version} · Jeff Modified',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                    textAlign: TextAlign.center,
                  ),
                  orElse: () => Text(
                    'LocalSend v1.19.9 · Jeff Modified',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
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
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: textTheme.bodyMedium?.copyWith(fontSize: 13.5, fontWeight: FontWeight.w500),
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
            width: 152,
            child: child,
          ),
        ],
      ),
    );
  }
}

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
    final borderRadius = BorderRadius.circular(8);
    final toggle = Transform.scale(
      scale: 0.78,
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
          height: 32,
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
            height: 32,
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
        height: 32,
        child: TextButton(
          style: TextButton.styleFrom(
            backgroundColor: Theme.of(context).inputDecorationTheme.fillColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            foregroundColor: Theme.of(context).colorScheme.onSurface,
            padding: const EdgeInsets.symmetric(horizontal: 10),
          ),
          onPressed: onTap,
          child: Text(
            buttonLabel,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 12.5, fontWeight: FontWeight.w500),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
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
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        margin: EdgeInsets.zero,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.4)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 9, 14, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}
