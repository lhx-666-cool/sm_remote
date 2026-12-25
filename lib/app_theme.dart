import 'package:material_ui/material_ui.dart';

abstract final class AppColors {
  static const background = Color(0xfff3f6fb);
  static const surface = Color(0xffffffff);
  static const softSurface = Color(0xfff5f8fc);
  static const segmentBg = Color(0xffedf2f8);
  static const ink = Color(0xff142640);
  static const segmentText = Color(0xff3d506a);
  static const muted = Color(0xff60718a);
  static const accent = Color(0xff245cda);
  static const accentSoft = Color(0xffe9f0ff);
  static const line = Color(0xffdfe7f1);
  static const dividerSoft = Color(0xffeaf0f6);
  static const borderSubtle = Color(0xffe6ecf4);
  static const danger = Color(0xffbf3544);
  static const dangerBg = Color(0xffffeeed);
  static const dangerText = Color(0xff992838);
  static const success = Color(0xff08785c);
  static const successSoft = Color(0xffe0f7ef);
  static const onlineDot = Color(0xff20c696);
  static const badgeDark = Color(0x99102440);
}

abstract final class AppRadii {
  static const card = BorderRadius.all(Radius.circular(16));
  static const control = BorderRadius.all(Radius.circular(11));
}

abstract final class AppStyles {
  static const pageHeading = TextStyle(
    color: AppColors.ink,
    fontSize: 22,
    fontWeight: FontWeight.w700,
  );
  static const sectionHeading = TextStyle(
    color: AppColors.ink,
    fontSize: 16,
    fontWeight: FontWeight.w700,
  );
  static const caption = TextStyle(
    color: AppColors.muted,
    fontSize: 13,
    height: 1.55,
  );
  static const panel = RoundedRectangleBorder(
    borderRadius: AppRadii.card,
    side: BorderSide(color: AppColors.line),
  );
}

ThemeData appTheme() {
  const control = RoundedRectangleBorder(borderRadius: AppRadii.control);
  const input = OutlineInputBorder(
    borderRadius: AppRadii.control,
    borderSide: BorderSide(color: AppColors.line),
  );
  return ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: AppColors.accent,
      primary: AppColors.accent,
      onPrimary: Colors.white,
      primaryContainer: AppColors.accentSoft,
      surface: AppColors.surface,
      onSurface: AppColors.ink,
      onSurfaceVariant: AppColors.muted,
      outlineVariant: AppColors.line,
      error: AppColors.danger,
    ),
    fontFamilyFallback: const [
      'PingFang SC',
      'Microsoft YaHei',
      'Noto Sans CJK SC',
      'sans-serif',
    ],
    scaffoldBackgroundColor: AppColors.background,
    dividerColor: AppColors.line,
    appBarTheme: const AppBarThemeData(
      backgroundColor: AppColors.background,
      foregroundColor: AppColors.ink,
      centerTitle: false,
      scrolledUnderElevation: 0,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(20)),
      ),
      titleTextStyle: TextStyle(
        fontSize: 19,
        fontWeight: FontWeight.w700,
        color: AppColors.ink,
      ),
      contentTextStyle: TextStyle(
        fontSize: 14,
        color: AppColors.segmentText,
        height: 1.55,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: AppColors.softSurface,
      border: input,
      enabledBorder: input,
      focusedBorder: input.copyWith(
        borderSide: const BorderSide(color: AppColors.accent, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: control,
        minimumSize: const Size(64, 42),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: control,
        minimumSize: const Size(64, 42),
        side: const BorderSide(color: AppColors.line),
        foregroundColor: AppColors.segmentText,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: control),
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      shape: AppStyles.panel,
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: AppColors.ink,
      actionTextColor: Color(0xffaaceff),
      behavior: SnackBarBehavior.floating,
      shape: control,
    ),
  );
}

class AppBrand extends StatelessWidget {
  const AppBrand({this.compact = false, super.key});

  final bool compact;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Image.asset(
        'assets/tray_icon.png',
        width: 32,
        height: 32,
        semanticLabel: compact ? 'SM 远程' : null,
        excludeFromSemantics: !compact,
      ),
      if (!compact) const SizedBox(width: 10),
      if (!compact)
        const Flexible(
          child: Text(
            'SM 远程',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 19,
              color: AppColors.ink,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
    ],
  );
}

bool validateAndReveal(FormState form) {
  final invalid = form.validateGranularly();
  if (invalid.isEmpty) return true;
  final field = invalid.first;
  // Wait for the error text to take up space before scrolling to the field.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (field.mounted) Scrollable.ensureVisible(field.context, alignment: .2);
  });
  return false;
}

// Keep wrapped actions in the scrollable area when the keyboard is open.
Widget scrollablePrompt({
  required Widget title,
  required Widget content,
  required List<Widget> actions,
}) => AlertDialog(
  title: title,
  scrollable: true,
  content: Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 20,
    children: [
      content,
      OverflowBar(
        alignment: MainAxisAlignment.end,
        overflowAlignment: OverflowBarAlignment.end,
        spacing: 8,
        overflowSpacing: 4,
        children: actions,
      ),
    ],
  ),
);

/// Keep actions visible unless the keyboard or large text leaves too little room.
class SettingsDialog extends StatelessWidget {
  const SettingsDialog({
    required this.icon,
    required this.title,
    required this.child,
    required this.saving,
    required this.onSave,
    required this.saveLabel,
    this.secondaryAction,
    this.error,
    super.key,
  });

  final IconData icon;
  final String title;
  final Widget child;
  final bool saving;
  final VoidCallback onSave;
  final String saveLabel;
  final Widget? secondaryAction;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final close = saving ? null : () => Navigator.pop(context);
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 10, 10),
      child: Row(
        children: [
          Icon(icon, size: 22, color: AppColors.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              style: AppStyles.sectionHeading.copyWith(fontSize: 18),
            ),
          ),
          IconButton(
            tooltip: '关闭',
            onPressed: close,
            icon: const Icon(Icons.close_rounded, size: 20),
          ),
        ],
      ),
    );
    final body = Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: child,
    );
    final footer = Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (error != null)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 72),
                  child: SingleChildScrollView(
                    child: Text(
                      error!,
                      style: const TextStyle(color: AppColors.danger),
                    ),
                  ),
                ),
              ),
            ),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              ?secondaryAction,
              TextButton(onPressed: close, child: const Text('取消')),
              FilledButton(
                onPressed: saving ? null : onSave,
                child: Text(saving ? '保存中…' : saveLabel),
              ),
            ],
          ),
        ],
      ),
    );
    const divider = Divider(height: 1, color: AppColors.line);
    return Dialog(
      backgroundColor: AppColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      constraints: const BoxConstraints(maxWidth: 540, maxHeight: 760),
      child: LayoutBuilder(
        builder: (context, box) {
          final compact =
              box.maxHeight < MediaQuery.textScalerOf(context).scale(360);
          final content = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              divider,
              if (compact)
                body
              else
                Flexible(child: SingleChildScrollView(child: body)),
              divider,
              footer,
            ],
          );
          return compact ? SingleChildScrollView(child: content) : content;
        },
      ),
    );
  }
}

/// Keep each choice keyboard accessible, wrapping into rows at large text sizes.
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
    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: AppColors.segmentBg,
        borderRadius: AppRadii.control,
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: LayoutBuilder(
          builder: (context, box) {
            final minWidth = (items.length > 3 ? 46 : 76) * scale;
            final columns = (box.maxWidth / minWidth).floor().clamp(
              1,
              items.length,
            );
            return Wrap(
              children: [
                for (final (value, label) in items)
                  SizedBox(
                    width: box.maxWidth / columns,
                    child: Semantics(
                      selected: value == selected,
                      child: Material(
                        color: value == selected
                            ? AppColors.accent
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        child: InkWell(
                          onTap: onSelect == null
                              ? null
                              : () => onSelect!(value),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            alignment: Alignment.center,
                            constraints: const BoxConstraints(minHeight: 40),
                            padding: const EdgeInsets.symmetric(
                              vertical: 8,
                              horizontal: 3,
                            ),
                            child: Text(
                              label,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: value == selected
                                    ? Colors.white
                                    : AppColors.segmentText,
                                fontSize: 13,
                                fontWeight: value == selected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                height: 1.3,
                              ),
                            ),
                          ),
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
