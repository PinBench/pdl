import 'package:meta/meta.dart';

import 'expression.dart';
import 'geometry.dart';
import 'pin.dart';
import 'resistance.dart';

/// A part described by data — a `.pdl` file — rather than as a built-in part
/// in Dart.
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
class const PartDefinition({
  /// Stable identifier, written explicitly in the file. Used as
  /// `PartModel.definitionId`, so changing it orphans every placed instance in
  /// every saved circuit — treat it as permanent.
  required final String id,

  /// Display name, shown in the palette and used as the `.cdl` type token.
  required final String name,
  required final VisualDef visual,
  required final List<PinDef> pins,

  /// One-line description for the palette tooltip.
  final String? description,

  /// Palette grouping, matching `PartCategory` names.
  final String? category,

  /// Other names the part goes by — `Photoresistor` for an `LDR`. The palette
  /// search matches them, and so does a `.cdl` type token, which is what keeps
  /// a file written under a part's old name loading after a rename. The part
  /// is always written under [name].
  final List<String> aliases = const [],
  final Map<String, PropertyDef> properties = const {},
  final Map<String, StateDef> state = const {},

  /// Declarative rules evaluated every simulation frame, in order.
  final List<BehaviorRule> behavior = const [],

  /// Names a Dart behaviour registered in this package, for parts that cannot
  /// be expressed declaratively. Mutually exclusive with [behavior] in
  /// practice, though nothing forbids both.
  final String? logic,
  final SpiceModelDef? spiceModel,

  /// Which configuration of a part this is, when its `.pdl` describes one
  /// part in several — a transistor that is NPN, PNP or a MOSFET depending on
  /// its `type`. Null for a part with one configuration.
  final PartConfiguration? configuration,
}) {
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
/// The body comes from an [svgPath] — the common case for the static parts this
/// format exists to make cheap — or from a [painter], a Dart painter the app
/// registers under that name. Vector [shapes] draw over either, for artwork
/// that has to react to state: that is how a static body gets a lit LED or a
/// moving needle on top. A part may also be shapes alone.
@immutable
class const VisualDef({
  /// Footprint in canvas pixels. Authored in millimetres and converted at
  /// parse time, so a part is drawn the size the real object is.
  required final double width,
  required final double height,

  /// Path of an SVG, resolved against the `assetDirectory` the file was
  /// parsed with — for the bundled parts, a Flutter asset key.
  final String? svgPath,

  /// Names a painter registered in the app that draws the body instead of an
  /// SVG — vector paths generated from a design tool, say. Only the drawing
  /// is Dart; pins, properties and behaviour stay in the `.pdl`.
  final String? painter,
  final List<ShapeDef> shapes = const [],

  /// Where the part's origin sits inside that footprint.
  final PdlPoint origin = PdlPoint.zero,
});

/// Base class for a vector primitive. [colorExpr] is a PDL expression, so a
/// shape's colour can follow state — that is what makes a declarative LED
/// possible.
@immutable
abstract class const ShapeDef({
  /// Optional id, so a `visual.<id>` behaviour rule can address this shape.
  final String? id,
  final PdlExpression? colorExpr,
  final double width = 1.0,
});

class const LineShapeDef({
  required final double x1,
  required final double y1,
  required final double x2,
  required final double y2,
  super.id,
  super.colorExpr,
  super.width,
}) extends ShapeDef;

class const CircleShapeDef({
  required final double cx,
  required final double cy,
  required final double radius,
  final bool filled = false,
  super.id,
  super.colorExpr,
  super.width,
}) extends ShapeDef;

class const RectShapeDef({
  required final double x,
  required final double y,
  required final double w,
  required final double h,
  final bool filled = false,
  final double radius = 0,
  super.id,
  super.colorExpr,
  super.width,
}) extends ShapeDef;

/// A text label drawn on the part — a pin name, a printed value.
class const TextShapeDef({
  required final double x,
  required final double y,
  required final PdlExpression text,
  final double fontSize = 8,
  super.id,
  super.colorExpr,
  super.width,
}) extends ShapeDef;

/// What a [BehaviorRule] writes to.
enum PdlTarget() {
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
class const BehaviorRule({
  required final PdlTarget target,
  required final String key,
  required final PdlExpression expression,

  /// The original text, kept for diagnostics — an expression that produces a
  /// surprising number is much easier to chase with the source beside it.
  required final String source,
}) {
  @override
  String toString() => '${target.name}.$key = $source';
}

/// One configuration of a part whose `.pdl` describes several, chosen by a
/// property: the transistor whose `type` is `NPN`, say.
///
/// Every configuration is a complete [PartDefinition] with an ID of its own,
/// which is what a placed part saves; they share the part's [family] ID, and
/// differ in [value] — the option of the [property] each answers to.
@immutable
class const PartConfiguration({
  /// The part's own ID, shared by all its configurations.
  required final String family,

  /// The enum property that picks a configuration.
  required final String property,

  /// The option of [property] this configuration is.
  required final String value,

  /// Whether this is the configuration a freshly placed part starts as: the
  /// one for [property]'s default.
  required final bool isDefault,
});

/// The type of an editable property, which decides its editor widget.
enum PdlPropertyType() {
  number,
  string,
  boolean,
  color,
  enumeration,
}

/// A per-instance, user-editable, persisted setting.
@immutable
class const PropertyDef({
  required final PdlPropertyType type,
  required final Object? defaultValue,

  /// Label shown in the properties panel; falls back to the id.
  final String? label,

  /// Display suffix — `Ω`, `V`, `mm`.
  final String? unit,

  /// Allowed values, for [PdlPropertyType.enumeration].
  final List<String> options = const [],
});

/// The type of a runtime state variable.
enum PdlStateType() {
  boolean,
  integer,
  decimal,
  string,
}

/// A value the simulation owns, reset to [initialValue] at the start of every
/// run.
@immutable
class const StateDef({
  required final PdlStateType type,
  required final Object? initialValue,

  /// Whether the properties panel shows this while a simulation runs. Off by
  /// default: most state is internal.
  final bool visible = false,
});

/// The SPICE primitive a part maps to in the analog solver.
enum SpiceComponentType() {
  resistor,
  diode,
  voltageSource,
  capacitor,
  currentSource,

  /// A three-terminal divider: a fixed track split by a wiper. Two elements
  /// rather than one, which is why it is a type of its own rather than
  /// something a part could assemble.
  potentiometer,

  /// Bipolar transistors, mapped `c`, `b`, `e`. Numeric `PHYSICS` parameters
  /// are SPICE model parameters (`bf = 300`) over the engine's defaults.
  npn,
  pnp,

  /// Darlington pairs — two bipolar transistors, the first driving the
  /// second's base, with the TIP120's internal base-emitter resistors (`r1`
  /// across the driver, `r2` across the output). Mapped `c`, `b`, `e`.
  npnDarlington,
  pnpDarlington,

  /// A common-cathode RGB LED: three diodes, anodes mapped `r`, `g`, `b` and
  /// their shared cathode `k`, each measured like a single LED so a logic can
  /// read the current through every colour at its pin.
  rgbLed,

  /// A single-pole double-throw switch: the common `c` connected to `a` or to
  /// `b`. Two resistors, closed and open, swapped by one alterable value,
  /// `position` — 0 for `a`, 1 for `b` — so a `physics.position` rule throws
  /// it mid-run.
  spdt,

  /// Any number of LEDs sharing a cathode — a 7-segment display, a bar graph.
  /// Every mapped role but `k` is a die from that pin to the cathode `k`,
  /// measured like a single LED; any other role starting `k` (`k2`) is a
  /// second cathode pin, tied to the first. Numeric `is` and `n` set the
  /// dies' model; without them they drop about 2 V, as red ones do.
  ledArray,

  /// Enhancement MOSFETs, mapped `d`, `g`, `s`, the body tied to the source.
  /// Numeric parameters are level-1 SPICE model parameters (`vto`, `kp`).
  nmos,
  pmos,

  none,
}

/// How a [PartDefinition] becomes a SPICE element: its [type], the mapping
/// from SPICE node names (`n1`, `n2`) to pin ids, and static [parameters].
///
/// Parameters that need to change during a run are not set here — they come
/// from `physics.*` [BehaviorRule]s, which is what lets an LDR's resistance
/// track a light level.
@immutable
class const SpiceModelDef({
  required final SpiceComponentType type,
  final Map<String, String> pinMapping = const {},
  final Map<String, double> parameters = const {},

  /// The component property holding this element's value, if the user can edit
  /// it — `Resistance` on a resistor, the wiper position on a pot.
  ///
  /// Read per placed instance at netlist time. Without it a resistor was built
  /// at a hardcoded 220 Ω whatever the properties panel said, so changing one
  /// repainted its colour bands and changed nothing electrical.
  final String? valueProperty,

  /// Used when [valueProperty] is absent or unparseable.
  final double? defaultValue,
}) {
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
    'npn' => SpiceComponentType.npn,
    'pnp' => SpiceComponentType.pnp,
    'npnDarlington' => SpiceComponentType.npnDarlington,
    'pnpDarlington' => SpiceComponentType.pnpDarlington,
    'rgbLed' => SpiceComponentType.rgbLed,
    'spdt' => SpiceComponentType.spdt,
    'ledArray' => SpiceComponentType.ledArray,
    'nmos' => SpiceComponentType.nmos,
    'pmos' => SpiceComponentType.pmos,
    _ => SpiceComponentType.none,
  };
}
