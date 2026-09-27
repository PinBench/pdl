import 'package:meta/meta.dart';

import 'geometry.dart';

/// What a pin does electrically.
///
/// Informational for the netlist — which treats every pin as a connection
/// point — but it drives what a `.pdl` part's pins mean to an author, and it
/// is what a future DRC ("you shorted power to ground") would read.
enum PortType {
  input,
  output,
  biDirectional,

  /// A terminal of a two-terminal part with no polarity of its own: a
  /// resistor's ends, a switch's contacts.
  passive,

  /// A supply rail input — VCC, 3V3, 5V.
  power,

  /// A ground reference.
  ground;

  /// The type a `.pdl` pin line names (`in`, `power`, `gnd`, …).
  /// Anything unrecognised is [biDirectional].
  static PortType fromName(String name) => switch (name) {
    'input' || 'in' => PortType.input,
    'output' || 'out' => PortType.output,
    'passive' => PortType.passive,
    'power' || 'vcc' => PortType.power,
    'ground' || 'gnd' => PortType.ground,
    _ => PortType.biDirectional,
  };
}

/// One line of a `.pdl` `PINS` section: a connection point on the part,
/// in the part's own coordinate space.
@immutable
class PinDef {
  final String id;

  /// The label shown for the pin — the id unless the file gives one.
  final String name;

  /// Position relative to the part's origin (top-left), before any rotation
  /// or flip of a placed instance.
  final PdlPoint position;

  final PortType type;

  const PinDef({
    required this.id,
    required this.name,
    required this.position,
    this.type = PortType.biDirectional,
  });

  @override
  String toString() => 'PinDef($id at ${position.x}, ${position.y})';
}
