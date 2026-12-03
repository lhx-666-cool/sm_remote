import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'device.dart';
import 'device_dialogs.dart';
import 'device_seascape.dart';

/// Connectivity state rendered for each saved Sunshine host.
enum DeviceHealth {
  checking('检测中', Color(0xffafdbff)),
  online('在线', AppColors.onlineDot),
  offline('离线', Color(0xff9aa6b2)),
  unknown('状态未知', Color(0xffffcf84));

  const DeviceHealth(this.label, this.dot);
  final String label;
  final Color dot;
}

class DeviceTile extends StatelessWidget {
  const DeviceTile({
    required this.device,
    required this.health,
    required this.selected,
    required this.onTap,
    this.probe,
    super.key,
  });

  final Device device;
  final DeviceHealth health;
  final DeviceProbeResult? probe;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final online = health == DeviceHealth.online;
    final waiting = health == DeviceHealth.checking;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.card,
          side: selected
              ? const BorderSide(color: AppColors.accent, width: 1.5)
              : const BorderSide(color: AppColors.borderSubtle),
        ),
        color: AppColors.surface,
        elevation: 0.4,
        shadowColor: const Color(0x10000000),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (context, box) {
            final coverWidth = (box.maxWidth * .36)
                .clamp(96.0, 138.0)
                .toDouble();
            return Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: coverWidth,
                  child: online || waiting
                      ? const DeviceSeascape()
                      : DevicePlatformCover(os: device.os),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: onTap,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 78),
                      child: Row(
                        children: [
                          SizedBox(
                            width: coverWidth,
                            height: 78,
                            child: online
                                ? Padding(
                                    padding: const EdgeInsets.all(6),
                                    child: Align(
                                      alignment: Alignment.topLeft,
                                      child: StatusChip(health, compact: true),
                                    ),
                                  )
                                : null,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    device.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: online
                                          ? AppColors.ink
                                          : AppColors.muted,
                                      fontSize: 15,
                                      fontWeight: online
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: online
                                              ? AppColors.accent
                                              : const Color(0xff9aa6b2),
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.all(3.5),
                                          child: Icon(
                                            deviceOsIcon(device.os),
                                            size: 12,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          device.displayAddress,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: AppColors.muted,
                                          ),
                                        ),
                                      ),
                                      if (online && probe?.latencyMs != null)
                                        Container(
                                          margin: const EdgeInsets.only(
                                            left: 6,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xffeaf7f0),
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                          ),
                                          child: Text(
                                            '${probe!.latencyMs}ms',
                                            style: const TextStyle(
                                              color: Color(0xff1d8f56),
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 10),
                            child: Icon(
                              Icons.chevron_right_rounded,
                              size: 19,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class QuickAppTile extends StatelessWidget {
  const QuickAppTile({
    required this.app,
    this.onTap,
    this.onDelete,
    super.key,
  });

  final QuickApp app;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  IconData _iconData(String key) => switch (key) {
    'terminal' => Icons.terminal_rounded,
    'browser' => Icons.public_rounded,
    'folder' => Icons.folder_open_rounded,
    'game' => Icons.sports_esports_rounded,
    _ => Icons.apps_rounded,
  };

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 112,
      height: 92,
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: AppColors.line),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Stack(
            children: [
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: const Color(0xffeef3fd),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          _iconData(app.icon),
                          color: AppColors.accent,
                          size: 20,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        app.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.ink,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (onDelete != null)
                Positioned(
                  right: 2,
                  top: 2,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: onDelete,
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(
                        Icons.close_rounded,
                        size: 14,
                        color: AppColors.muted,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class DashedCard extends StatelessWidget {
  const DashedCard({required this.child, this.onTap, super.key});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DashedBorderPainter(),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: child,
        ),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(16),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = const Color(0xffcbd5df)
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    const dash = 6.0;
    const gap = 4.0;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = (distance + dash).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class StripDivider extends StatelessWidget {
  const StripDivider({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox(
    height: 32,
    width: 1,
    child: ColoredBox(color: AppColors.line),
  );
}

class IconCell extends StatelessWidget {
  const IconCell({
    required this.icon,
    required this.label,
    this.onTap,
    this.selected = false,
    this.badgeColor,
    super.key,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool selected;
  final Color? badgeColor;

  @override
  Widget build(BuildContext context) {
    final color = selected
        ? AppColors.accent
        : onTap == null
        ? AppColors.muted
        : AppColors.ink;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(icon, size: 22, color: color),
              if (badgeColor != null)
                Positioned(
                  right: -3,
                  top: -2,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: badgeColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              height: 1.25,
            ),
          ),
        ],
      ),
    );
    return Semantics(
      selected: selected,
      child: onTap == null && selected
          ? content
          : TextButton(
              onPressed: onTap,
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(double.infinity, 60),
                shape: const RoundedRectangleBorder(),
              ),
              child: content,
            ),
    );
  }
}

class StatusChip extends StatelessWidget {
  const StatusChip(
    this.health, {
    this.compact = false,
    this.latencyMs,
    super.key,
  });

  final DeviceHealth health;
  final bool compact;
  final int? latencyMs;

  @override
  Widget build(BuildContext context) {
    final label = !compact && health == DeviceHealth.online && latencyMs != null
        ? '${health.label} · ${latencyMs}ms'
        : health.label;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: compact ? const Color(0xd818272e) : AppColors.badgeDark,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 7 : 10,
          vertical: compact ? 3 : 5,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: health.dot,
              ),
              child: const SizedBox.square(dimension: 6),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: compact ? 10.5 : 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class InfoRow extends StatelessWidget {
  const InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    this.onCopy,
    super.key,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 11),
    child: Row(
      children: [
        Icon(icon, size: 17, color: AppColors.muted),
        const SizedBox(width: 10),
        Text(
          label,
          style: const TextStyle(color: AppColors.muted, fontSize: 13),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: SelectableText(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(
              color: AppColors.ink,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        if (onCopy != null) ...[
          const SizedBox(width: 6),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onCopy,
            child: const Padding(
              padding: EdgeInsets.all(4),
              child: Icon(Icons.copy_rounded, size: 15, color: AppColors.muted),
            ),
          ),
        ],
      ],
    ),
  );
}

class MiniSpinner extends StatelessWidget {
  const MiniSpinner({super.key});
  @override
  Widget build(BuildContext context) => const SizedBox.square(
    dimension: 16,
    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
  );
}
