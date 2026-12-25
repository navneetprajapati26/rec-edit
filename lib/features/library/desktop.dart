import 'package:material_ui/material_ui.dart';

const appBackground = Color(0xff181818),
    panel = Color(0xff232323),
    secondary = Color(0xff282828),
    elevated = Color(0xff303030),
    line = Color(0xff3c3c3c),
    accent = Color(0xff74b4ff),
    muted = Color(0xffababab),
    success = Color(0xff56b870),
    recordRed = Color(0xfff04444),
    warn = Color(0xffe7a544);
const timeStyle = TextStyle(
  fontFamily: 'Menlo',
  fontSize: 11,
  color: accent,
  fontFeatures: [FontFeature.tabularFigures()],
);
const panelTitle = TextStyle(
  fontSize: 12,
  fontWeight: FontWeight.w600,
  letterSpacing: .3,
);
const radius = BorderRadius.all(Radius.circular(4));
ThemeData desktopTheme() {
  const shape = RoundedRectangleBorder(borderRadius: radius);
  final colors =
      ColorScheme.fromSeed(
        seedColor: accent,
        brightness: Brightness.dark,
      ).copyWith(
        surface: panel,
        primary: accent,
        onSurface: const Color(0xffe5e5e5),
      );
  return ThemeData(
    colorScheme: colors,
    fontFamily: '.AppleSystemUIFont',
    scaffoldBackgroundColor: appBackground,
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    textTheme: const TextTheme(
      bodyMedium: TextStyle(fontSize: 12),
      bodyLarge: TextStyle(fontSize: 13),
      titleMedium: TextStyle(fontSize: 13),
      titleLarge: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      labelLarge: TextStyle(fontSize: 12),
    ),
    dividerColor: line,
    dividerTheme: const DividerThemeData(color: line, space: 1),
    listTileTheme: const ListTileThemeData(
      dense: true,
      minTileHeight: 36,
      horizontalTitleGap: 8,
      contentPadding: EdgeInsets.symmetric(horizontal: 10),
      iconColor: muted,
    ),
    dialogTheme: const DialogThemeData(
      shape: shape,
      backgroundColor: secondary,
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(32, 32),
        padding: const EdgeInsets.all(6),
        shape: shape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: shape,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        minimumSize: const Size(32, 32),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(shape: shape),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: shape,
        backgroundColor: const Color(0xff2867b0),
        foregroundColor: Colors.white,
        minimumSize: const Size(48, 36),
      ),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      isDense: true,
      fillColor: Color(0xff191919),
      contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: accent),
      ),
    ),
    hoverColor: const Color(0xff383838),
    disabledColor: const Color(0xff818181),
    popupMenuTheme: const PopupMenuThemeData(shape: shape, color: elevated),
    tooltipTheme: const TooltipThemeData(
      waitDuration: Duration(milliseconds: 400),
    ),
    sliderTheme: const SliderThemeData(
      trackHeight: 3,
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 5),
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
      height: 34,
      padding: const EdgeInsets.only(left: 10, right: 4),
      decoration: const BoxDecoration(
        color: secondary,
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
              icon: const Icon(Icons.open_in_full, size: 14),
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
        width: vertical ? null : 6,
        height: vertical ? 6 : null,
        color: appBackground,
      ),
    ),
  );
}
