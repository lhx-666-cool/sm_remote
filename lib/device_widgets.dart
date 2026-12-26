import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'device.dart';
import 'device_dialogs.dart';

/// Connectivity state rendered for each saved Sunshine host.
enum DeviceHealth {
  checking('检测中', Color(0xff619ad2)),
  online('在线', AppColors.onlineDot),
  offline('离线', Color(0xff96989c)),
  unknown('状态未知', Color(0xffcf922d));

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
    final colors = context.colors;
    final foreground = selected ? colors.onPrimaryContainer : colors.onSurface;
    final background = selected
        ? colors.primaryContainer
        : colors.surfaceContainerLow;
    return Semantics(
      button: true,
      selected: selected,
      label: '${device.os.label}，${health.label}',
      child: Material(
        color: background,
        borderRadius: AppRadii.control,
        child: InkWell(
          borderRadius: AppRadii.control,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              spacing: 13,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(
                      deviceOsIcon(device.os),
                      size: 23,
                      color: selected ? foreground : colors.onSurfaceVariant,
                    ),
                    Positioned(
                      bottom: -2,
                      right: -3,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: health.dot,
                          shape: BoxShape.circle,
                          border: Border.all(color: background, width: 2),
                        ),
                        child: const SizedBox.square(dimension: 12),
                      ),
                    ),
                  ],
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        device.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: foreground,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        device.displayAddress,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selected ? foreground : colors.muted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                if (probe?.latencyMs case final latency?)
                  Text(
                    '${latency}ms',
                    style: TextStyle(
                      color: selected ? foreground : colors.muted,
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class QuickAppTile extends StatelessWidget {
  const QuickAppTile({required this.app, this.onTap, this.onDelete, super.key});

  final QuickApp app;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final icon = switch (app.icon) {
      'terminal' => Icons.terminal_rounded,
      'browser' => Icons.public_rounded,
      'folder' => Icons.folder_open_outlined,
      'game' => Icons.sports_esports_outlined,
      _ => Icons.apps_rounded,
    };
    return Material(
      color: colors.surface,
      shape: context.panel,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadii.card,
        child: Padding(
          padding: const EdgeInsets.only(left: 12, right: 4),
          child: Row(
            children: [
              Icon(icon, color: colors.onSurfaceVariant, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  app.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (onDelete != null)
                IconButton(
                  tooltip: '移除${app.label}',
                  onPressed: onDelete,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: colors.muted,
                  ),
                )
              else
                const SizedBox(height: 48, width: 12),
            ],
          ),
        ),
      ),
    );
  }
}

class InfoRow extends StatelessWidget {
  const InfoRow({
    required this.label,
    required this.value,
    this.onCopy,
    super.key,
  });

  final String label;
  final String value;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final heading = Text(label, style: TextStyle(color: colors.muted));
    final data = Row(
      children: [
        Flexible(
          child: SelectableText(
            value,
            style: TextStyle(color: colors.onSurface, fontSize: 14),
          ),
        ),
        if (onCopy != null)
          IconButton(
            tooltip: '复制$label',
            onPressed: onCopy,
            icon: Icon(Icons.copy_outlined, size: 16, color: colors.muted),
            visualDensity: VisualDensity.compact,
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context);
        if (box.maxWidth < scaler.scale(310)) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [heading, const SizedBox(height: 2), data],
            ),
          );
        }
        return ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Row(
            children: [
              SizedBox(width: scaler.scale(112), child: heading),
              Expanded(child: data),
            ],
          ),
        );
      },
    );
  }
}
