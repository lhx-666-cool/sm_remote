import 'package:material_ui/material_ui.dart';

abstract final class AppColors {
  static const onlineDot = Color(0xff30a46c);
}

abstract final class AppRadii {
  static const card = BorderRadius.all(Radius.circular(8));
  static const control = BorderRadius.all(Radius.circular(5));
}

extension AppScheme on ColorScheme {
  bool get _dark => brightness == Brightness.dark;

  Color get muted => _dark ? const Color(0xffb0b1b6) : const Color(0xff65686e);
  Color get success =>
      _dark ? const Color(0xff78d6a0) : const Color(0xff197447);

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
    fontSize: 20,
    fontWeight: FontWeight.w600,
  );
  TextStyle get sectionHeading => TextStyle(
    color: colors.onSurface,
    fontSize: 15,
    fontWeight: FontWeight.w600,
  );
  TextStyle get caption =>
      TextStyle(color: colors.muted, fontSize: 13, height: 1.55);
}

ThemeData appTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  Color tone(int light, int night) => Color(dark ? night : light);
  final background = tone(0xfff5f5f6, 0xff1c1c1e);
  final colors = ColorScheme.fromSeed(
    brightness: brightness,
    seedColor: const Color(0xff1468bd),
    primary: tone(0xff1066b9, 0xff89beff),
    onPrimary: tone(0xffffffff, 0xff092b50),
    primaryContainer: tone(0xffdbe9f9, 0xff29476a),
    onPrimaryContainer: tone(0xff104982, 0xffe1efff),
    surface: tone(0xffffffff, 0xff242426),
    surfaceTint: Colors.transparent,
    surfaceContainerLow: background,
    surfaceContainer: tone(0xffededee, 0xff303032),
    surfaceContainerHigh: tone(0xffe7e7ea, 0xff36363a),
    surfaceContainerHighest: tone(0xffe0e0e3, 0xff404044),
    onSurface: tone(0xff202124, 0xfff2f2f4),
    onSurfaceVariant: tone(0xff44464b, 0xffd0d0d4),
    outline: tone(0xff83858b, 0xff96969a),
    outlineVariant: tone(0xffdadbde, 0xff404043),
    error: tone(0xffb3261e, 0xffffa89e),
    errorContainer: tone(0xffffefee, 0xff502925),
    onErrorContainer: tone(0xff912018, 0xffffd1cd),
    inverseSurface: tone(0xff292a2e, 0xffeeeef0),
    onInverseSurface: tone(0xffffffff, 0xff202124),
    inversePrimary: tone(0xffaaceff, 0xff145ea7),
  );
  const control = RoundedRectangleBorder(borderRadius: AppRadii.control);
  final input = OutlineInputBorder(
    borderRadius: AppRadii.control,
    borderSide: BorderSide(color: tone(0xffc2c4c8, 0xff5c5c60)),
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
      shape: const RoundedRectangleBorder(borderRadius: AppRadii.card),
      barrierColor: Colors.black38,
      titleTextStyle: TextStyle(
        fontFamily: fonts.first,
        fontFamilyFallback: fonts,
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: colors.onSurface,
      ),
      contentTextStyle: TextStyle(
        fontFamily: fonts.first,
        fontFamilyFallback: fonts,
        fontSize: 14,
        color: colors.onSurfaceVariant,
        height: 1.55,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: colors.surface,
      border: input,
      enabledBorder: input,
      focusedBorder: input.copyWith(
        borderSide: BorderSide(color: colors.primary, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: control,
        minimumSize: const Size(72, 38),
        padding: const EdgeInsets.symmetric(horizontal: 16),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: control,
        minimumSize: const Size(72, 38),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        side: input.borderSide,
        foregroundColor: colors.onSurface,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: control),
    ),
    popupMenuTheme: PopupMenuThemeData(
      elevation: 4,
      position: PopupMenuPosition.under,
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
        width: 26,
        height: 26,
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
              fontSize: 17,
              color: context.colors.onSurface,
              fontWeight: FontWeight.w600,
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
    required this.title,
    required this.child,
    required this.saving,
    required this.onSave,
    required this.saveLabel,
    this.secondaryAction,
    this.error,
    super.key,
  });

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
      padding: const EdgeInsets.fromLTRB(20, 5, 8, 5),
      child: Row(
        children: [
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
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
      child: child,
    );
    final footer = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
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
              OutlinedButton(onPressed: close, child: const Text('取消')),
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
      clipBehavior: Clip.antiAlias,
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
              ColoredBox(
                color: context.colors.surfaceContainerLow,
                child: footer,
              ),
            ],
          );
          return compact ? SingleChildScrollView(child: content) : content;
        },
      ),
    );
  }
}
