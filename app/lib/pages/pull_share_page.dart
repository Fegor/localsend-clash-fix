import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:localsend_app/model/cross_file.dart';
import 'package:localsend_app/provider/local_ip_provider.dart';
import 'package:localsend_app/provider/network/server/server_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/util/ui/snackbar.dart';
import 'package:localsend_app/widget/responsive_list_view.dart';
import 'package:localsend_isolates/isolate.dart';
import 'package:localsend_isolates/util/file_size_helper.dart';
import 'package:localsend_isolates/util/sleep.dart';
import 'package:logging/logging.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:routerino/routerino.dart';

final _logger = Logger('PullSharePage');

enum _PullShareState { initializing, ready, error, stopping }

/// Minimalist "Ready for receiver to pull" screen designed for environments
/// where the receiver's firewall blocks inbound connections (e.g. CrowdStrike).
///
/// Starts the download API in the device's normal protocol (HTTPS by default)
/// with auto-accept enabled and immediately re-announces `download: true` over
/// multicast so the receiver's Receive tab surfaces a one-click Receive card.
class PullSharePage extends StatefulWidget {
  final List<CrossFile> files;

  const PullSharePage({
    required this.files,
    super.key,
  });

  @override
  State<PullSharePage> createState() => _PullSharePageState();
}

class _PullSharePageState extends State<PullSharePage> with SingleTickerProviderStateMixin, Refena {
  _PullShareState _state = _PullShareState.initializing;
  String? _error;
  bool _showLinks = false;
  late final AnimationController _pulseController;

  int get _totalBytes => widget.files.fold<int>(0, (sum, f) => sum + f.size);

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    unawaited(_pulseController.repeat());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_startHosting());
    });
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _startHosting() async {
    final settings = ref.read(settingsProvider);
    setState(() {
      _state = _PullShareState.initializing;
      _error = null;
    });
    await sleepAsync(200);
    try {
      await ref
          .notifier(serverProvider)
          .restartServerWithWebDownload(
            alias: settings.alias,
            port: settings.port,
            https: settings.https,
            files: widget.files,
            pin: null,
            autoAcceptOverride: true,
          );
      // Re-announce so nearby receivers immediately see `download: true`.
      ref.redux(parentIsolateProvider).dispatch(IsolateDiscoveryRestartAction());
      if (mounted) {
        setState(() {
          _state = _PullShareState.ready;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _state = _PullShareState.error;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _closeAndRestore() async {
    if (_state == _PullShareState.initializing || _state == _PullShareState.stopping) {
      return;
    }
    setState(() {
      _state = _PullShareState.stopping;
    });
    await sleepAsync(150);
    try {
      await ref.notifier(serverProvider).restartServerFromSettings();
      ref.redux(parentIsolateProvider).dispatch(IsolateDiscoveryRestartAction());
    } catch (e) {
      _logger.warning('Failed to restore server after pull share', e);
    }
    if (mounted) {
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final serverState = context.watch(serverProvider);
    final webDownloadState = serverState?.webDownloadState;
    final localIps = context.watch(localIpProvider.select((s) => s.localIps));
    final sessions = webDownloadState?.sessions.values.toList() ?? const [];
    final hasConnectedPeer = sessions.isNotEmpty;
    final isSenderDesktop = !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    final peerLabel = isSenderDesktop ? '手机' : '电脑';
    final peerIcon = isSenderDesktop ? Icons.smartphone_rounded : Icons.computer_rounded;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop) {
          await _closeAndRestore();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('等待$peerLabel接收'),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => unawaited(_closeAndRestore()),
          ),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: ResponsiveListView.defaultMaxWidth),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
                child: Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(height: 28),
                            if (_state == _PullShareState.initializing || _state == _PullShareState.stopping) ...[
                              const SizedBox(
                                width: 56,
                                height: 56,
                                child: CircularProgressIndicator(strokeWidth: 3),
                              ),
                              const SizedBox(height: 24),
                              Text(
                                _state == _PullShareState.initializing ? '正在准备传输通道…' : '正在关闭…',
                                style: textTheme.titleMedium,
                              ),
                            ] else if (_state == _PullShareState.error) ...[
                              Container(
                                width: 72,
                                height: 72,
                                decoration: BoxDecoration(
                                  color: colors.errorContainer,
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(Icons.error_outline_rounded, size: 36, color: colors.onErrorContainer),
                              ),
                              const SizedBox(height: 20),
                              Text('启动失败', style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
                              const SizedBox(height: 8),
                              SelectableText(
                                _error ?? '未知错误',
                                textAlign: TextAlign.center,
                                style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                              ),
                              const SizedBox(height: 20),
                              FilledButton.tonalIcon(
                                onPressed: () => unawaited(_startHosting()),
                                icon: const Icon(Icons.refresh_rounded),
                                label: const Text('重试'),
                              ),
                            ] else ...[
                              _PulseBeacon(
                                controller: _pulseController,
                                active: hasConnectedPeer,
                                color: hasConnectedPeer ? Colors.green : colors.primary,
                                icon: hasConnectedPeer ? Icons.check_rounded : Icons.wifi_tethering_rounded,
                              ),
                              const SizedBox(height: 24),
                              Text(
                                hasConnectedPeer ? '$peerLabel已连接并开始接收' : '已准备就绪，等待$peerLabel接收',
                                style: textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '${widget.files.length} 个文件 · ${_totalBytes.asReadableFileSize}',
                                style: textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
                              ),
                              const SizedBox(height: 28),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                                decoration: BoxDecoration(
                                  color: colors.surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: colors.primaryContainer,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Icon(peerIcon, color: colors.onPrimaryContainer, size: 22),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '在$peerLabel端点击「立即接收」',
                                            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '打开$peerLabel LocalSend 的「接收」页即可看到本机卡片，已开启自动放行，无需二次确认。',
                                            style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (sessions.isNotEmpty) ...[
                                const SizedBox(height: 16),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                  decoration: BoxDecoration(
                                    color: colors.secondaryContainer.withValues(alpha: 0.55),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      for (final session in sessions)
                                        Padding(
                                          padding: const EdgeInsets.symmetric(vertical: 4),
                                          child: Row(
                                            children: [
                                              Icon(Icons.check_circle_rounded, size: 18, color: colors.primary),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: Text(
                                                  '${session.deviceInfo} (${session.ip})',
                                                  style: textTheme.bodyMedium,
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                              if (localIps.isNotEmpty && serverState != null) ...[
                                const SizedBox(height: 16),
                                TextButton.icon(
                                  onPressed: () => setState(() => _showLinks = !_showLinks),
                                  icon: Icon(_showLinks ? Icons.expand_less_rounded : Icons.link_rounded, size: 18),
                                  label: Text(_showLinks ? '收起浏览器链接' : '查看浏览器备用链接'),
                                ),
                                AnimatedCrossFade(
                                  duration: const Duration(milliseconds: 200),
                                  crossFadeState: _showLinks ? CrossFadeState.showSecond : CrossFadeState.showFirst,
                                  firstChild: const SizedBox.shrink(),
                                  secondChild: Container(
                                    width: double.infinity,
                                    margin: const EdgeInsets.only(top: 6),
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                    decoration: BoxDecoration(
                                      color: colors.surfaceContainerLow,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.6)),
                                    ),
                                    child: Column(
                                      children: [
                                        for (final ip in localIps)
                                          Builder(
                                            builder: (context) {
                                              final url = '${serverState.https ? 'https' : 'http'}://$ip:${serverState.port}';
                                              return Row(
                                                children: [
                                                  Expanded(
                                                    child: SelectableText(
                                                      url,
                                                      style: textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                                                    ),
                                                  ),
                                                  IconButton(
                                                    iconSize: 18,
                                                    visualDensity: VisualDensity.compact,
                                                    tooltip: '复制链接',
                                                    icon: const Icon(Icons.copy_rounded),
                                                    onPressed: () async {
                                                      await Clipboard.setData(ClipboardData(text: url));
                                                      if (context.mounted) {
                                                        context.showSnackBar('已复制链接');
                                                      }
                                                    },
                                                  ),
                                                ],
                                              );
                                            },
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _state == _PullShareState.stopping ? null : () => unawaited(_closeAndRestore()),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        child: Text(hasConnectedPeer ? '完成并返回' : '停止等待'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PulseBeacon extends StatelessWidget {
  final AnimationController controller;
  final bool active;
  final Color color;
  final IconData icon;

  const _PulseBeacon({
    required this.controller,
    required this.active,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 128,
      height: 128,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (!active)
            AnimatedBuilder(
              animation: controller,
              builder: (context, _) {
                final t = controller.value;
                return Container(
                  width: 72 + 56 * t,
                  height: 72 + 56 * t,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color.withValues(alpha: (1 - t) * 0.22),
                  ),
                );
              },
            ),
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: 0.14),
            ),
            child: Icon(icon, size: 38, color: color),
          ),
        ],
      ),
    );
  }
}
