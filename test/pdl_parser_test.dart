import 'package:pinbench_pdl/pinbench_pdl.dart';
import 'package:test/test.dart';

/// The `.pdl` reader.
///
/// The thing worth testing hardest is not the happy path — it is that a
/// malformed definition is *rejected with a reason*. The previous parser
/// printed to the console and carried on, which produced parts that looked
/// fine and could not be wired, and the explanation was long gone by the time
/// anyone noticed.
void main() {
  /// A minimal valid part, so each test can vary one thing.
  String pdl({
    String head = 'PART "Thing"\nID thing\nSIZE 32px 16px\nSVG "thing.svg"',
    String body = 'PINS\n  a 4px 4px passive "A"',
  }) => '$head\n\n$body\n';

  PdlParseResult parse(String source) => PdlParser.parse(source);

  group('a well-formed part', () {
    final result = parse('''
PART "Photoresistor"
ID ldr
CATEGORY sensors
DESCRIPTION "Resistance falls as light rises"
SIZE 12.7mm 6.35mm
SVG "ldr.svg"

PINS
  a  4px   20px  passive "A"
  b  68px  20px  passive "B"

PROPERTIES
  dark number 1000000 unit:"Ω" label:"Dark resistance"
  mode enum "fast" options:"fast,slow" label:"Response"

STATE
  level decimal 0

BEHAVIOR
  state.level        = clamp(prop.dark, 0, 1)
  physics.resistance = max(state.level, 100)

PHYSICS resistor
  n1 = a
  n2 = b
''');

    test('parses without complaint', () {
      expect(result.diagnostics, isEmpty, reason: result.diagnostics.join('\n'));
      expect(result.definition, isNotNull);
    });

    test('keeps the explicit id rather than deriving one from the name', () {
      // Deriving it from the display name meant renaming a part orphaned every
      // placed instance in every saved circuit.
      expect(result.definition!.id, 'ldr');
      expect(result.definition!.name, 'Photoresistor');
    });

    test('converts millimetres to canvas pixels', () {
      // 12.7mm is exactly 5 hole pitches.
      expect(result.definition!.visual.width, closeTo(PdlUnits.mm(12.7), 1e-9));
      expect(result.definition!.visual.width, closeTo(5 * PdlUnits.pitch, 1e-9));
    });

    test('reads pin roles and labels', () {
      final a = result.definition!.pin('a')!;
      expect(a.type, PortType.passive);
      expect(a.name, 'A');
      expect(a.position, const PdlPoint(4, 20));
    });

    test('reads property metadata, not just defaults', () {
      final dark = result.definition!.properties['dark']!;
      expect(dark.type, PdlPropertyType.number);
      expect(dark.defaultValue, 1000000);
      expect(dark.unit, 'Ω');
      expect(dark.label, 'Dark resistance');

      final mode = result.definition!.properties['mode']!;
      expect(mode.type, PdlPropertyType.enumeration);
      expect(mode.options, ['fast', 'slow']);
    });

    test('separates per-run state from persisted properties', () {
      expect(result.definition!.state['level']!.type, PdlStateType.decimal);
      expect(result.definition!.initialState(), {'level': 0.0});
      expect(result.definition!.defaultProperties().containsKey('level'), isFalse);
    });

    test('parses behaviour rules into evaluable expressions', () {
      final rules = result.definition!.behavior;
      expect(rules.map((r) => r.target), [PdlTarget.state, PdlTarget.physics]);
      expect(rules.first.key, 'level');
      expect(
        rules.last.expression.evaluateNumber(PdlEvalContext.static(state: {'level': 5})),
        100,
        reason: 'max(5, 100)',
      );
    });

    test('maps SPICE nodes to pins', () {
      expect(result.definition!.spiceModel!.type, SpiceComponentType.resistor);
      expect(result.definition!.spiceModel!.pinMapping, {'n1': 'a', 'n2': 'b'});
    });
  });

  group('the lattice, which decides whether a part can be wired at all', () {
    test('rejects a pin off the connection lattice, and says where to put it', () {
      // 10px is not ≡4 mod 16, so this pin could never seat in a breadboard
      // hole or line up with another part's leg.
      final result = parse(pdl(body: 'PINS\n  a 10px 4px passive "A"'));
      expect(result.hasErrors, isTrue);
      final message = result.errors.single.message;
      expect(message, contains('lattice'));
      expect(message, contains('4.0'), reason: 'should name the nearest valid coordinate');
    });

    test('accepts pins on the lattice', () {
      for (final x in [4, 20, 36, 68]) {
        final result = parse(pdl(body: 'PINS\n  a ${x}px 4px passive "A"'));
        expect(result.hasErrors, isFalse, reason: '${x}px should be valid');
      }
    });

    test('a mm coordinate that lands off-lattice is caught too', () {
      // 1mm is ~6.3px — not a lattice point.
      final result = parse(pdl(body: 'PINS\n  a 1mm 4px passive "A"'));
      expect(result.hasErrors, isTrue);
    });
  });

  group('rejects definitions that would fail silently later', () {
    test('a missing ID', () {
      final result = parse(pdl(head: 'PART "Thing"\nSIZE 32px 16px\nSVG "t.svg"'));
      expect(result.errors.map((e) => e.message).join(), contains('ID'));
      expect(result.definition, isNull);
    });

    test('nothing to draw', () {
      final result = parse(pdl(head: 'PART "Thing"\nID thing\nSIZE 32px 16px'));
      expect(result.errors.map((e) => e.message).join(), contains('nothing would be drawn'));
    });

    test('both an SVG and a PAINTER, which would fight over the body', () {
      final result = parse(
        pdl(head: 'PART "Thing"\nID thing\nSIZE 32px 16px\nSVG "t.svg"\nPAINTER thing'),
      );
      expect(result.errors.map((e) => e.message).join(), contains('one or the other'));
      expect(result.definition, isNull);
    });

    test('a behaviour rule writing undeclared state', () {
      final result = parse(pdl(body: 'PINS\n  a 4px 4px\n\nBEHAVIOR\n  state.ghost = 1'));
      expect(result.errors.map((e) => e.message).join(), contains('no STATE section declares'));
    });

    test('a PHYSICS mapping to a pin that does not exist', () {
      final result = parse(
        pdl(body: 'PINS\n  a 4px 4px\n\nPHYSICS resistor\n  n1 = a\n  n2 = nope'),
      );
      expect(result.errors.map((e) => e.message).join(), contains('not declared'));
    });

    test('a malformed expression, with the line number', () {
      final result = parse(
        pdl(body: 'PINS\n  a 4px 4px\n\nSTATE\n  x decimal 0\n\nBEHAVIOR\n  state.x = 1 +'),
      );
      expect(result.hasErrors, isTrue);
      expect(
        result.errors.first.line,
        greaterThan(0),
        reason: 'should point at the offending line',
      );
    });

    test('a duplicate pin id', () {
      final result = parse(pdl(body: 'PINS\n  a 4px 4px\n  a 20px 4px'));
      expect(result.errors.map((e) => e.message).join(), contains('duplicate pin'));
    });

    test('an enum default outside its own options', () {
      final result = parse(
        pdl(body: 'PINS\n  a 4px 4px\n\nPROPERTIES\n  m enum "x" options:"a,b"'),
      );
      expect(result.errors.map((e) => e.message).join(), contains('not one of options'));
    });

    test('an unknown directive, rather than ignoring the line', () {
      final result = parse(pdl(head: 'PART "T"\nID t\nSIZE 32px 16px\nSVG "t.svg"\nWIBBLE 3'));
      expect(result.errors.map((e) => e.message).join(), contains('unknown directive'));
    });
  });

  group('warnings — loaded, but probably not what was meant', () {
    test('a part with no pins loads but is flagged', () {
      final result = parse('PART "T"\nID t\nSIZE 32px 16px\nSVG "t.svg"\n');
      expect(result.hasErrors, isFalse);
      expect(result.definition, isNotNull);
      expect(result.diagnostics.single.message, contains('cannot be wired'));
    });

    test('an unknown pin role falls back to bidirectional', () {
      final result = parse(pdl(body: 'PINS\n  a 4px 4px sideways "A"'));
      expect(result.hasErrors, isFalse);
      expect(result.definition!.pin('a')!.type, PortType.biDirectional);
      expect(result.diagnostics.single.isError, isFalse);
    });
  });

  group('lexical details', () {
    test('# starts a comment but #rrggbb is a colour', () {
      final result = parse(
        pdl(
          body:
              'PINS\n  a 4px 4px  # this is a comment\n\n'
              'VISUALS\n  CIRCLE 8px 8px 4px filled:true color:#ff0000',
        ),
      );
      expect(result.hasErrors, isFalse, reason: result.diagnostics.join('\n'));
      expect(result.definition!.visual.shapes, hasLength(1));
    });

    test('an unquoted attribute is an expression; a quoted one is a literal', () {
      // The distinction that makes a readout possible. Stripping quotes in the
      // attribute reader made `text:state.x` draw the characters "state.x".
      final result = parse(
        pdl(
          body:
              'PINS\n  a 4px 4px\n\nSTATE\n  x decimal 7\n\n'
              'VISUALS\n  TEXT 4px 4px text:state.x\n  TEXT 4px 20px text:"state.x"',
        ),
      );
      expect(result.hasErrors, isFalse, reason: result.diagnostics.join('\n'));
      final shapes = result.definition!.visual.shapes.cast<TextShapeDef>();
      final context = PdlEvalContext.static(state: {'x': 7});
      expect(shapes[0].text.evaluate(context), 7, reason: 'unquoted should read state');
      expect(shapes[1].text.evaluate(context), 'state.x', reason: 'quoted stays literal');
    });

    test('a transistor maps three pins and keeps its model parameters', () {
      final result = parse(
        pdl(
          body:
              'PINS\n  c 4px 4px\n  b 20px 4px\n  e 36px 4px\n\n'
              'PHYSICS npn\n  c = c\n  b = b\n  e = e\n  bf = 300',
        ),
      );
      expect(result.diagnostics, isEmpty, reason: result.diagnostics.join('\n'));
      final model = result.definition!.spiceModel!;
      expect(model.type, SpiceComponentType.npn);
      expect(model.pinMapping, {'c': 'c', 'b': 'b', 'e': 'e'});
      expect(model.parameters, {'bf': 300});
      for (final name in [
        'pnp',
        'nmos',
        'pmos',
        'npnDarlington',
        'pnpDarlington',
        'rgbLed',
        'spdt',
        'ledArray',
      ]) {
        expect(SpiceModelDef.typeFromName(name).name, name);
      }
    });

    test('a PAINTER draws the body in place of an SVG', () {
      final result = parse(pdl(head: 'PART "Thing"\nID thing\nSIZE 32px 16px\nPAINTER thing'));
      expect(result.diagnostics, isEmpty, reason: result.diagnostics.join('\n'));
      expect(result.definition!.visual.painter, 'thing');
      expect(result.definition!.visual.svgPath, isNull);
    });

    test('ALIAS may repeat, and keeps spaces inside quotes', () {
      final result = parse(
        pdl(
          head:
              'PART "LDR"\nID ldr\nSIZE 32px 16px\nSVG "t.svg"\n'
              'ALIAS "Photoresistor"\nALIAS "Light sensor"',
        ),
      );
      expect(result.diagnostics, isEmpty, reason: result.diagnostics.join('\n'));
      expect(result.definition!.aliases, ['Photoresistor', 'Light sensor']);
    });

    test('a relative SVG path resolves next to the .pdl that named it', () {
      final result = PdlParser.parse(
        pdl(),
        assetDirectory: 'packages/pinbench_parts/assets/parts/thing',
      );
      expect(
        result.definition!.visual.svgPath,
        'packages/pinbench_parts/assets/parts/thing/thing.svg',
      );
    });

    test('an already-qualified SVG path is left alone', () {
      final result = PdlParser.parse(
        pdl(head: 'PART "T"\nID t\nSIZE 32px 16px\nSVG "packages/other/a.svg"'),
        assetDirectory: 'packages/pinbench_parts/assets/parts/thing',
      );
      expect(result.definition!.visual.svgPath, 'packages/other/a.svg');
    });
  });
}
