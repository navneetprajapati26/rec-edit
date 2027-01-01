import 'package:pigeon/pigeon.dart';

class FrameSample {
  FrameSample({
    required this.image,
    required this.actualMs,
    required this.width,
    required this.height,
    required this.change,
  });
  Uint8List image;
  int actualMs;
  int width;
  int height;
  double change;
}
