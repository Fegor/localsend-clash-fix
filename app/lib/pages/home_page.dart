import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/config/init.dart';
import 'package:localsend_app/config/landrop_design.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/pages/home_page_controller.dart';
import 'package:localsend_app/pages/tabs/receive_tab.dart';
import 'package:localsend_app/pages/tabs/send_tab.dart';
import 'package:localsend_app/pages/tabs/settings_tab.dart';
import 'package:localsend_app/provider/auto_photo_sync_provider.dart';
import 'package:localsend_app/provider/selection/selected_sending_files_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/provider/version_provider.dart';
import 'package:localsend_app/util/native/cross_file_converters.dart';
import 'package:localsend_app/widget/responsive_builder.dart';
import 'package:localsend_app/widget/tv_side_menu_focus.dart';
import 'package:refena_flutter/refena_flutter.dart';

enum HomeTab {
  receive(Icons.wifi_rounded),
  send(Icons.send_rounded),
  settings(Icons.settings_rounded)
  ;

  const HomeTab(this.icon);

  final IconData icon;

  String get label {
    switch (this) {
      case HomeTab.receive:
        return 'Receive';
      case HomeTab.send:
        return 'Send';
      case HomeTab.settings:
        return 'Settings';
    }
  }
}

class HomePage extends StatefulWidget {
  final HomeTab initialTab;

  /// It is important for the initializing step
  /// because the first init clears the cache
  final bool appStart;

  const HomePage({
    required this.initialTab,
    required this.appStart,
    super.key,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with Refena {
  bool _dragAndDropIndicator = false;

  @override
  void initState() {
    super.initState();

    ensureRef((ref) async {
      ref.redux(homePageControllerProvider).dispatch(ChangeTabAction(widget.initialTab));
      await postInit(context, ref, widget.appStart);
    });
  }

  @override
  Widget build(BuildContext context) {
    Translations.of(context);
    final vm = context.watch(homePageControllerProvider);
    final c = LanDropColors.of(context);

    return DropTarget(
      onDragEntered: (_) {
        setState(() {
          _dragAndDropIndicator = true;
        });
      },
      onDragExited: (_) {
        setState(() {
          _dragAndDropIndicator = false;
        });
      },
      onDragDone: (event) async {
        final droppedDirectories = event.files.where((file) => Directory(file.path).existsSync()).toList();
        final droppedFiles = event.files.where((file) => !Directory(file.path).existsSync()).toList();

        for (final directory in droppedDirectories) {
          await ref.redux(selectedSendingFilesProvider).dispatchAsync(AddDirectoryAction(directory.path));
        }

        if (droppedFiles.isNotEmpty) {
          await ref
              .redux(selectedSendingFilesProvider)
              .dispatchAsync(
                AddFilesAction(
                  files: droppedFiles,
                  converter: CrossFileConverters.convertXFile,
                ),
              );
        }
        vm.changeTab(HomeTab.send);
      },
      child: ResponsiveBuilder(
        builder: (sizingInformation) {
          final isDesktop = !sizingInformation.isMobile;
          return Scaffold(
            backgroundColor: c.appBg,
            body: TvSideMenuFocus(
              selectedIndex: vm.currentTab.index,
              menu: isDesktop
                  ? _LanDropDesktopSidebar(
                      currentTab: vm.currentTab,
                      onSelectTab: vm.changeTab,
                      compact: !sizingInformation.isDesktop,
                    )
                  : null,
              page: SafeArea(
                left: sizingInformation.isMobile,
                child: Stack(
                  children: [
                    PageView(
                      controller: vm.controller,
                      physics: const NeverScrollableScrollPhysics(),
                      children: const [
                        ReceiveTab(),
                        SendTab(),
                        SettingsTab(),
                      ],
                    ),
                    if (_dragAndDropIndicator)
                      Container(
                        width: double.infinity,
                        color: c.appBg.withValues(alpha: 0.94),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 84,
                              height: 84,
                              decoration: BoxDecoration(
                                color: c.accentSoft,
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(color: c.accentBorder),
                              ),
                              child: Icon(Icons.file_download_rounded, size: 42, color: c.accent),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              'Drop files to send',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                color: c.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            bottomNavigationBar: sizingInformation.isMobile
                ? _LanDropMobileTabBar(
                    currentTab: vm.currentTab,
                    onSelectTab: vm.changeTab,
                  )
                : null,
          );
        },
      ),
    );
  }
}

class _LanDropDesktopSidebar extends StatelessWidget {
  final HomeTab currentTab;
  final void Function(HomeTab tab) onSelectTab;
  final bool compact;

  const _LanDropDesktopSidebar({
    required this.currentTab,
    required this.onSelectTab,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    final ref = context.ref;
    final autoSync = context.watch(autoPhotoSyncProvider);
    final isConnected = autoSync.isAndroidServer ? autoSync.pcConnected : (autoSync.onlinePhoneAliases.isNotEmpty || autoSync.isSyncing);
    final versionText = context
        .watch(versionProvider)
        .maybeWhen(
          data: (v) => 'v${v.version}',
          orElse: () => 'v2.0.0',
        );
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      width: compact ? 74 : 196,
      decoration: BoxDecoration(
        color: c.sidebarBg,
        border: Border(right: BorderSide(color: c.borderSubtle)),
      ),
      padding: EdgeInsets.fromLTRB(compact ? 10 : 12, 20, compact ? 10 : 12, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (compact)
            Center(
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: c.accent,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [
                    BoxShadow(
                      color: c.accent.withValues(alpha: 0.28),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: const Center(child: LanDropGlyph(size: 21, color: Colors.white)),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: c.accent,
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: [
                        BoxShadow(
                          color: c.accent.withValues(alpha: 0.28),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: const Center(child: LanDropGlyph(size: 21, color: Colors.white)),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'LanDrop',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                            color: c.textPrimary,
                            height: 1.15,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          '$versionText · by Jeff',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: c.textTertiary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 24),
          for (final tab in HomeTab.values) ...[
            _SidebarNavItem(
              tab: tab,
              active: currentTab == tab,
              compact: compact,
              showLiveDot: tab == HomeTab.receive,
              connected: isConnected,
              onTap: () => onSelectTab(tab),
            ),
            const SizedBox(height: 4),
          ],
          const Spacer(),
          if (compact)
            Center(
              child: LanDropTintedIconButton(
                icon: isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                tooltip: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
                onPressed: () async {
                  await ref.notifier(settingsProvider).setTheme(isDark ? ThemeMode.light : ThemeMode.dark);
                },
              ),
            )
          else
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: c.controlBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _ThemeSegBtn(
                      icon: Icons.light_mode_rounded,
                      label: 'Light',
                      active: !isDark,
                      onTap: () async {
                        if (isDark) {
                          await ref.notifier(settingsProvider).setTheme(ThemeMode.light);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 2),
                  Expanded(
                    child: _ThemeSegBtn(
                      icon: Icons.dark_mode_rounded,
                      label: 'Dark',
                      active: isDark,
                      onTap: () async {
                        if (!isDark) {
                          await ref.notifier(settingsProvider).setTheme(ThemeMode.dark);
                        }
                      },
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

class _SidebarNavItem extends StatelessWidget {
  final HomeTab tab;
  final bool active;
  final bool compact;
  final bool showLiveDot;
  final bool connected;
  final VoidCallback onTap;

  const _SidebarNavItem({
    required this.tab,
    required this.active,
    required this.compact,
    required this.showLiveDot,
    required this.connected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    final fg = active ? c.accent : c.textSecondary;
    final Widget iconWidget = tab == HomeTab.receive ? LanDropGlyph(size: 18, color: fg) : Icon(tab.icon, size: 18, color: fg);

    return Material(
      color: active ? c.accentSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        hoverColor: active ? c.accentSoft : c.controlBg,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 12, vertical: 9.5),
          child: compact
              ? Center(child: iconWidget)
              : Row(
                  children: [
                    iconWidget,
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        tab.label,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                          color: fg,
                        ),
                      ),
                    ),
                    if (showLiveDot)
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: connected ? c.green : c.orange,
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _ThemeSegBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _ThemeSegBtn({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    return Material(
      color: active ? c.cardElevated : Colors.transparent,
      borderRadius: BorderRadius.circular(7.5),
      elevation: active && !c.isDark ? 0.8 : 0,
      shadowColor: Colors.black.withValues(alpha: 0.14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: active ? c.textPrimary : c.textSecondary),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: active ? c.textPrimary : c.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LanDropMobileTabBar extends StatelessWidget {
  final HomeTab currentTab;
  final void Function(HomeTab tab) onSelectTab;

  const _LanDropMobileTabBar({
    required this.currentTab,
    required this.onSelectTab,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Container(
      decoration: BoxDecoration(
        color: c.sidebarBg,
        border: Border(top: BorderSide(color: c.borderSubtle)),
      ),
      padding: EdgeInsets.fromLTRB(12, 6, 12, bottomInset > 0 ? bottomInset + 4 : 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          for (final tab in HomeTab.values)
            _MobileTabItem(
              tab: tab,
              active: currentTab == tab,
              onTap: () => onSelectTab(tab),
            ),
        ],
      ),
    );
  }
}

class _MobileTabItem extends StatelessWidget {
  final HomeTab tab;
  final bool active;
  final VoidCallback onTap;

  const _MobileTabItem({
    required this.tab,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    final fg = active ? c.accent : c.textTertiary;
    final Widget iconWidget = tab == HomeTab.receive ? LanDropGlyph(size: 21, color: fg) : Icon(tab.icon, size: 20, color: fg);

    return Material(
      color: active ? c.accentSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              iconWidget,
              const SizedBox(height: 3),
              Text(
                tab.label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
