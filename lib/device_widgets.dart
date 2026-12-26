import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'device.dart';
import 'device_dialogs.dart';

/// Connectivity state rendered for each saved Sunshine host.
enum DeviceHealth {
  checking('检测中', Color(0xff71acff)),
  online('在线', AppColors.onlineDot),
  offline('离线', Color(0xffa4b2c4)),
  unknown('状态未知', Color(0xfff7b451));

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
    final online = health == DeviceHealth.online;
    final background = selected ? colors.primaryContainer : colors.surface;
    return Semantics(
      button: true,
      selected: selected,
      label: '${device.os.label}，${health.label}',
      child: Material(
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.card,
          side: BorderSide(
            color: selected
                ? colors.primary.withValues(alpha: .4)
                : colors.borderSubtle,
          ),
        ),
        color: background,
        child: InkWell(
          borderRadius: AppRadii.card,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 15, 10, 15),
            child: Row(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: selected
                            ? colors.primary
                            : online
                            ? colors.primaryContainer
                            : colors.surfaceContainer,
                        borderRadius: AppRadii.control,
                      ),
                      child: Icon(
                        deviceOsIcon(device.os),
                        color: selected
                            ? colors.onPrimary
                            : online
                            ? colors.primary
                            : colors.muted,
                        size: 23,
                      ),
                    ),
                    Positioned(
                      bottom: -2,
                      right: -2,
                      child: Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: health.dot,
                          shape: BoxShape.circle,
                          border: Border.all(color: background, width: 2.5),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        device.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selected ? colors.primary : colors.onSurface,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        device.displayAddress,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: colors.muted),
                      ),
                    ],
                  ),
                ),
                if (online && probe?.latencyMs != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(
                      '${probe!.latencyMs}ms',
                      style: TextStyle(
                        color: colors.success,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                const SizedBox(width: 6),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: selected ? colors.primary : colors.muted,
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
      'folder' => Icons.folder_open_rounded,
      'game' => Icons.sports_esports_rounded,
      _ => Icons.apps_rounded,
    };
    return Material(
      color: colors.surface,
      shape: context.panel,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadii.card,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
          child: Row(
            children: [
              Icon(icon, color: colors.primary, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  app.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (onDelete != null)
                IconButton(
                  tooltip: '移除${app.label}',
                  onPressed: onDelete,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: colors.muted,
                  ),
                )
              else
                const SizedBox(height: 40, width: 12),
            ],
          ),
        ),
      ),
    );
  }
}

class StripDivider extends StatelessWidget {
  const StripDivider({super.key});

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 24,
    width: 1,
    child: ColoredBox(color: context.colors.outlineVariant),
  );
}

class IconCell extends StatelessWidget {
  const IconCell({
    required this.icon,
    required this.label,
    this.onTap,
    this.selected = false,
    this.horizontal = false,
    this.badgeColor,
    super.key,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool selected;
  final bool horizontal;
  final Color? badgeColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final color = selected
        ? colors.primary
        : onTap == null
        ? colors.muted
        : colors.onSurfaceVariant;
    final glyph = Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(icon, size: horizontal ? 19 : 22, color: color),
        if (badgeColor != null)
          Positioned(
            right: -4,
            top: -3,
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: badgeColor,
                shape: BoxShape.circle,
                border: Border.all(color: colors.surface, width: 1.5),
              ),
            ),
          ),
      ],
    );
    final title = Text(
      label,
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: color,
        fontSize: horizontal ? 14 : 12,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        height: 1.3,
      ),
    );
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected && horizontal
            ? colors.primaryContainer
            : Colors.transparent,
        borderRadius: AppRadii.control,
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadii.control,
          child: Padding(
            padding: horizontal
                ? const EdgeInsets.symmetric(horizontal: 12, vertical: 12)
                : const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
            child: horizontal
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      glyph,
                      const SizedBox(width: 8),
                      Flexible(child: title),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 15,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? colors.primaryContainer
                              : Colors.transparent,
                          borderRadius: AppRadii.card,
                        ),
                        child: glyph,
                      ),
                      const SizedBox(height: 4),
                      title,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class StatusChip extends StatelessWidget {
  const StatusChip(this.health, {this.latencyMs, super.key});

  final DeviceHealth health;
  final int? latencyMs;

  @override
  Widget build(BuildContext context) {
    final label = health == DeviceHealth.online && latencyMs != null
        ? '${health.label} · ${latencyMs}ms'
        : health.label;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.badgeDark,
        borderRadius: AppRadii.card,
        border: Border.all(color: Colors.white24),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: health.dot,
            ),
            child: const SizedBox.square(dimension: 8),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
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
  Widget build(BuildContext context) {
    final colors = context.colors;
    final heading = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: colors.muted),
        const SizedBox(width: 10),
        Text(label, style: context.caption),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        final stacked =
            box.maxWidth < MediaQuery.textScalerOf(context).scale(260);
        final data = Row(
          children: [
            Expanded(
              child: SelectableText(
                value,
                textAlign: stacked ? TextAlign.start : TextAlign.end,
                style: TextStyle(
                  color: colors.onSurface,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (onCopy != null)
              IconButton(
                tooltip: '复制$label',
                onPressed: onCopy,
                icon: Icon(Icons.copy_rounded, size: 17, color: colors.primary),
              ),
          ],
        );
        return Padding(
          padding: EdgeInsets.symmetric(vertical: stacked ? 10 : 4),
          child: stacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [heading, const SizedBox(height: 4), data],
                )
              : ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 42),
                  child: Row(
                    children: [
                      heading,
                      const SizedBox(width: 16),
                      Expanded(child: data),
                    ],
                  ),
                ),
        );
      },
    );
  }
}
