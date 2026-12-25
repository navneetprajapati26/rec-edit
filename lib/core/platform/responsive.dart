import 'package:material_ui/material_ui.dart';

/// Responsive width classifications matching FrameCast Phase 8B breakpoints.
enum ScreenClass {
  /// Below 600 logical pixels (phones, narrow split-screen).
  compact,

  /// 600–899 logical pixels (small tablets, large foldables, narrow browsers).
  medium,

  /// 900–1199 logical pixels (tablets in landscape, compact laptop windows).
  expanded,

  /// 1200–1599 logical pixels (standard desktop / MacBook displays).
  desktop,

  /// 1600 logical pixels and above (large desktop monitors).
  largeDesktop,
}

class ResponsiveMetrics {
  const ResponsiveMetrics({
    required this.size,
    required this.screenClass,
    required this.isLandscape,
    required this.isTouchPreferred,
  });

  final Size size;
  final ScreenClass screenClass;
  final bool isLandscape;
  final bool isTouchPreferred;

  static ScreenClass classify(double width) {
    if (width < 600) return ScreenClass.compact;
    if (width < 900) return ScreenClass.medium;
    if (width < 1200) return ScreenClass.expanded;
    if (width < 1600) return ScreenClass.desktop;
    return ScreenClass.largeDesktop;
  }

  static ResponsiveMetrics of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final screenClass = classify(size.width);
    final platform = Theme.of(context).platform;
    final touch =
        platform == TargetPlatform.android ||
        platform == TargetPlatform.iOS ||
        screenClass == ScreenClass.compact;
    return ResponsiveMetrics(
      size: size,
      screenClass: screenClass,
      isLandscape: size.width >= size.height,
      isTouchPreferred: touch,
    );
  }

  static ResponsiveMetrics fromConstraints(
    BoxConstraints constraints, {
    bool isTouchPreferred = false,
  }) {
    final width = constraints.maxWidth.isFinite ? constraints.maxWidth : 1280.0;
    final height = constraints.maxHeight.isFinite
        ? constraints.maxHeight
        : 720.0;
    return ResponsiveMetrics(
      size: Size(width, height),
      screenClass: classify(width),
      isLandscape: width >= height,
      isTouchPreferred: isTouchPreferred || width < 600,
    );
  }

  bool get isCompact => screenClass == ScreenClass.compact;
  bool get isTablet =>
      screenClass == ScreenClass.medium || screenClass == ScreenClass.expanded;
  bool get isDesktop =>
      screenClass == ScreenClass.desktop ||
      screenClass == ScreenClass.largeDesktop;
  bool get isLargeDesktop => screenClass == ScreenClass.largeDesktop;

  double get minTouchTarget => isCompact ? 48.0 : (isTablet ? 44.0 : 32.0);
  double get pagePadding => isCompact ? 12.0 : (isTablet ? 18.0 : 26.0);
  int get gridColumns {
    if (size.width < 520) return 1;
    if (size.width < 900) return 2;
    if (size.width < 1300) return 3;
    return 4;
  }
}

/// Convenience widget building compact, tablet, or desktop layouts from constraints.
class ResponsiveBuilder extends StatelessWidget {
  const ResponsiveBuilder({
    super.key,
    required this.desktop,
    this.tablet,
    this.compact,
  });

  final Widget Function(BuildContext context, ResponsiveMetrics metrics) desktop;
  final Widget Function(BuildContext context, ResponsiveMetrics metrics)? tablet;
  final Widget Function(BuildContext context, ResponsiveMetrics metrics)? compact;

  @override
  Widget build(BuildContext context) {
    final media = ResponsiveMetrics.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final metrics = ResponsiveMetrics.fromConstraints(
          constraints,
          isTouchPreferred: media.isTouchPreferred,
        );
        if (metrics.isCompact && compact != null) {
          return compact!(context, metrics);
        }
        if (metrics.isTablet && tablet != null) {
          return tablet!(context, metrics);
        }
        return desktop(context, metrics);
      },
    );
  }
}
