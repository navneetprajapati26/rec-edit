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

// Light theme surfaces, in the landing page's cream family. As in the dark
// theme, the page is the darkest step and cards are the lightest:
// page (sand) < panel (cream) < card (white).
const sand = Color(0xfff1e6d7),
    cream = Color(0xfffbf6ee),
    card = Color(0xffffffff);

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

const appFont = 'Inter';

const radius = BorderRadius.all(Radius.circular(12));
const cardRadius = BorderRadius.all(Radius.circular(16));
const pillRadius = BorderRadius.all(Radius.circular(999));

ThemeData desktopTheme([Brightness brightness = Brightness.dark]) {
  const controlShape = RoundedRectangleBorder(borderRadius: radius);
  const dialogShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(20)),
  );
  final dark = brightness == Brightness.dark;
  final colors = ColorScheme.fromSeed(seedColor: accent, brightness: brightness)
      .copyWith(
        surface: dark ? panel : cream,
        surfaceContainerLowest: dark ? appBackground : sand,
        surfaceContainerLow: dark ? panel : cream,
        surfaceContainer: dark ? secondary : card,
        // A tint for hover, badges and thumbnails on a card or panel.
        surfaceContainerHigh: dark ? elevated : const Color(0xfff0e2d0),
        surfaceContainerHighest: dark ? null : const Color(0xffe6d3bb),
        // Floats above everything: menus, and the selected part of a switcher.
        surfaceBright: dark ? elevated : card,
        primary: accent,
        secondary: accentSecondary,
        secondaryContainer: dark ? accentSoft : const Color(0xffefd5b8),
        onSurface: dark ? textPrimary : const Color(0xff192332),
        onSurfaceVariant: dark ? muted : const Color(0xff526074),
        // Edge of a control (3:1 on every surface), then edge of a card.
        outline: dark ? line : const Color(0xff83786b),
        outlineVariant: dark ? line : const Color(0xffd2c1ab),
        error: dark ? recordRed : const Color(0xffba2334),
      );
  return ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    fontFamily: appFont,
    fontFamilyFallback: const [
      '.AppleSystemUIFont',
      'SF Pro Display',
      'SF Pro Text',
      'Inter',
      'Roboto',
      'sans-serif',
    ],
    scaffoldBackgroundColor: colors.surfaceContainerLowest,
    canvasColor: colors.surface,
    visualDensity: VisualDensity.standard,
    textTheme: TextTheme(
      headlineSmall: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        color: colors.onSurface,
      ),
      titleLarge: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        color: colors.onSurface,
      ),
      titleMedium: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: colors.onSurface,
      ),
      bodyLarge: TextStyle(fontSize: 14, color: colors.onSurface),
      bodyMedium: TextStyle(fontSize: 13, color: colors.onSurface),
      bodySmall: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
      labelLarge: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.1,
      ),
    ),
    dividerColor: colors.outlineVariant,
    dividerTheme: DividerThemeData(
      color: colors.outlineVariant,
      space: 1,
      thickness: 1,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: colors.surface,
      foregroundColor: colors.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      color: colors.surfaceContainer,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: cardRadius,
        side: BorderSide(color: colors.outlineVariant, width: 1),
      ),
    ),
    listTileTheme: ListTileThemeData(
      dense: false,
      minTileHeight: 46,
      horizontalTitleGap: 12,
      contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      iconColor: colors.onSurfaceVariant,
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    dialogTheme: DialogThemeData(
      shape: dialogShape,
      // Cards and fields in a light dialog need a panel to stand out from.
      backgroundColor: dark ? colors.surfaceContainer : colors.surface,
      surfaceTintColor: Colors.transparent,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      showDragHandle: true,
      dragHandleColor: colors.outline,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surface,
      indicatorColor: colors.secondaryContainer,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontFamily: appFont,
          fontSize: 11,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w600
              : FontWeight.w500,
          color: states.contains(WidgetState.selected)
              ? accent
              : colors.onSurfaceVariant,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 22,
          color: states.contains(WidgetState.selected)
              ? accent
              : colors.onSurfaceVariant,
        ),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: colors.surface,
      indicatorColor: colors.secondaryContainer,
      selectedIconTheme: IconThemeData(color: accent),
      unselectedIconTheme: IconThemeData(color: colors.onSurfaceVariant),
      selectedLabelTextStyle: TextStyle(
        fontFamily: appFont,
        color: accent,
        fontSize: 12,
      ),
      unselectedLabelTextStyle: TextStyle(
        fontFamily: appFont,
        color: colors.onSurfaceVariant,
        fontSize: 12,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(38, 38),
        padding: const EdgeInsets.all(8),
        shape: controlShape,
        foregroundColor: colors.onSurface,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: controlShape,
        foregroundColor: colors.onSurface,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        minimumSize: const Size(36, 36),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: controlShape,
        foregroundColor: colors.onSurface,
        side: BorderSide(color: colors.outline, width: 1),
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
    chipTheme: ChipThemeData(
      backgroundColor: colors.surfaceContainer,
      selectedColor: colors.secondaryContainer,
      side: BorderSide(color: colors.outlineVariant),
      shape: StadiumBorder(),
      labelStyle: TextStyle(fontSize: 12, color: colors.onSurface),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      isDense: true,
      fillColor: colors.surfaceContainer,
      hintStyle: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
      labelStyle: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: colors.outline, width: 1),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: colors.outline, width: 1),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: const BorderSide(color: accent, width: 1.5),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: colors.surfaceBright,
      contentTextStyle: TextStyle(
        fontFamily: appFont,
        color: colors.onSurface,
        fontSize: 13,
      ),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    hoverColor: colors.surfaceContainerHigh.withValues(alpha: 0.7),
    disabledColor: const Color(0xff525f7a),
    popupMenuTheme: PopupMenuThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: colors.outlineVariant),
      ),
      color: colors.surfaceBright,
      surfaceTintColor: Colors.transparent,
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 350),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.outlineVariant),
      ),
      textStyle: TextStyle(
        fontFamily: appFont,
        color: colors.onSurface,
        fontSize: 12,
      ),
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 4,
      activeTrackColor: accent,
      inactiveTrackColor: dark
          ? colors.surfaceContainerHigh
          : colors.outlineVariant,
      thumbColor: dark ? Colors.white : accent,
      overlayColor: Color(0x335b8cff),
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.white
            : colors.onSurfaceVariant,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? accent
            : colors.surfaceContainerHigh,
      ),
      trackOutlineColor: WidgetStateProperty.all(colors.outline),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      collapsedShape: RoundedRectangleBorder(borderRadius: cardRadius),
      shape: RoundedRectangleBorder(borderRadius: cardRadius),
      collapsedBackgroundColor: colors.surfaceContainer,
      backgroundColor: colors.surfaceContainer,
      iconColor: colors.onSurfaceVariant,
      collapsedIconColor: colors.onSurfaceVariant,
      tilePadding: EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      childrenPadding: EdgeInsets.fromLTRB(14, 0, 14, 14),
    ),
  );
}

extension SurfaceRoles on ColorScheme {
  /// Fill of a small label over a thumbnail or clip.
  Color get mediaBadge =>
      brightness == Brightness.dark ? surfaceContainerLowest : surfaceBright;

  /// [color] for text and icons: in light, darkened until it reads at 4.5:1 on
  /// the page, panels, cards and tints. Bright green and yellow need this.
  Color legible(Color color) {
    if (brightness == Brightness.dark) return color;
    final behind = surfaceContainerHigh.computeLuminance() + 0.05;
    var hsl = HSLColor.fromColor(color);
    while (behind / (hsl.toColor().computeLuminance() + 0.05) < 4.5 &&
        hsl.lightness > 0) {
      hsl = hsl.withLightness((hsl.lightness - 0.01).clamp(0, 1));
    }
    return hsl.toColor();
  }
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
    this.color,
    this.borderColor,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: color ?? Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: cardRadius,
      border: Border.all(
        color: borderColor ?? Theme.of(context).colorScheme.outlineVariant,
      ),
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
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = scheme.legible(color);
    final fill = color.withValues(alpha: 0.14);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        // Opaque in light, so the label reads the same on any surface.
        color: scheme.brightness == Brightness.dark
            ? fill
            : Color.alphaBlend(fill, scheme.surfaceBright),
        borderRadius: pillRadius,
        border: Border.all(color: color.withValues(alpha: 0.38)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: text),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: text,
            ),
          ),
        ],
      ),
    );
  }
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
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              overflow: TextOverflow.ellipsis,
              style: panelTitle.copyWith(
                color: Theme.of(context).colorScheme.onSurface,
              ),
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
        color: Theme.of(context).colorScheme.surfaceContainerLowest,
        child: Center(
          child: Container(
            width: vertical ? 32 : 2,
            height: vertical ? 2 : 32,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.outlineVariant,
              borderRadius: pillRadius,
            ),
          ),
        ),
      ),
    ),
  );
}
