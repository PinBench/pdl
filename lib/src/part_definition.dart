import 'package:meta/meta.dart';

import 'expression.dart';
import 'geometry.dart';
import 'pin.dart';
import 'resistance.dart';

/// A part described entirely by data — a `.pdl` file — rather than by a
/// hand-written Dart painter.
///
/// This is how the catalog grows without code. A definition carries everything
/// needed to place, draw, wire and simulate a component: its [visual] (an SVG
/// asset, or vector primitives), its connection [pins], the [properties] a
/// user can edit, the [state] a simulation run keeps, and either declarative
/// [behavior] rules or the name of a Dart [logic] class for parts that need
/// real control flow.
///
/// The split between [properties] and [state] is deliberate and worth getting
/// right when authoring: a **property** persists with the placed component and
/// is edited by the user (an I2C address, a resistance); **state** is recreated
/// from its declared initial value every time a simulation starts (a measured
/// voltage, whether an LED is lit). Putting a runtime value in `PROPERTIES`
/// makes it survive across runs, which is almost never what a part wants.
@immutable
class PartDefinition {
  /// Stable identifier, written explicitly in the file. Used as
  /// `PartModel.definitionId`, so changing it orphans every placed instance in
  /// every saved circuit — treat it as permanent.
  final String id;

  /// Display name, shown in the palette and used as the `.cdl` type token.
  final String name;

  /// One-line description for the palette tooltip.
  final String? description;

  /// Palette grouping, matching `PartCategory` names.
  final String? category;

  final VisualDef visual;
  final List<PinDef> pins;
  final Map<String, PropertyDef> properties;
  final Map<String, StateDef> state;

  /// Declarative rules evaluated every simulation frame, in order.
  final List<BehaviorRule> behavior;

  /// Names a Dart behaviour registered in this package, for parts that cannot
  /// be expressed declaratively. Mutually exclusive with [behavior] in
  /// practice, though nothing forbids both.
  final String? logic;

  final SpiceModelDef? spiceModel;

  const PartDefinition({
    required this.id,
    required this.name,
    required this.visual,
    required this.pins,
    this.description,
    this.category,
    this.properties = const {},
    this.state = const {},
    this.behavior = const [],
    this.logic,
    this.spiceModel,
  });

  /// The pin with [id], or null. Linear because parts have a handful of pins;
  /// a map would cost more to build than it saves.
  PinDef? pin(String id) {
    for (final p in pins) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// The starting values for a simulation run — every declared state id mapped
  /// to its initial value. A fresh map per call, because the simulation mutates
  /// it.
  Map<String, Object?> initialState() => {
    for (final entry in state.entries) entry.key: entry.value.initialValue,
  };

  /// Default values for every declared property, for a freshly placed
  /// component.
  Map<String, Object?> defaultProperties() => {
    for (final entry in properties.entries) entry.key: entry.value.defaultValue,
  };
}

/// How a [PartDefinition] is drawn.
///
/// Either an [svgPath] — the common case for the static parts this format
/// exists to make cheap — or a list of vector [shapes] for artwork that has to
/// react to state. Both may be present: shapes draw over the SVG, which is how
/// a static body gets a lit LED or a moving needle on top.
@immutable
class VisualDef {
  /// Path of an SVG, resolved against the `assetDirectory` the file was
  /// parsed with — for the bundled parts, a Flutter asset key.
  final String? svgPath;

  final List<ShapeDef> shapes;

  /// Footprint in canvas pixels. Authored in millimetres and converted at
  /// parse time, so a part is drawn the size the real object is.
  final double width;
  final double height;

  /// Where the part's origin sits inside that footprint.
  final PdlPoint origin;

  const VisualDef({
    required this.width,
    required this.height,
    this.svgPath,
    this.shapes = const [],
    this.origin = PdlPoint.zero,
  });
}

/// Base class for a vector primitive. [colorExpr] is a PDL expression, so a
/// shape's colour can follow state — that is what makes a declarative LED
/// possible.
@immutable
abstract class ShapeDef {
  /// Optional id, so a `visual.<id>` behaviour rule can address this shape.
  final String? id;
  final PdlExpression? colorExpr;
  final double width;

  const ShapeDef({this.id, this.colorExpr, this.width = 1.0});
}

class LineShapeDef extends ShapeDef {
  final double x1;
  final double y1;
  final double x2;
  final double y2;

  const LineShapeDef({
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    super.id,
    super.colorExpr,
    super.width,
  });
}

class CircleShapeDef extends ShapeDef {
  final double cx;
  final double cy;
  final double radius;
  final bool filled;

  const CircleShapeDef({
    required this.cx,
    required this.cy,
    required this.radius,
    this.filled = false,
    super.id,
    super.colorExpr,
    super.width,
  });
}

class RectShapeDef extends ShapeDef {
  final double x;
  final double y;
  final double w;
  final double h;
  final bool filled;
  final double radius;

  const RectShapeDef({
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    this.filled = false,
    this.radius = 0,
    super.id,
    super.colorExpr,
    super.width,
  });
}

/// A text label drawn on the part — a pin name, a printed value.
class TextShapeDef extends ShapeDef {
  final double x;
  final double y;
  final PdlExpression text;
  final double fontSize;

  const TextShapeDef({
    required this.x,
    required this.y,
    required this.text,
    this.fontSize = 8,
    super.id,
    super.colorExpr,
    super.width,
  });
}

/// What a [BehaviorRule] writes to.
enum PdlTarget {
  /// A declared `STATE` id.
  state,

  /// A SPICE element parameter — `physics.resistance`, `physics.voltage`.
  /// This is how a declarative part participates in the analog solve.
  physics,

  /// A named visual binding the painter reads: `visual.<shape id>` sets that
  /// shape's colour.
  visual,
}

/// One `target = expression` line from the `BEHAVIOR` section.
@immutable
class BehaviorRule {
  final PdlTarget target;
  final String key;
  final PdlExpression expression;

  /// The original text, kept for diagnostics — an expression that produces a
  /// surprising number is much easier to chase with the source beside it.
  final String source;

  const BehaviorRule({
    required this.target,
    required this.key,
    required this.expression,
    required this.source,
  });

  @override
  String toString() => '${target.name}.$key = $source';
}

/// The type of an editable property, which decides its editor widget.
enum PdlPropertyType { number, string, boolean, color, enumeration }

/// A per-instance, user-editable, persisted setting.
@immutable
class PropertyDef {
  final PdlPropertyType type;
  final Object? defaultValue;

  /// Label shown in the properties panel; falls back to the id.
  final String? label;

  /// Display suffix — `Ω`, `V`, `mm`.
  final String? unit;

  /// Allowed values, for [PdlPropertyType.enumeration].
  final List<String> options;

  const PropertyDef({
    required this.type,
    required this.defaultValue,
    this.label,
    this.unit,
    this.options = const [],
  });
}

/// The type of a runtime state variable.
enum PdlStateType { boolean, integer, decimal, string }

/// A value the simulation owns, reset to [initialValue] at the start of every
/// run.
@immutable
class StateDef {
  final PdlStateType type;
  final Object? initialValue;

  /// Whether the properties panel shows this while a simulation runs. Off by
  /// default: most state is internal.
  final bool visible;

  const StateDef({required this.type, required this.initialValue, this.visible = false});
}

/// The SPICE primitive a part maps to in the analog solver.
enum SpiceComponentType {
  resistor,
  diode,
  voltageSource,
  capacitor,
  currentSource,

  /// A three-terminal divider: a fixed track split by a wiper. Two elements
  /// rather than one, which is why it is a type of its own rather than
  /// something a part could assemble.
  potentiometer,

  none,
}

/// How a [PartDefinition] becomes a SPICE element: its [type], the mapping
/// from SPICE node names (`n1`, `n2`) to pin ids, and static [parameters].
///
/// Parameters that need to change during a run are not set here — they come
/// from `physics.*` [BehaviorRule]s, which is what lets an LDR's resistance
/// track a light level.
@immutable
class SpiceModelDef {
  final SpiceComponentType type;
  final Map<String, String> pinMapping;
  final Map<String, double> parameters;

  /// The component property holding this element's value, if the user can edit
  /// it — `Resistance` on a resistor, the wiper position on a pot.
  ///
  /// Read per placed instance at netlist time. Without it a resistor was built
  /// at a hardcoded 220 Ω whatever the properties panel said, so changing one
  /// repainted its colour bands and changed nothing electrical.
  final String? valueProperty;

  /// Used when [valueProperty] is absent or unparseable.
  final double? defaultValue;

  const SpiceModelDef({
    required this.type,
    this.pinMapping = const {},
    this.parameters = const {},
    this.valueProperty,
    this.defaultValue,
  });

  /// This element's value for [properties] — the instance's own setting, then
  /// the static parameter, then [defaultValue].
  ///
  /// Suffixed values (`10k`, `1M`, `4R7`) are read the same way the painter
  /// reads them. They must be: `.cdl` writes a kilohm resistance as `10k` by
  /// design, and the properties panel accepts that spelling, so a plain
  /// [double.tryParse] here rejected every resistor above 999 Ω and silently
  /// fell back to [defaultValue]. The result was a resistor whose colour bands
  /// said 10 kΩ — the painter has always parsed the suffix — while the solver
  /// used 220 Ω, which is invisible until you check the maths on a divider.
  double? valueFor(Map<String, dynamic> properties, String parameterName) {
    final key = valueProperty;
    if (key != null) {
      final raw = properties[key];
      final parsed = raw is num
          ? raw.toDouble()
          : double.tryParse('$raw') ?? parseResistance('$raw');
      if (parsed != null) return parsed;
    }
    return parameters[parameterName] ?? defaultValue;
  }

  static SpiceComponentType typeFromName(String name) => switch (name) {
    'resistor' => SpiceComponentType.resistor,
    'diode' => SpiceComponentType.diode,
    'voltageSource' || 'vsource' => SpiceComponentType.voltageSource,
    'capacitor' => SpiceComponentType.capacitor,
    'currentSource' || 'isource' => SpiceComponentType.currentSource,
    _ => SpiceComponentType.none,
  };
}
