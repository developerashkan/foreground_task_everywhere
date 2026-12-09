import 'dart:ui';

extension ColorExtension on Color {
  String get toRgbString => '${_c(r)},${_c(g)},${_c(b)}';
}

int _c(double v) => (v * 255.0).round().clamp(0, 255);
