import 'package:flutter/material.dart';
import 'package:localsend_app/config/landrop_design.dart';
import 'package:localsend_app/util/device_type_ext.dart';
import 'package:localsend_app/widget/custom_progress_bar.dart';
import 'package:localsend_isolates/model/device.dart';

class DeviceListTile extends StatelessWidget {
  final Device device;
  final bool isFavorite;

  /// If not null, this name is used instead of [Device.alias].
  final String? nameOverride;

  final String? info;
  final double? progress;
  final VoidCallback? onTap;
  final VoidCallback? onSendTap;
  final VoidCallback? onDetailsTap;
  final VoidCallback? onPullTap;

  const DeviceListTile({
    required this.device,
    this.isFavorite = false,
    this.nameOverride,
    this.info,
    this.progress,
    this.onTap,
    this.onSendTap,
    this.onDetailsTap,
    this.onPullTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = LanDropColors.of(context);
    final metaParts = <String>[
      device.ip != null ? (device.https ? 'HTTPS' : 'HTTP') : 'WebRTC',
      if (device.deviceModel != null && device.deviceModel!.isNotEmpty) device.deviceModel!,
      if (device.ip != null) device.ip!,
    ];

    return LanDropCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              LanDropIconBadge(
                icon: device.deviceType.icon,
                backgroundColor: c.greenSoft,
                iconColor: c.greenText,
                size: 42,
                iconSize: 21,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            nameOverride ?? device.alias,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: c.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (isFavorite) ...[
                          const SizedBox(width: 7),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: c.accentSoft,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'Paired',
                              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: c.accent),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      info ?? metaParts.join(' · '),
                      style: TextStyle(
                        fontSize: 12,
                        color: c.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (onSendTap != null) ...[
                const SizedBox(width: 10),
                LanDropPrimaryPill(
                  label: 'Send',
                  icon: Icons.send_rounded,
                  onPressed: onSendTap,
                ),
              ],
              if (onPullTap != null) ...[
                const SizedBox(width: 8),
                LanDropTintedPill(
                  label: 'Receive',
                  icon: Icons.download_rounded,
                  onPressed: onPullTap,
                ),
              ],
              if (onDetailsTap != null) ...[
                const SizedBox(width: 7),
                LanDropTintedIconButton(
                  icon: Icons.info_outline_rounded,
                  tooltip: 'Device info',
                  onPressed: onDetailsTap,
                ),
              ],
            ],
          ),
          if (progress != null) ...[
            const SizedBox(height: 9),
            CustomProgressBar(progress: progress!),
          ],
        ],
      ),
    );
  }
}
