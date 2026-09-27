/// The Part Definition Language: how a kind of part — its size, pins,
/// artwork, properties and simulated behaviour — is written down.
///
/// ```dart
/// final result = PdlParser.parse(source, assetDirectory: 'parts/ldr');
/// for (final d in result.diagnostics) print(d);
/// final part = result.definition;
/// ```
///
/// The format is specified in `doc/PDL.md`.
library;

export 'src/behavior_evaluator.dart';
export 'src/expression.dart';
export 'src/geometry.dart';
export 'src/part_definition.dart';
export 'src/pdl_parser.dart';
export 'src/pin.dart';
export 'src/resistance.dart';
export 'src/units.dart';
