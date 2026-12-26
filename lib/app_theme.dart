import 'package:material_ui/material_ui.dart';

abstract final class AppColors {
  static const onlineDot = Color(0xff20c696);
  static const badgeDark = Color(0x99102440);
}

abstract final class AppRadii {
  static const card = BorderRadius.all(Radius.circular(16));
  static const control = BorderRadius.all(Radius.circular(11));
}

extension AppScheme on ColorScheme {
  bool get _dark => brightness == Brightness.dark;

  Color get muted => _dark ? const Color(0xffa9b9d0) : const Color(0xff60718a);
  Color get dividerSoft =>
      _dark ? const Color(0xff2a394e) : const Color(0xffeaf0f6);
  Color get borderSubtle =>
      _dark ? const Color(0xff304057) : const Color(0xffe6ecf4);
  Color get success =>
      _dark ? const Color(0xff6ae2be) : const Color(0xff08785c);
  Color get successSoft =>
      _dark ? const Color(0xff143e39) : const Color(0xffe0f7ef);

  RoundedRectangleBorder get _panel => RoundedRectangleBorder(
    borderRadius: AppRadii.card,
    side: BorderSide(color: outlineVariant),
  );
}

extension AppStyles on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  RoundedRectangleBorder get panel => colors._panel;
  TextStyle get pageHeading => TextStyle(
    color: colors.onSurface,
    fontSize: 22,
    fontWeight: FontWeight.w700,
  );
  TextStyle get sectionHeading => TextStyle(
    color: colors.onSurface,
    fontSize: 16,
    fontWeight: FontWeight.w700,
  );
  TextStyle get caption =>
      TextStyle(color: colors.muted, fontSize: 13, height: 1.55);
}

ThemeData appTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  Color tone(int light, int night) => Color(dark ? night : light);
  final background = tone(0xfff3f6fb, 0xff101825);
  final colors = ColorScheme.fromSeed(
    brightness: brightness,
    seedColor: const Color(0xff245cda),
    primary: tone(0xff245cda, 0xff9bbfff),
    onPrimary: tone(0xffffffff, 0xff072e65),
    primaryContainer: tone(0xffe9f0ff, 0xff203c64),
    surface: tone(0xffffffff, 0xff192436),
    surfaceContainerLow: tone(0xfff5f8fc, 0xff1f2d42),
    surfaceContainer: tone(0xffedf2f8, 0xff27364c),
    onSurface: tone(0xff142640, 0xffe8effb),
    onSurfaceVariant: tone(0xff3d506a, 0xffc6d3e6),
    outlineVariant: tone(0xffdfe7f1, 0xff35465e),
    error: tone(0xffbf3544, 0xffffaab0),
    errorContainer: tone(0xffffeeed, 0xff51262f),
    onErrorContainer: tone(0xff992838, 0xffffc9cc),
    inverseSurface: tone(0xff142640, 0xffe1ebfa),
    onInverseSurface: tone(0xffffffff, 0xff142640),
    inversePrimary: tone(0xffaaceff, 0xff174cb7),
  );
  const control = RoundedRectangleBorder(borderRadius: AppRadii.control);
  final input = OutlineInputBorder(
    borderRadius: AppRadii.control,
    borderSide: BorderSide(color: colors.outlineVariant),
  );
  const fonts = [
    'PingFang SC',
    'Microsoft YaHei',
    'Noto Sans CJK SC',
    'sans-serif',
  ];
  return ThemeData(
    colorScheme: colors,
    fontFamilyFallback: fonts,
    scaffoldBackgroundColor: background,
    dividerColor: colors.outlineVariant,
    dividerTheme: DividerThemeData(color: colors.outlineVariant),
    appBarTheme: AppBarThemeData(
      backgroundColor: background,
      foregroundColor: colors.onSurface,
      centerTitle: false,
      scrolledUnderElevation: 0,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(20)),
      ),
      titleTextStyle: TextStyle(
        fontFamilyFallback: fonts,
        fontSize: 19,
        fontWeight: FontWeight.w700,
        color: colors.onSurface,
      ),
      contentTextStyle: TextStyle(
        fontFamilyFallback: fonts,
        fontSize: 14,
        color: colors.onSurfaceVariant,
        height: 1.55,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: colors.surfaceContainerLow,
      border: input,
      enabledBorder: input,
      focusedBorder: input.copyWith(
        borderSide: BorderSide(color: colors.primary, width: 1.5),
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
        side: BorderSide(color: colors.outlineVariant),
        foregroundColor: colors.onSurfaceVariant,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: control),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: colors.surface,
      surfaceTintColor: Colors.transparent,
      shape: colors._panel,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: colors.inverseSurface,
      actionTextColor: colors.inversePrimary,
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
        Flexible(
          child: Text(
            'SM 远程',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 19,
              color: context.colors.onSurface,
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
          Icon(icon, size: 22, color: context.colors.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              style: context.sectionHeading.copyWith(fontSize: 18),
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
                      style: TextStyle(color: context.colors.error),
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
    const divider = Divider(height: 1);
    return Dialog(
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
      decoration: BoxDecoration(
        color: context.colors.surfaceContainer,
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
                            ? context.colors.primary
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
                                    ? context.colors.onPrimary
                                    : context.colors.onSurfaceVariant,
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
