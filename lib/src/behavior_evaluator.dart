import 'part_definition.dart';
import 'expression.dart';

/// Runs a `.pdl` part's declarative `BEHAVIOR` rules.
///
/// Rules are evaluated **in file order**, and each `state.*` write is visible
/// to the rules after it. That is the whole reason a part can read as two
/// readable steps —
///
///     state.level        = clamp(prop.illumination, 0, 100) / 100
///     physics.resistance = prop.dark - state.level * (prop.dark - prop.light)
///
/// — rather than one unreadable expression. It also means order matters, which
/// is worth knowing before reordering someone's rules.
///
/// Deliberately has no dependency on the engine, ngspice or the canvas: it
/// takes values in and hands values back. That is what lets the whole
/// declarative path be tested without starting a simulation.
abstract final class PdlBehaviorEvaluator {
  /// Evaluates every rule for one component.
  ///
  /// [properties] is the placed component's live property map — user-edited
  /// values *and* whatever a previous frame wrote back into it, which is how
  /// state persists between frames without the evaluator owning any.
  ///
  /// [previousState] is what the last frame left behind, and takes precedence
  /// over [properties] where both carry the same key.
  ///
  /// Passing it is how a part remembers anything at all. It used to be enough
  /// to write state back into the property map, because the engine read the
  /// same live canvas it wrote to — but only when running inline. In the
  /// simulation isolate the output is write-only: updates are sent to the UI
  /// and the isolate's own nodes never see them, so a part that leaned on that
  /// round trip started every frame from scratch. A display went black the
  /// frame after the one that switched it on, and a one-shot could not hold.
  /// The caller's own record of the last frame is the memory that works on
  /// both.
  ///
  /// [analog] reads a solved pin voltage; pass a function that returns 0 when
  /// there is no circuit, which is what an unconnected pin reads anyway.
  static PdlBehaviorResult evaluate(
    PartDefinition? definition,
    Map<String, dynamic> properties, {
    Map<String, Object?>? previousState,
    double Function(String pinId)? analog,
  }) {
    final readVoltage = analog ?? (_) => 0.0;

    // Start from the declared initial values so a rule reading state the very
    // first frame sees the number the author wrote, not null.
    // A Dart-driven part with no .pdl has no declared state or defaults: its
    // logic owns both, so everything it has already written into the property
    // map is its state.
    final state = <String, Object?>{...?definition?.initialState()};
    for (final entry in properties.entries) {
      if (definition == null || definition.state.containsKey(entry.key)) {
        state[entry.key] = entry.value;
      }
    }
    // Last, so the running value wins over the one saved in the file. They
    // differ for exactly the reason state exists: the property map is where a
    // part *started*, and this is where it got to.
    for (final entry in previousState?.entries ?? const <MapEntry<String, Object?>>[]) {
      if (definition == null || definition.state.containsKey(entry.key)) {
        state[entry.key] = entry.value;
      }
    }

    final resolvedProperties = <String, Object?>{
      ...?definition?.defaultProperties(),
      ...properties,
    };

    final physics = <String, double>{};
    final visuals = <String, Object?>{};

    final context = PdlEvalContext(
      state: state,
      properties: resolvedProperties,
      analog: readVoltage,
      digital: (pinId, threshold) => readVoltage(pinId) >= threshold,
    );

    for (final rule in definition?.behavior ?? const <BehaviorRule>[]) {
      switch (rule.target) {
        case PdlTarget.state:
          // Written straight into the map the context reads, so the next rule
          // sees it. `state` is captured by reference above.
          state[rule.key] = _coerce(definition?.state[rule.key], rule.expression, context);
        case PdlTarget.physics:
          physics[rule.key] = rule.expression.evaluateNumber(context);
        case PdlTarget.visual:
          visuals[rule.key] = rule.expression.evaluate(context);
      }
    }

    return PdlBehaviorResult(state: state, physics: physics, visuals: visuals);
  }

  /// Just the `physics.*` results — what `SpiceEngine.build` needs to pick an
  /// element's starting value before any frame has run.
  static Map<String, double> physicsFor(
    PartDefinition? definition,
    Map<String, dynamic> properties,
  ) => evaluate(definition, properties).physics;

  /// Coerces a rule's result to the type its `STATE` line declared, so an
  /// `integer` stays an int and a `boolean` stays a bool through the round
  /// trip into the component's property map and back.
  static Object? _coerce(StateDef? declared, PdlExpression expression, PdlEvalContext context) {
    final value = expression.evaluate(context);
    return switch (declared?.type) {
      PdlStateType.boolean => value is bool ? value : expression.evaluateNumber(context) != 0,
      PdlStateType.integer => expression.evaluateNumber(context).round(),
      PdlStateType.decimal => expression.evaluateNumber(context),
      PdlStateType.string => value is String ? value : '${value ?? ''}',
      null => value,
    };
  }
}

/// What one component's rules produced this frame.
class PdlBehaviorResult {
  /// Every declared state id and its value after all rules ran.
  final Map<String, Object?> state;

  /// SPICE element parameters — `resistance`, `voltage`, `capacitance`.
  final Map<String, double> physics;

  /// Named visual bindings the painter reads.
  final Map<String, Object?> visuals;

  const PdlBehaviorResult({required this.state, required this.physics, required this.visuals});
}
