import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Centralized Apple / AirDrop minimalist design tokens for LanDrop v2.0.
class LanDropColors {
  final bool isDark;
  final Color appBg;
  final Color sidebarBg;
  final Color cardBg;
  final Color cardElevated;
  final Color borderHairline;
  final Color borderSubtle;
  final Color divider;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color accent;
  final Color accentSoft;
  final Color accentBorder;
  final Color green;
  final Color greenSoft;
  final Color greenText;
  final Color orange;
  final Color orangeSoft;
  final Color orangeText;
  final Color dangerSoft;
  final Color dangerText;
  final Color controlBg;

  const LanDropColors._({
    required this.isDark,
    required this.appBg,
    required this.sidebarBg,
    required this.cardBg,
    required this.cardElevated,
    required this.borderHairline,
    required this.borderSubtle,
    required this.divider,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.accent,
    required this.accentSoft,
    required this.accentBorder,
    required this.green,
    required this.greenSoft,
    required this.greenText,
    required this.orange,
    required this.orangeSoft,
    required this.orangeText,
    required this.dangerSoft,
    required this.dangerText,
    required this.controlBg,
  });

  static const light = LanDropColors._(
    isDark: false,
    appBg: Color(0xFFFFFFFF),
    sidebarBg: Color(0xFFF5F5F7),
    cardBg: Color(0xFFF7F8FA),
    cardElevated: Color(0xFFFFFFFF),
    borderHairline: Color(0x13000000),
    borderSubtle: Color(0x0E000000),
    divider: Color(0x10000000),
    textPrimary: Color(0xFF1D1D1F),
    textSecondary: Color(0xFF6E6E73),
    textTertiary: Color(0xFF8E8E93),
    accent: Color(0xFF007AFF),
    accentSoft: Color(0x1A007AFF),
    accentBorder: Color(0x38007AFF),
    green: Color(0xFF34C759),
    greenSoft: Color(0x1F34C759),
    greenText: Color(0xFF1B8A3A),
    orange: Color(0xFFFF9500),
    orangeSoft: Color(0x21FF9500),
    orangeText: Color(0xFFB86300),
    dangerSoft: Color(0x1AFF3B30),
    dangerText: Color(0xFFD92D20),
    controlBg: Color(0x1A767680),
  );

  static const dark = LanDropColors._(
    isDark: true,
    appBg: Color(0xFF18181A),
    sidebarBg: Color(0xFF131315),
    cardBg: Color(0xFF222226),
    cardElevated: Color(0xFF28282D),
    borderHairline: Color(0x18FFFFFF),
    borderSubtle: Color(0x11FFFFFF),
    divider: Color(0x14FFFFFF),
    textPrimary: Color(0xFFF5F5F7),
    textSecondary: Color(0xFFA1A1A6),
    textTertiary: Color(0xFF7C7C82),
    accent: Color(0xFF0A84FF),
    accentSoft: Color(0x2E0A84FF),
    accentBorder: Color(0x570A84FF),
    green: Color(0xFF30D158),
    greenSoft: Color(0x2E30D158),
    greenText: Color(0xFF4CD964),
    orange: Color(0xFFFF9F0A),
    orangeSoft: Color(0x2EFF9F0A),
    orangeText: Color(0xFFFFB340),
    dangerSoft: Color(0x29FF453A),
    dangerText: Color(0xFFFF6961),
    controlBg: Color(0x3D767680),
  );

  static LanDropColors of(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }
}

/// Minimalist AirDrop-inspired concentric radar glyph used as the LanDrop icon.
class LanDropGlyph extends StatelessWidget {
  final double size;
  final Color? color;

  const LanDropGlyph({
    this.size = 20,
    this.color,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveColor = color ?? IconTheme.of(context).color ?? LanDropColors.of(context).accent;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _LanDropGlyphPainter(color: effectiveColor),
      ),
    );
  }
}

class _LanDropGlyphPainter extends CustomPainter {
  final Color color;

  const _LanDropGlyphPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final unit = size.width / 24.0;
    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0 * unit
      ..strokeCap = StrokeCap.round;

    // Two concentric open-bottom arcs (270 deg sweep, gap at bottom)
    const startAngle = 0.75 * math.pi;
    const sweepAngle = 1.5 * math.pi;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: 9.6 * unit),
      startAngle,
      sweepAngle,
      false,
      strokePaint,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: 5.8 * unit),
      startAngle,
      sweepAngle,
      false,
      strokePaint,
    );

    final dotPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, 2.2 * unit, dotPaint);
  }

  @override
  bool shouldRepaint(covariant _LanDropGlyphPainter oldDelegate) => oldDelegate.color != color;
}

/// Breathing Apple AirDrop centerpiece beacon for the Receive tab.
class LanDropBeacon extends StatefulWidget {
  final bool connected;
  final bool syncing;
  final bool animate;
  final double outerSize;
  final double coreSize;
  final double glyphSize;

  const LanDropBeacon({
    required this.connected,
    required this.syncing,
    required this.animate,
    this.outerSize = 114,
    this.coreSize = 68,
    this.glyphSize = 32,
    super.key,
  });

  @override
  State<LanDropBeacon> createState() => _LanDropBeaconState();
}

class _LanDropBeaconState extends State<LanDropBeacon> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3000),
    );
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant LanDropBeacon oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  void _syncAnimation() {
    if (widget.animate && (widget.connected || widget.syncing)) {
      if (!_controller.isAnimating) {
        unawaited(_controller.repeat());
      }
    } else {
      if (_controller.isAnimating) {
        _controller.stop();
        _controller.value = 0;
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    final Color coreBg;
    final Color coreBorder;
    final Color glyphColor;
    if (widget.syncing) {
      coreBg = c.accent;
      coreBorder = c.accent;
      glyphColor = Colors.white;
    } else if (widget.connected) {
      coreBg = c.accentSoft;
      coreBorder = c.accentBorder;
      glyphColor = c.accent;
    } else {
      coreBg = c.orangeSoft;
      coreBorder = c.orange.withValues(alpha: 0.28);
      glyphColor = c.orangeText;
    }

    return SizedBox(
      width: widget.outerSize,
      height: widget.outerSize,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (widget.animate && (widget.connected || widget.syncing))
            AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final t1 = _controller.value;
                final t2 = (_controller.value + 0.5) % 1.0;
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    _buildRing(t1, c.accent),
                    _buildRing(t2, c.accent),
                  ],
                );
              },
            ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            width: widget.coreSize,
            height: widget.coreSize,
            decoration: BoxDecoration(
              color: coreBg,
              shape: BoxShape.circle,
              border: Border.all(color: coreBorder),
              boxShadow: widget.syncing
                  ? [
                      BoxShadow(
                        color: c.accent.withValues(alpha: 0.32),
                        blurRadius: 20,
                        offset: const Offset(0, 6),
                      ),
                    ]
                  : null,
            ),
            child: Center(
              child: LanDropGlyph(size: widget.glyphSize, color: glyphColor),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRing(double progress, Color accent) {
    final curved = Curves.easeOutCubic.transform(progress);
    final diameter = widget.coreSize + (widget.outerSize - widget.coreSize) * curved;
    final opacity = (1.0 - curved) * 0.42;
    return Container(
      width: diameter,
      height: diameter,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: accent.withValues(alpha: opacity.clamp(0.0, 1.0)),
          width: 1.5,
        ),
      ),
    );
  }
}

/// Primary solid Apple Blue pill CTA (e.g. Send, Sync Now, Done).
class LanDropPrimaryPill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final double height;
  final Color? backgroundColor;

  const LanDropPrimaryPill({
    required this.label,
    this.icon,
    required this.onPressed,
    this.height = 32,
    this.backgroundColor,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    final bg = backgroundColor ?? c.accent;
    return SizedBox(
      height: height,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 15),
              const SizedBox(width: 6),
            ],
            Text(label),
          ],
        ),
      ),
    );
  }
}

/// Secondary Apple Blue tinted pill action (e.g. Change, Edit, Restart, About, View).
class LanDropTintedPill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final double height;
  final bool danger;

  const LanDropTintedPill({
    required this.label,
    this.icon,
    required this.onPressed,
    this.height = 32,
    this.danger = false,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    final bg = danger ? c.dangerSoft : c.accentSoft;
    final fg = danger ? c.dangerText : c.accent;
    return SizedBox(
      height: height,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: fg,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 15),
              const SizedBox(width: 5),
            ],
            Text(label),
          ],
        ),
      ),
    );
  }
}

/// Secondary Apple Blue tinted pill icon button (e.g. Open Folder, Info).
class LanDropTintedIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double width;
  final double height;
  final double iconSize;

  const LanDropTintedIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.width = 34,
    this.height = 32,
    this.iconSize = 17,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: c.accentSoft,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(
            width: width,
            height: height,
            child: Icon(icon, size: iconSize, color: c.accent),
          ),
        ),
      ),
    );
  }
}

/// Soft frosted Apple card container with hairline border.
class LanDropCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final double borderRadius;
  final Color? color;
  final Color? borderColor;

  const LanDropCard({
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
    this.onTap,
    this.borderRadius = 16,
    this.color,
    this.borderColor,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(borderRadius),
      side: BorderSide(color: borderColor ?? c.borderHairline),
    );
    return Material(
      color: color ?? c.cardBg,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: onTap != null
          ? InkWell(
              onTap: onTap,
              child: Padding(padding: padding, child: child),
            )
          : Padding(padding: padding, child: child),
    );
  }
}

/// Leading rounded-square soft-tinted icon container for cards.
class LanDropIconBadge extends StatelessWidget {
  final IconData icon;
  final Color backgroundColor;
  final Color iconColor;
  final double size;
  final double iconSize;

  const LanDropIconBadge({
    required this.icon,
    required this.backgroundColor,
    required this.iconColor,
    this.size = 38,
    this.iconSize = 20,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Icon(icon, size: iconSize, color: iconColor),
    );
  }
}

/// Clickable green/amber IP + Connection status pill.
class LanDropStatusPill extends StatelessWidget {
  final String label;
  final bool connected;
  final bool offline;
  final VoidCallback? onTap;
  final double fontSize;

  const LanDropStatusPill({
    required this.label,
    required this.connected,
    this.offline = false,
    this.onTap,
    this.fontSize = 11.5,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    final Color bg;
    final Color fg;
    final Color dot;
    if (offline) {
      bg = c.dangerSoft;
      fg = c.dangerText;
      dot = c.dangerText;
    } else if (connected) {
      bg = c.greenSoft;
      fg = c.greenText;
      dot = c.green;
    } else {
      bg = c.orangeSoft;
      fg = c.orangeText;
      dot = c.orange;
    }

    return Material(
      color: bg,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w600,
                  color: fg,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Crisp Apple iOS-style green-track toggle switch.
class LanDropSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;

  const LanDropSwitch({
    required this.value,
    required this.onChanged,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    return GestureDetector(
      onTap: onChanged != null ? () => onChanged!(!value) : null,
      child: MouseRegion(
        cursor: onChanged != null ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          width: 40,
          height: 23,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: value ? c.green : c.controlBg,
            borderRadius: BorderRadius.circular(999),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 19,
              height: 19,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.2),
                    blurRadius: 3,
                    offset: const Offset(0, 1),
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

/// Opens the frosted Apple-style About LanDrop dialog explaining what LanDrop does,
/// how outbound LAN pulling bypasses firewalls/VPNs, and 1-to-1 local pairing.
Future<void> showLanDropAboutDialog(BuildContext context, {required String versionLabel}) async {
  await showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.36),
    builder: (dialogContext) {
      final c = LanDropColors.of(dialogContext);
      final isCompact = MediaQuery.sizeOf(dialogContext).width < 480;

      return Dialog(
        backgroundColor: c.cardElevated,
        elevation: 16,
        insetPadding: EdgeInsets.symmetric(horizontal: isCompact ? 16 : 24, vertical: 20),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: c.borderHairline),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 452),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(isCompact ? 16 : 22, isCompact ? 18 : 22, isCompact ? 16 : 22, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: isCompact ? 38 : 42,
                      height: isCompact ? 38 : 42,
                      decoration: BoxDecoration(
                        color: c.accent,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: c.accent.withValues(alpha: 0.28),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Center(
                        child: LanDropGlyph(size: isCompact ? 21 : 24, color: Colors.white),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'LanDrop',
                            style: TextStyle(
                              fontSize: isCompact ? 17 : 18,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                              color: c.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            'Zero-touch LAN photo sync & instant Wi-Fi file drop',
                            style: TextStyle(fontSize: 12, color: c.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: c.accentSoft,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        versionLabel,
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.accent),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _AboutFeatureTile(
                  icon: Icons.sync_rounded,
                  badgeBg: c.accentSoft,
                  badgeFg: c.accent,
                  title: 'Automatic Photo & Video Sync',
                  description:
                      'Walk back onto office Wi-Fi and new Camera, WeChat & Screenshot media '
                      'land automatically in daily YYYY-MM-DD folders with deduplication.',
                ),
                const SizedBox(height: 9),
                _AboutFeatureTile(
                  icon: Icons.shield_outlined,
                  badgeBg: c.greenSoft,
                  badgeFg: c.greenText,
                  title: 'Works Behind Firewalls & VPNs',
                  description:
                      'PC initiates outbound LAN pulls (port 53318) with direct local routing — '
                      'bypassing strict enterprise firewalls (CrowdStrike) and Clash/VPN tunnels.',
                ),
                const SizedBox(height: 9),
                _AboutFeatureTile(
                  icon: Icons.wifi_rounded,
                  badgeBg: c.accentSoft,
                  badgeFg: c.accent,
                  title: '100% Local, Private & 1-to-1 Paired',
                  description:
                      'Transfers stay strictly inside your Wi-Fi with zero cloud or accounts. '
                      'Cryptographic pairing ensures your PC only syncs with your own phone.',
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '$versionLabel · by Jeff · LocalSend protocol',
                        style: TextStyle(fontSize: 11, color: c.textTertiary),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    LanDropPrimaryPill(
                      label: 'Done',
                      onPressed: () => Navigator.of(dialogContext).pop(),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _AboutFeatureTile extends StatelessWidget {
  final IconData icon;
  final Color badgeBg;
  final Color badgeFg;
  final String title;
  final String description;

  const _AboutFeatureTile({
    required this.icon,
    required this.badgeBg,
    required this.badgeFg,
    required this.title,
    required this.description,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    return LanDropCard(
      borderRadius: 13,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LanDropIconBadge(
            icon: icon,
            backgroundColor: badgeBg,
            iconColor: badgeFg,
            size: 34,
            iconSize: 18,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  description,
                  style: TextStyle(fontSize: 11.5, color: c.textSecondary, height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
