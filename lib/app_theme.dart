import 'package:material_ui/material_ui.dart';

/// Shared color palette and lightweight UI primitives used across all Dart views.
abstract final class AppColors {
  static const background = Color(0xfff3f5f8);
  static const surface = Color(0xffffffff);
  static const softSurface = Color(0xfff4f6f9);
  static const segmentBg = Color(0xfff1f4f8);
  static const ink = Color(0xff141c24);
  static const segmentText = Color(0xff2a3642);
  static const muted = Color(0xff64727e);
  static const accent = Color(0xff256bf4);
  static const accentSoft = Color(0xffeaf1ff);
  static const line = Color(0xffe6ecf0);
  static const dividerSoft = Color(0xffe9eef2);
  static const borderSubtle = Color(0xffedf1f5);
  static const danger = Color(0xffd9414c);
  static const dangerBg = Color(0xffffe9e6);
  static const dangerText = Color(0xff903b37);
  static const success = Color(0xff2c9e64);
  static const onlineDot = Color(0xff49df88);
  static const badgeDark = Color(0xff162328);
}

abstract final class AppRadii {
  static const card = BorderRadius.all(Radius.circular(15));
}

abstract final class AppStyles {
  static const pageHeading = TextStyle(
    color: AppColors.ink,
    fontSize: 22,
    fontWeight: FontWeight.w700,
  );
}

/// Compact horizontal segmented selector used in stream settings dialogs.
class SegmentRow<T> extends StatelessWidget {
  const SegmentRow({
    required this.items,
    required this.selected,
    required this.onSelect,
    super.key,
  });

  final List<(T, String)> items;
  final T selected;
  final ValueChanged<T>? onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.segmentBg,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        children: [
          for (final (value, label) in items)
            Expanded(
              child: GestureDetector(
                onTap: onSelect == null ? null : () => onSelect!(value),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding: const EdgeInsets.symmetric(
                    vertical: 9,
                    horizontal: 4,
                  ),
                  decoration: BoxDecoration(
                    color: value == selected
                        ? AppColors.accent
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: value == selected
                          ? Colors.white
                          : AppColors.segmentText,
                      fontSize: 12.5,
                      fontWeight: value == selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                      height: 1.25,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
