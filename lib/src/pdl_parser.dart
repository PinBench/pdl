import 'package:meta/meta.dart';

import 'expression.dart';
import 'geometry.dart';
import 'part_definition.dart';
import 'pin.dart';
import 'units.dart';

/// One problem found while reading a `.pdl` file.
///
/// The old parser called `debugPrint` and carried on, which meant a typo in a
/// pin coordinate produced a part that looked fine and could not be wired,
/// with the explanation scrolled off a console somewhere. Diagnostics are
/// returned with the result instead, so a bundled part can be *tested* for
/// having none.
@immutable
class const PdlDiagnostic(
  /// 1-based line in the source, or 0 for file-level problems.
  final int line,
  final String message, {

  /// Errors mean the definition is unusable; warnings mean it loaded but
  /// something is probably not what the author intended.
  final bool isError = true,
}) {
  @override
  String toString() => '${isError ? 'error' : 'warning'} (line $line): $message';
}

/// A parsed definition plus everything that went wrong reading it.
///
/// A file with `CONFIGURATION` blocks parses to one definition per
/// configuration, all in [definitions]; [definition] is then the default one.
@immutable
class const PdlParseResult(
  final PartDefinition? definition,
  final List<PdlDiagnostic> diagnostics, {
  final List<PartDefinition>? configurations,
}) {
  /// Every definition the file produced: its configurations, or the one part.
  List<PartDefinition> get definitions => configurations ?? [?definition];

  bool get hasErrors => diagnostics.any((d) => d.isError);
  Iterable<PdlDiagnostic> get errors => diagnostics.where((d) => d.isError);
}

/// Reads the Part Definition Language.
///
/// A `.pdl` file is line-oriented and section-based, which keeps it readable
/// and diffable by people who are describing a physical object rather than
/// writing code:
///
///     PART "Photoresistor (LDR)"
///     ID ldr
///     CATEGORY sensors
///     SIZE 12mm 6mm
///     SVG "ldr.svg"
///
///     PINS
///       a  0mm   4px  passive "A"
///       b  12mm  4px  passive "B"
///
///     PROPERTIES
///       dark number 1000000 unit:"Ω" label:"Dark resistance"
///
///     STATE
///       lux decimal 0
///
///     BEHAVIOR
///       state.lux       = map(analog(a), 0, 5, 0, 1000)
///       physics.resistance = max(prop.dark / max(state.lux, 1), 100)
///
///     PHYSICS resistor
///       n1 = a
///       n2 = b
class PdlParser {
  /// Splits on whitespace but keeps `"quoted strings"` and `key:"values"`
  /// whole.
  static final _tokenizer = RegExp(r'([A-Za-z_][A-Za-z0-9_]*:"[^"]*"|"[^"]*"|\S+)');
  static final _lengthPattern = RegExp(r'^(-?[\d.]+)(mm|px)?$');

  /// Parses [source]. [assetDirectory] is where a relative `SVG` path is
  /// resolved against — the directory the `.pdl` itself came from — so a part
  /// can be moved without editing it.
  static PdlParseResult parse(String source, {String assetDirectory = ''}) {
    final lines = source.split('\n');
    final starts = [
      for (var i = 0; i < lines.length; i++)
        if (_configurationHeader.hasMatch(_stripComment(lines[i]))) i,
    ];
    return starts.isEmpty
        ? _parseOne(source, assetDirectory)
        : _parseConfigured(lines, starts, assetDirectory);
  }

  static final _configurationHeader = RegExp(r'^CONFIGURATION(\s|$)');

  /// A part described in several configurations, each one `CONFIGURATION`
  /// block after what they all share:
  ///
  ///     PART "Transistor"
  ///     ID transistor
  ///     PROPERTIES
  ///       type  enum  NPN  options:"NPN,PNP"  label:"Type"
  ///
  ///     CONFIGURATION type "NPN"
  ///     ID transistor_npn
  ///     PINS
  ///       …
  ///
  ///     CONFIGURATION type "PNP"
  ///     ID transistor_pnp
  ///     …
  ///
  /// Each block is read as the shared lines followed by its own, so it adds
  /// pins, rules and parameters to what is shared, and its single-value
  /// directives — `SIZE`, `PAINTER`, `ID` — take the place of shared ones.
  /// The other blocks' lines are blanked rather than removed, so every
  /// diagnostic keeps the line number it has in the file.
  static PdlParseResult _parseConfigured(
    List<String> lines,
    List<int> starts,
    String assetDirectory,
  ) {
    // Keyed by what they say: a problem in a shared line is found once per
    // configuration, and reported once.
    final diagnostics = <String, PdlDiagnostic>{};
    void report(PdlDiagnostic d) => diagnostics.putIfAbsent('$d', () => d);
    void error(int line, String message) => report(PdlDiagnostic(line, message));

    bool isId(String line) => RegExp(r'^ID(\s|$)').hasMatch(_stripComment(line));
    final sharedEnd = starts.first;
    final family = [
      for (final line in lines.take(sharedEnd))
        if (isId(line)) _unquote(_tokenize(_stripComment(line).trim()).skip(1).join(' ')),
    ].lastOrNull;
    if (family == null) {
      error(0, 'missing ID — a configured part needs one of its own, shared by its configurations');
    }

    final parsed = <(int, String, PartDefinition)>[];
    // Every option a block is written for, whether or not it parsed: one
    // that failed already has its own error, not a missing one.
    final written = <String>{};
    String? selector;
    for (var k = 0; k < starts.length; k++) {
      final header = starts[k];
      final end = k + 1 < starts.length ? starts[k + 1] : lines.length;
      final tokens = _tokenize(_stripComment(lines[header]).trim());
      if (tokens.length < 3) {
        error(header + 1, 'CONFIGURATION needs a property and its value: CONFIGURATION type "NPN"');
        continue;
      }
      final property = tokens[1];
      final value = _unquote(tokens.skip(2).join(' '));
      if (selector != null && property != selector) {
        error(header + 1, 'every CONFIGURATION must choose by the same property, "$selector"');
        continue;
      }
      selector = property;
      written.add(value);

      final ownId = lines.sublist(header + 1, end).any(isId);
      if (!ownId) {
        error(
          header + 1,
          'configuration "$value" needs an ID of its own — it is what a placed part saves',
        );
        continue;
      }
      final source = [
        for (var i = 0; i < lines.length; i++)
          if (i < sharedEnd)
            (isId(lines[i]) ? '' : lines[i])
          else if (i > header && i < end)
            lines[i]
          else
            '',
      ].join('\n');
      final result = _parseOne(source, assetDirectory);
      for (final d in result.diagnostics) {
        // A file-level problem belongs to the configuration that has it.
        report(
          d.line == 0
              ? PdlDiagnostic(
                  header + 1,
                  'in configuration "$value": ${d.message}',
                  isError: d.isError,
                )
              : d,
        );
      }
      if (result.definition case final definition?) parsed.add((header + 1, value, definition));
    }

    final selectorDef = parsed.isEmpty ? null : parsed.first.$3.properties[selector];
    if (parsed.isNotEmpty &&
        (selectorDef == null || selectorDef.type != PdlPropertyType.enumeration)) {
      error(
        starts.first + 1,
        'CONFIGURATION chooses by "$selector", which PROPERTIES must declare as an enum',
      );
    }
    final options = selectorDef?.options ?? const <String>[];
    final seen = <String>{};
    for (final (line, value, definition) in parsed) {
      if (!options.contains(value)) {
        error(line, '"$value" is not one of $selector\'s options: ${options.join(', ')}');
      }
      if (!seen.add(value)) error(line, 'a second CONFIGURATION for "$value"');
      if (definition.id == family) {
        error(line, 'configuration "$value" has the part\'s own ID — give it one of its own');
      }
    }
    for (final option in options) {
      if (!written.contains(option)) error(0, '$selector "$option" has no CONFIGURATION');
    }
    final ids = <String>{};
    for (final (line, _, definition) in parsed) {
      if (!ids.add(definition.id)) error(line, 'duplicate configuration ID "${definition.id}"');
    }

    final sorted = diagnostics.values.toList()..sort((a, b) => a.line.compareTo(b.line));
    if (sorted.any((d) => d.isError)) return PdlParseResult(null, sorted, configurations: const []);

    final configurations = [
      for (final option in options)
        for (final (_, value, definition) in parsed)
          if (value == option)
            _asConfiguration(
              definition,
              PartConfiguration(
                family: family!,
                property: selector!,
                value: value,
                isDefault: value == selectorDef!.defaultValue,
              ),
            ),
    ];
    return PdlParseResult(
      configurations.firstWhere((d) => d.configuration!.isDefault),
      sorted,
      configurations: configurations,
    );
  }

  /// [definition] as [configuration]: its choosing property defaults to the
  /// configuration's own value, so a part placed as this one shows it.
  static PartDefinition _asConfiguration(
    PartDefinition definition,
    PartConfiguration configuration,
  ) {
    final selector = definition.properties[configuration.property]!;
    return PartDefinition(
      id: definition.id,
      name: definition.name,
      visual: definition.visual,
      pins: definition.pins,
      description: definition.description,
      category: definition.category,
      aliases: definition.aliases,
      properties: {
        ...definition.properties,
        configuration.property: PropertyDef(
          type: selector.type,
          defaultValue: configuration.value,
          label: selector.label,
          unit: selector.unit,
          options: selector.options,
        ),
      },
      state: definition.state,
      behavior: definition.behavior,
      logic: definition.logic,
      spiceModel: definition.spiceModel,
      configuration: configuration,
    );
  }

  static PdlParseResult _parseOne(String source, String assetDirectory) {
    final diagnostics = <PdlDiagnostic>[];
    void error(int line, String message) => diagnostics.add(PdlDiagnostic(line, message));
    void warn(int line, String message) =>
        diagnostics.add(PdlDiagnostic(line, message, isError: false));

    String? id;
    String? name;
    String? description;
    String? category;
    String? logic;
    double? width;
    double? height;
    PdlPoint? origin;
    String? svgPath;
    String? painter;
    final aliases = <String>[];

    final pins = <PinDef>[];
    final properties = <String, PropertyDef>{};
    final state = <String, StateDef>{};
    final behavior = <BehaviorRule>[];
    final shapes = <ShapeDef>[];
    var spiceType = SpiceComponentType.none;
    final spiceMapping = <String, String>{};
    final spiceParameters = <String, double>{};

    var section = '';

    /// Parses `12mm`, `12px` or a bare `12` (pixels) into canvas pixels.
    double? length(String token, int line) {
      final m = _lengthPattern.firstMatch(token);
      if (m == null) {
        error(line, '"$token" is not a length (expected e.g. 12mm, 12px or 12)');
        return null;
      }
      final value = double.parse(m.group(1)!);
      return m.group(2) == 'mm' ? PdlUnits.mm(value) : value;
    }

    final lines = source.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final lineNumber = i + 1;
      final raw = lines[i];
      final stripped = _stripComment(raw).trim();
      if (stripped.isEmpty) continue;

      final indented = raw.startsWith(' ') || raw.startsWith('\t');
      final tokens = _tokenize(stripped);
      final keyword = tokens.first;

      // A section header is an unindented ALL-CAPS keyword. Indentation is
      // what separates "a new section" from "a row inside one", which is why
      // a pin called `SIZE` would still work.
      if (!indented && keyword.toUpperCase() == keyword && !stripped.contains('=')) {
        switch (keyword) {
          case 'PART':
            name = _unquote(tokens.skip(1).join(' '));
            continue;
          case 'ID':
            id = tokens.length > 1 ? _unquote(tokens[1]) : null;
            continue;
          case 'DESCRIPTION':
            description = _unquote(tokens.skip(1).join(' '));
            continue;
          case 'CATEGORY':
            category = tokens.length > 1 ? _unquote(tokens[1]) : null;
            continue;
          case 'LOGIC':
            logic = tokens.length > 1 ? _unquote(tokens[1]) : null;
            continue;
          case 'PAINTER':
            if (tokens.length < 2) {
              error(lineNumber, 'PAINTER needs a name');
            } else {
              painter = _unquote(tokens[1]);
            }
            continue;
          case 'ALIAS':
            final alias = _unquote(tokens.skip(1).join(' '));
            if (alias.isEmpty) {
              error(lineNumber, 'ALIAS needs a name');
            } else {
              aliases.add(alias);
            }
            continue;
          case 'SIZE':
            if (tokens.length < 3) {
              error(lineNumber, 'SIZE needs a width and a height');
            } else {
              width = length(tokens[1], lineNumber);
              height = length(tokens[2], lineNumber);
            }
            continue;
          case 'ORIGIN':
            if (tokens.length < 3) {
              error(lineNumber, 'ORIGIN needs an x and a y');
            } else {
              final x = length(tokens[1], lineNumber);
              final y = length(tokens[2], lineNumber);
              if (x != null && y != null) origin = PdlPoint(x, y);
            }
            continue;
          case 'SVG':
            if (tokens.length < 2) {
              error(lineNumber, 'SVG needs a path');
            } else {
              final path = _unquote(tokens.skip(1).join(' '));
              svgPath = path.contains('/') || assetDirectory.isEmpty
                  ? path
                  : '$assetDirectory/$path';
            }
            continue;
          case 'PINS':
          case 'PROPERTIES':
          case 'STATE':
          case 'BEHAVIOR':
          case 'VISUALS':
            section = keyword;
            continue;
          case 'PHYSICS':
            section = keyword;
            if (tokens.length > 1) {
              spiceType = SpiceModelDef.typeFromName(tokens[1]);
              if (spiceType == SpiceComponentType.none) {
                warn(lineNumber, 'unknown PHYSICS type "${tokens[1]}" — treated as none');
              }
            }
            continue;
          default:
            error(lineNumber, 'unknown directive "$keyword"');
            continue;
        }
      }

      switch (section) {
        case 'PINS':
          _parsePin(tokens, lineNumber, length, pins, error, warn);
        case 'PROPERTIES':
          _parseProperty(tokens, lineNumber, properties, error);
        case 'STATE':
          _parseState(tokens, lineNumber, state, error);
        case 'BEHAVIOR':
          _parseBehavior(stripped, lineNumber, behavior, error);
        case 'VISUALS':
          final shape = _parseShape(tokens, lineNumber, length, error);
          if (shape != null) shapes.add(shape);
        case 'PHYSICS':
          _parsePhysics(tokens, lineNumber, spiceMapping, spiceParameters, error);
        case '':
          error(lineNumber, 'line appears before any section');
      }
    }

    // ---- whole-file checks ------------------------------------------------

    if (name == null || name.isEmpty) error(0, 'missing PART "<name>"');
    if (id == null || id.isEmpty) {
      error(0, 'missing ID — it is the stable key saved circuits refer to');
    }
    if (width == null || height == null) error(0, 'missing SIZE');
    if (svgPath == null && painter == null && shapes.isEmpty) {
      error(0, 'a part needs an SVG, a PAINTER or a VISUALS section — nothing would be drawn');
    }
    if (svgPath != null && painter != null) {
      error(0, 'SVG and PAINTER both draw the body — a part has one or the other');
    }
    if (pins.isEmpty) warn(0, 'no PINS — this part cannot be wired to anything');

    for (final rule in behavior) {
      if (rule.target == PdlTarget.state && !state.containsKey(rule.key)) {
        error(0, 'BEHAVIOR writes state.${rule.key}, which no STATE section declares');
      }
    }
    for (final entry in spiceMapping.entries) {
      if (pins.every((p) => p.id != entry.value)) {
        error(0, 'PHYSICS maps ${entry.key} to pin "${entry.value}", which is not declared');
      }
    }

    if (diagnostics.any((d) => d.isError)) return PdlParseResult(null, diagnostics);

    return PdlParseResult(
      PartDefinition(
        id: id!,
        name: name!,
        description: description,
        category: category,
        aliases: aliases,
        logic: logic,
        visual: VisualDef(
          svgPath: svgPath,
          painter: painter,
          shapes: shapes,
          width: width!,
          height: height!,
          origin: origin ?? PdlPoint(width / 2, height / 2),
        ),
        pins: pins,
        properties: properties,
        state: state,
        behavior: behavior,
        spiceModel: spiceType == SpiceComponentType.none
            ? null
            : SpiceModelDef(type: spiceType, pinMapping: spiceMapping, parameters: spiceParameters),
      ),
      diagnostics,
    );
  }

  // ---- sections -----------------------------------------------------------

  static void _parsePin(
    List<String> tokens,
    int line,
    double? Function(String, int) length,
    List<PinDef> pins,
    void Function(int, String) error,
    void Function(int, String) warn,
  ) {
    if (tokens.length < 3) {
      error(line, 'a pin needs at least: <id> <x> <y>');
      return;
    }
    final x = length(tokens[1], line);
    final y = length(tokens[2], line);
    if (x == null || y == null) return;

    // The lattice is not a style rule: every connection point in the app sits
    // ≡ cellCenter mod pitch, and a pin that does not cannot land in a
    // breadboard hole or line up with another part's leg. Rejecting it here is
    // the only moment an author can be told; afterwards it just silently does
    // not connect.
    if (!_onLattice(x) || !_onLattice(y)) {
      error(
        line,
        'pin "${tokens[0]}" at (${x.toStringAsFixed(1)}, ${y.toStringAsFixed(1)})px is off the '
        'connection lattice (each axis must be ≡${PdlUnits.cellCenter} mod ${PdlUnits.pitch}). '
        'Nearest valid: (${_nearestLattice(x).toStringAsFixed(1)}, '
        '${_nearestLattice(y).toStringAsFixed(1)})px — '
        'a pin off the lattice cannot seat in a breadboard hole.',
      );
      return;
    }

    if (pins.any((p) => p.id == tokens[0])) {
      error(line, 'duplicate pin id "${tokens[0]}"');
      return;
    }

    var type = PortType.biDirectional;
    String? label;
    for (final token in tokens.skip(3)) {
      if (token.startsWith('"')) {
        label = _unquote(token);
      } else {
        type = PortType.fromName(token);
        if (type == PortType.biDirectional && token != 'bidirectional') {
          warn(line, 'unknown pin role "$token" — treated as bidirectional');
        }
      }
    }

    pins.add(PinDef(id: tokens[0], name: label ?? tokens[0], position: PdlPoint(x, y), type: type));
  }

  static bool _onLattice(double v) => (v - _nearestLattice(v)).abs() < 0.001;

  /// The nearest point of the *port* lattice: ≡ cellCenter mod **pitch**.
  ///
  /// Deliberately not the app grid's `snapConnectionPoint`, which quantizes
  /// to half a pitch. That finer lattice is right for where a
  /// dragged part comes to rest; a declared pin has to sit a whole number of
  /// hole pitches from its neighbours or it cannot line up with a breadboard
  /// row. Suggesting a half-pitch coordinate here would have offered a fix
  /// this very check then rejects.
  static double _nearestLattice(double v) => PdlUnits.snapToLattice(v);

  static void _parseProperty(
    List<String> tokens,
    int line,
    Map<String, PropertyDef> out,
    void Function(int, String) error,
  ) {
    if (tokens.length < 3) {
      error(line, 'a property needs at least: <id> <type> <default>');
      return;
    }
    final type = switch (tokens[1]) {
      'number' => PdlPropertyType.number,
      'string' => PdlPropertyType.string,
      'boolean' || 'bool' => PdlPropertyType.boolean,
      'color' || 'colour' => PdlPropertyType.color,
      'enum' => PdlPropertyType.enumeration,
      _ => null,
    };
    if (type == null) {
      error(line, 'unknown property type "${tokens[1]}"');
      return;
    }

    final attributes = _attributes(tokens.skip(3));
    final rawDefault = _unquote(tokens[2]);
    final options = (_plain(attributes, 'options') ?? '')
        .split(',')
        .map((o) => _unquote(o.trim()))
        .where((o) => o.isNotEmpty)
        .toList();

    Object? value = rawDefault;
    switch (type) {
      case PdlPropertyType.number:
        final n = double.tryParse(rawDefault);
        if (n == null) {
          error(line, '"$rawDefault" is not a number');
          return;
        }
        value = n;
      case PdlPropertyType.boolean:
        value = rawDefault == 'true';
      case PdlPropertyType.enumeration:
        if (options.isEmpty) {
          error(line, 'an enum property needs options:"a,b,c"');
          return;
        }
        if (!options.contains(rawDefault)) {
          error(line, 'default "$rawDefault" is not one of options ${options.join(', ')}');
          return;
        }
      case PdlPropertyType.color:
      case PdlPropertyType.string:
        break;
    }

    out[tokens[0]] = PropertyDef(
      type: type,
      defaultValue: value,
      label: _plain(attributes, 'label'),
      unit: _plain(attributes, 'unit'),
      options: options,
    );
  }

  static void _parseState(
    List<String> tokens,
    int line,
    Map<String, StateDef> out,
    void Function(int, String) error,
  ) {
    if (tokens.length < 3) {
      error(line, 'a state variable needs: <id> <type> <initial>');
      return;
    }
    final type = switch (tokens[1]) {
      'boolean' || 'bool' => PdlStateType.boolean,
      'integer' || 'int' => PdlStateType.integer,
      'decimal' || 'number' => PdlStateType.decimal,
      'string' => PdlStateType.string,
      _ => null,
    };
    if (type == null) {
      error(line, 'unknown state type "${tokens[1]}"');
      return;
    }
    final raw = _unquote(tokens[2]);
    final initial = switch (type) {
      PdlStateType.boolean => raw == 'true',
      PdlStateType.integer => int.tryParse(raw) ?? 0,
      PdlStateType.decimal => double.tryParse(raw) ?? 0.0,
      PdlStateType.string => raw,
    };
    final attributes = _attributes(tokens.skip(3));
    out[tokens[0]] = StateDef(
      type: type,
      initialValue: initial,
      visible: _plain(attributes, 'visible') == 'true',
    );
  }

  static void _parseBehavior(
    String line,
    int lineNumber,
    List<BehaviorRule> out,
    void Function(int, String) error,
  ) {
    final eq = line.indexOf('=');
    if (eq < 0) {
      error(lineNumber, 'a behaviour rule looks like `target.key = expression`');
      return;
    }
    final target = line.substring(0, eq).trim();
    final source = line.substring(eq + 1).trim();
    final dot = target.indexOf('.');
    if (dot < 0) {
      error(lineNumber, 'target "$target" needs a scope: state.x, physics.x or visual.x');
      return;
    }
    final scope = switch (target.substring(0, dot)) {
      'state' => PdlTarget.state,
      'physics' => PdlTarget.physics,
      'visual' => PdlTarget.visual,
      _ => null,
    };
    if (scope == null) {
      error(lineNumber, 'unknown target scope "${target.substring(0, dot)}"');
      return;
    }
    try {
      out.add(
        BehaviorRule(
          target: scope,
          key: target.substring(dot + 1),
          expression: PdlExpression.parse(source),
          source: source,
        ),
      );
    } on PdlExpressionException catch (e) {
      error(lineNumber, e.message);
    }
  }

  static void _parsePhysics(
    List<String> tokens,
    int line,
    Map<String, String> mapping,
    Map<String, double> parameters,
    void Function(int, String) error,
  ) {
    if (tokens.length < 3 || tokens[1] != '=') {
      error(line, 'a physics line looks like `n1 = <pin>` or `resistance = 220`');
      return;
    }
    final value = _unquote(tokens[2]);
    final number = double.tryParse(value);
    if (number != null) {
      parameters[tokens[0]] = number;
    } else {
      mapping[tokens[0]] = value;
    }
  }

  static ShapeDef? _parseShape(
    List<String> tokens,
    int line,
    double? Function(String, int) length,
    void Function(int, String) error,
  ) {
    final attributes = _attributes(tokens.skip(1));
    PdlExpression? color;
    if (attributes['color'] case final String raw) {
      try {
        color = PdlExpression.parse(raw);
      } on PdlExpressionException catch (e) {
        error(line, 'color: ${e.message}');
        return null;
      }
    }
    final strokeWidth = double.tryParse(_plain(attributes, 'width') ?? '') ?? 1.0;
    final filled = _plain(attributes, 'filled') == 'true';
    final id = _plain(attributes, 'id');

    double? at(int index) => index < tokens.length ? length(tokens[index], line) : null;

    switch (tokens.first) {
      case 'LINE':
        final v = [at(1), at(2), at(3), at(4)];
        if (v.any((e) => e == null)) {
          error(line, 'LINE needs x1 y1 x2 y2');
          return null;
        }
        return LineShapeDef(
          x1: v[0]!,
          y1: v[1]!,
          x2: v[2]!,
          y2: v[3]!,
          id: id,
          colorExpr: color,
          width: strokeWidth,
        );
      case 'CIRCLE':
        final v = [at(1), at(2), at(3)];
        if (v.any((e) => e == null)) {
          error(line, 'CIRCLE needs cx cy radius');
          return null;
        }
        return CircleShapeDef(
          cx: v[0]!,
          cy: v[1]!,
          radius: v[2]!,
          filled: filled,
          id: id,
          colorExpr: color,
          width: strokeWidth,
        );
      case 'RECT':
        final v = [at(1), at(2), at(3), at(4)];
        if (v.any((e) => e == null)) {
          error(line, 'RECT needs x y w h');
          return null;
        }
        return RectShapeDef(
          x: v[0]!,
          y: v[1]!,
          w: v[2]!,
          h: v[3]!,
          filled: filled,
          radius: double.tryParse(_plain(attributes, 'radius') ?? '') ?? 0,
          id: id,
          colorExpr: color,
          width: strokeWidth,
        );
      case 'TEXT':
        final v = [at(1), at(2)];
        final raw = attributes['text'];
        if (v.any((e) => e == null) || raw == null) {
          error(line, 'TEXT needs x y text:"..."');
          return null;
        }
        try {
          return TextShapeDef(
            x: v[0]!,
            y: v[1]!,
            // Raw on purpose: `text:"Volts"` is a string literal to the
            // expression parser, `text:state.x` is a path. Wrapping it in
            // quotes here is what made a readout impossible.
            text: PdlExpression.parse(raw),
            fontSize: double.tryParse(_plain(attributes, 'size') ?? '') ?? 8,
            id: id,
            colorExpr: color,
          );
        } on PdlExpressionException catch (e) {
          error(line, 'text: ${e.message}');
          return null;
        }
      default:
        error(line, 'unknown shape "${tokens.first}"');
        return null;
    }
  }

  // ---- lexical helpers ----------------------------------------------------

  /// Strips a `#` or `//` comment, leaving `#rrggbb` colour literals alone.
  static String _stripComment(String line) {
    var inString = false;
    for (var i = 0; i < line.length; i++) {
      final c = line[i];
      if (c == '"') inString = !inString;
      if (inString) continue;
      if (c == '/' && i + 1 < line.length && line[i + 1] == '/') return line.substring(0, i);
      // A `#` starts a comment unless it begins a hex colour.
      if (c == '#') {
        final rest = line.substring(i + 1);
        if (!RegExp('^[0-9a-fA-F]{3,8}').hasMatch(rest)) return line.substring(0, i);
      }
    }
    return line;
  }

  static List<String> _tokenize(String line) =>
      _tokenizer.allMatches(line).map((m) => m.group(1)!).toList();

  static String _unquote(String value) {
    final v = value.trim();
    if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) {
      return v.substring(1, v.length - 1);
    }
    return v;
  }

  /// Reads `key:value` and `key:"value"` trailing attributes, keeping the
  /// value **exactly as written**.
  ///
  /// The quotes are load-bearing for the attributes that hold expressions
  /// (`color:`, `text:`): quoted means a literal string, unquoted means an
  /// expression to evaluate. Stripping them here made `text:state.x` render
  /// the characters "state.x" instead of the value — so callers that want a
  /// plain string unquote for themselves, via [_plain].
  static Map<String, String> _attributes(Iterable<String> tokens) {
    final out = <String, String>{};
    for (final token in tokens) {
      final colon = token.indexOf(':');
      if (colon <= 0) continue;
      out[token.substring(0, colon)] = token.substring(colon + 1);
    }
    return out;
  }

  /// An attribute as a plain string, quotes removed.
  static String? _plain(Map<String, String> attributes, String key) {
    final value = attributes[key];
    return value == null ? null : _unquote(value);
  }
}
