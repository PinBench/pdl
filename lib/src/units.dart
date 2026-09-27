/// The coordinate system a `.pdl` file is written in.
///
/// Lengths in a part definition are canvas pixels, and the canvas has a
/// physical scale baked in: connection points (breadboard holes, component
/// legs, Arduino pins) sit on a lattice whose [pitch] is one breadboard hole,
/// and a hole pitch is 0.1" = [holePitchMm]. So [pitch] px ≡ 2.54 mm, which
/// fixes [pxPerMm] — and lets an author write `12mm` and get a part drawn the
/// size the real object is.
///
/// These are the format's constants, not a renderer's: a tool that validates
/// or previews `.pdl` needs exactly these numbers to agree with the app on
/// where a pin is. The app's grid is built on them rather than the other way
/// round.
abstract final class PdlUnits {
  /// One grid cell.
  static const cellSize = 8.0;

  /// The offset of a connection point inside its cell. Every pin is
  /// ≡ [cellCenter] mod [pitch] in the part's own geometry.
  static const cellCenter = cellSize / 2;

  /// The distance between two connection points: one breadboard hole.
  static const pitch = cellSize * 2;

  /// Breadboard / DIP hole pitch: 0.1".
  static const holePitchMm = 2.54;

  /// Canvas pixels per millimetre (16 px per 2.54 mm ≈ 6.3 px/mm).
  static const pxPerMm = pitch / holePitchMm;

  /// [millimetres] in canvas pixels.
  static double mm(double millimetres) => millimetres * pxPerMm;

  /// Canvas pixels back to millimetres.
  static double toMm(double pixels) => pixels / pxPerMm;

  /// [value] moved to the nearest point of the connection lattice.
  static double snapToLattice(double value) =>
      ((value - cellCenter) / pitch).round() * pitch + cellCenter;
}
