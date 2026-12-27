import 'package:material_ui/material_ui.dart';

// RECedit modern dark creator studio palette (Screen Studio / Loom / Linear inspired)
const appBackground = Color(0xff191919),
    panel = Color(0xff212123),
    secondary = Color(0xff232323),
    elevated = Color(0xff2a2d33),
    line = Color(0xff252f45),
    accent = Color(0xff2654ed),
    accentSecondary = Color(0xff8b5cf6),
    accentSoft = Color(0xff1b2847),
    muted = Color(0xff8b98b1),
    textPrimary = Color(0xfff1f5f9),
    success = Color(0xff34d399),
    recordRed = Color(0xffff4757),
    warn = Color(0xfffbbf24);

const timeStyle = TextStyle(
  fontFamily: 'Menlo',
  fontFamilyFallback: ['SF Mono', 'Roboto Mono', 'monospace'],
  fontSize: 11,
  color: accent,
  fontWeight: FontWeight.w500,
  fontFeatures: [FontFeature.tabularFigures()],
);

const panelTitle = TextStyle(
  fontSize: 12,
  fontWeight: FontWeight.w600,
  letterSpacing: 0.25,
  color: textPrimary,
);

const radius = BorderRadius.all(Radius.circular(12));
const cardRadius = BorderRadius.all(Radius.circular(16));
const pillRadius = BorderRadius.all(Radius.circular(999));

ThemeData desktopTheme() {
  const controlShape = RoundedRectangleBorder(borderRadius: radius);
  const dialogShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(20)),
  );
  final colors = ColorScheme.fromSeed(
    seedColor: accent,
    brightness: Brightness.dark,
  ).copyWith(
    surface: panel,
    surfaceContainerLowest: appBackground,
    surfaceContainerLow: panel,
    surfaceContainer: secondary,
    surfaceContainerHigh: elevated,
    primary: accent,
    secondary: accentSecondary,
    onSurface: textPrimary,
    onSurfaceVariant: muted,
    outline: line,
    outlineVariant: line,
    error: recordRed,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    fontFamilyFallback: const [
      '.AppleSystemUIFont',
      'SF Pro Display',
      'SF Pro Text',
      'Inter',
      'Roboto',
      'sans-serif',
    ],
    scaffoldBackgroundColor: appBackground,
    canvasColor: panel,
    visualDensity: VisualDensity.standard,
    textTheme: const TextTheme(
      headlineSmall: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        color: textPrimary,
      ),
      titleLarge: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        color: textPrimary,
      ),
      titleMedium: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: textPrimary,
      ),
      bodyLarge: TextStyle(fontSize: 14, color: textPrimary),
      bodyMedium: TextStyle(fontSize: 13, color: textPrimary),
      bodySmall: TextStyle(fontSize: 12, color: muted),
      labelLarge: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.1,
      ),
    ),
    dividerColor: line,
    dividerTheme: const DividerThemeData(color: line, space: 1, thickness: 1),
    appBarTheme: const AppBarTheme(
      backgroundColor: panel,
      foregroundColor: textPrimary,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
    ),
    cardTheme: const CardThemeData(
      color: secondary,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: cardRadius,
        side: BorderSide(color: line, width: 1),
      ),
    ),
    listTileTheme: const ListTileThemeData(
      dense: false,
      minTileHeight: 46,
      horizontalTitleGap: 12,
      contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      iconColor: muted,
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    dialogTheme: const DialogThemeData(
      shape: dialogShape,
      backgroundColor: secondary,
      surfaceTintColor: Colors.transparent,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: panel,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      showDragHandle: true,
      dragHandleColor: line,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: panel,
      indicatorColor: accentSoft,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 11,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w600
              : FontWeight.w500,
          color: states.contains(WidgetState.selected) ? accent : muted,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 22,
          color: states.contains(WidgetState.selected) ? accent : muted,
        ),
      ),
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: panel,
      indicatorColor: accentSoft,
      selectedIconTheme: IconThemeData(color: accent),
      unselectedIconTheme: IconThemeData(color: muted),
      selectedLabelTextStyle: TextStyle(color: accent, fontSize: 12),
      unselectedLabelTextStyle: TextStyle(color: muted, fontSize: 12),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(38, 38),
        padding: const EdgeInsets.all(8),
        shape: controlShape,
        foregroundColor: textPrimary,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: controlShape,
        foregroundColor: textPrimary,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        minimumSize: const Size(36, 36),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: controlShape,
        foregroundColor: textPrimary,
        side: const BorderSide(color: line, width: 1),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        minimumSize: const Size(44, 40),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: controlShape,
        backgroundColor: accent,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        minimumSize: const Size(48, 40),
      ),
    ),
    chipTheme: const ChipThemeData(
      backgroundColor: secondary,
      selectedColor: accentSoft,
      side: BorderSide(color: line),
      shape: StadiumBorder(),
      labelStyle: TextStyle(fontSize: 12, color: textPrimary),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      isDense: true,
      fillColor: secondary,
      hintStyle: const TextStyle(color: muted, fontSize: 13),
      labelStyle: const TextStyle(color: muted, fontSize: 12),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: radius,
        borderSide: const BorderSide(color: line, width: 1),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: const BorderSide(color: line, width: 1),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: const BorderSide(color: accent, width: 1.5),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: elevated,
      contentTextStyle: TextStyle(color: textPrimary, fontSize: 13),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    hoverColor: elevated.withValues(alpha: 0.7),
    disabledColor: const Color(0xff525f7a),
    popupMenuTheme: PopupMenuThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: const BorderSide(color: line),
      ),
      color: elevated,
      surfaceTintColor: Colors.transparent,
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 350),
      decoration: BoxDecoration(
        color: elevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: line),
      ),
      textStyle: const TextStyle(color: textPrimary, fontSize: 12),
    ),
    sliderTheme: const SliderThemeData(
      trackHeight: 4,
      activeTrackColor: accent,
      inactiveTrackColor: elevated,
      thumbColor: Colors.white,
      overlayColor: Color(0x335b8cff),
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? Colors.white : muted,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? accent : elevated,
      ),
      trackOutlineColor: WidgetStateProperty.all(line),
    ),
    expansionTileTheme: const ExpansionTileThemeData(
      collapsedShape: RoundedRectangleBorder(borderRadius: cardRadius),
      shape: RoundedRectangleBorder(borderRadius: cardRadius),
      collapsedBackgroundColor: secondary,
      backgroundColor: secondary,
      iconColor: muted,
      collapsedIconColor: muted,
      tilePadding: EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      childrenPadding: EdgeInsets.fromLTRB(14, 0, 14, 14),
    ),
  );
}

/// RECedit logo for the surrounding theme.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 32});
  final double size;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Image.asset(
      dark ? 'assets/logo/recedit_dark.png' : 'assets/logo/recedit_light.png',
      width: size * 1.98625,
      height: size,
      fit: BoxFit.contain,
      semanticLabel: 'RECedit',
    );
  }
}

/// Modern rounded container card used across settings, studio, and editor.
class ModernCard extends StatelessWidget {
  const ModernCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.color = secondary,
    this.borderColor = line,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color color;
  final Color borderColor;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: color,
      borderRadius: cardRadius,
      border: Border.all(color: borderColor),
    ),
    child: child,
  );
}

/// Compact pill status badge (e.g., Granted, Live, Saved, Ready).
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });
  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: pillRadius,
      border: Border.all(color: color.withValues(alpha: 0.38)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 5),
        ],
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    ),
  );
}

class PanelBar extends StatelessWidget {
  const PanelBar(
    this.title, {
    super.key,
    this.actions = const [],
    this.maximize,
  });
  final String title;
  final List<Widget> actions;
  final VoidCallback? maximize;
  @override
  Widget build(BuildContext context) => GestureDetector(
    onDoubleTap: maximize,
    child: Container(
      height: 40,
      padding: const EdgeInsets.only(left: 14, right: 6),
      decoration: const BoxDecoration(
        color: panel,
        border: Border(bottom: BorderSide(color: line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              overflow: TextOverflow.ellipsis,
              style: panelTitle,
            ),
          ),
          ...actions,
          if (maximize != null)
            IconButton(
              tooltip: 'Maximize or restore panel',
              onPressed: maximize,
              icon: const Icon(Icons.open_in_full_rounded, size: 15),
            ),
        ],
      ),
    ),
  );
}

class Splitter extends StatelessWidget {
  const Splitter(this.change, this.end, {super.key, this.vertical = false});
  final ValueChanged<double> change;
  final VoidCallback end;
  final bool vertical;
  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: vertical
        ? SystemMouseCursors.resizeUpDown
        : SystemMouseCursors.resizeLeftRight,
    child: GestureDetector(
      onPanUpdate: (d) => change(vertical ? d.delta.dy : d.delta.dx),
      onPanEnd: (_) => end(),
      child: Container(
        width: vertical ? null : 8,
        height: vertical ? 8 : null,
        color: appBackground,
        child: Center(
          child: Container(
            width: vertical ? 32 : 2,
            height: vertical ? 2 : 32,
            decoration: BoxDecoration(
              color: line,
              borderRadius: pillRadius,
            ),
          ),
        ),
      ),
    ),
  );
}
