import 'package:meta/meta.dart';

/// A point in a part's own coordinate space, in canvas pixels (see
/// `PdlUnits`).
///
/// A plain value rather than a UI toolkit's offset type, so the format can be
/// read by anything that runs Dart — an editor extension, a linter, a
/// command-line validator — without a renderer.
@immutable
class PdlPoint {
  final double x;
  final double y;

  const PdlPoint(this.x, this.y);

  static const zero = PdlPoint(0, 0);

  @override
  bool operator ==(Object other) => other is PdlPoint && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'PdlPoint($x, $y)';
}

/// A colour as a 32-bit ARGB value (`0xAARRGGBB`), the way a `.pdl` file
/// writes it (`#RRGGBB` or `#AARRGGBB`).
@immutable
class PdlColor {
  /// `0xAARRGGBB`.
  final int value;

  const PdlColor(this.value);

  int get alpha => (value >> 24) & 0xFF;
  int get red => (value >> 16) & 0xFF;
  int get green => (value >> 8) & 0xFF;
  int get blue => value & 0xFF;

  /// Channels as fractions, for callers that think in 0–1.
  double get a => alpha / 255;
  double get r => red / 255;
  double get g => green / 255;
  double get b => blue / 255;

  /// Linear interpolation per channel, [t] clamped to 0–1.
  factory PdlColor.lerp(PdlColor from, PdlColor to, double t) {
    final k = t.clamp(0.0, 1.0);
    int channel(int a, int b) => (a + (b - a) * k).round().clamp(0, 255);
    return PdlColor(
      channel(from.alpha, to.alpha) << 24 |
          channel(from.red, to.red) << 16 |
          channel(from.green, to.green) << 8 |
          channel(from.blue, to.blue),
    );
  }

  @override
  bool operator ==(Object other) => other is PdlColor && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'PdlColor(0x${value.toRadixString(16).padLeft(8, '0')})';
}
