import 'package:pinbench_pdl/pinbench_pdl.dart';
import 'package:test/test.dart';

/// One `.pdl` describing a part in several configurations — a transistor
/// that is NPN or a MOSFET by its `type`.
void main() {
  const shared = '''
PART "Switch"
ID switch
CATEGORY basic
SVG "switch.svg"

PROPERTIES
  type  enum  "Bipolar"  options:"Bipolar,MOSFET"  label:"Type"
  note  string  hi
''';

  const bipolar = '''
CONFIGURATION type "Bipolar"
ID switch_bjt
ALIAS "BJT"
SIZE 40px 72px
PINS
  collector 4px  68px passive "C"
  base      20px 68px passive "B"
  emitter   36px 68px passive "E"
PHYSICS npn
  c = collector
  b = base
  e = emitter
''';

  const mosfet = '''
CONFIGURATION type "MOSFET"
ID switch_fet
SIZE 72px 88px
PINS
  gate   20px 84px passive "G"
  drain  36px 84px passive "D"
  source 52px 84px passive "S"
PHYSICS nmos
  d = drain
  g = gate
  s = source
  vto = 2
''';

  test('each configuration is a whole part: what is shared, plus its own', () {
    final result = PdlParser.parse('$shared\n$bipolar\n$mosfet');
    expect(result.diagnostics, isEmpty, reason: result.diagnostics.join('\n'));
    final [bjt, fet] = result.definitions;

    expect([bjt.id, fet.id], ['switch_bjt', 'switch_fet']);
    expect(bjt.name, 'Switch', reason: 'shared');
    expect(fet.category, 'basic', reason: 'shared');
    expect(fet.properties['note']?.defaultValue, 'hi', reason: 'shared');
    expect(bjt.aliases, ['BJT'], reason: 'its own');
    expect([fet.visual.width, fet.visual.height], [72, 88], reason: 'its own');
    expect(fet.pins.map((p) => p.id), ['gate', 'drain', 'source']);
    expect(fet.spiceModel?.type, SpiceComponentType.nmos);
    expect(fet.spiceModel?.parameters, {'vto': 2});
    expect(bjt.spiceModel?.parameters, isEmpty, reason: "the other's lines are not its own");
  });

  test('each knows which configuration of which part it is', () {
    final result = PdlParser.parse('$shared\n$bipolar\n$mosfet');
    final [bjt, fet] = result.definitions;
    expect(bjt.configuration?.family, 'switch');
    expect(bjt.configuration?.property, 'type');
    expect([bjt.configuration?.value, fet.configuration?.value], ['Bipolar', 'MOSFET']);
    expect([bjt.configuration?.isDefault, fet.configuration?.isDefault], [true, false]);
    expect(result.definition, same(bjt), reason: 'the default one');
    expect(
      fet.properties['type']?.defaultValue,
      'MOSFET',
      reason: 'a part placed as this configuration shows it',
    );
  });

  test('definitions are in the order the options list them', () {
    final result = PdlParser.parse('$shared\n$mosfet\n$bipolar');
    expect(result.definitions.map((d) => d.id), ['switch_bjt', 'switch_fet']);
  });

  group('is rejected with a reason when', () {
    List<String> problems(String source) => [
      for (final d in PdlParser.parse(source).errors) d.message,
    ];

    test('a configuration has no ID of its own', () {
      expect(
        problems('$shared\n$bipolar\n${mosfet.replaceFirst('ID switch_fet\n', '')}'),
        contains(contains('"MOSFET" needs an ID of its own')),
      );
    });

    test('an option has no configuration', () {
      expect(problems('$shared\n$bipolar'), contains('type "MOSFET" has no CONFIGURATION'));
    });

    test('a configuration is for no option', () {
      expect(
        problems(
          '$shared\n$bipolar\n$mosfet\n${mosfet.replaceAll('MOSFET', 'IGBT').replaceAll('switch_fet', 'switch_igbt')}',
        ),
        contains(contains('"IGBT" is not one of type\'s options')),
      );
    });

    test('the choosing property is not an enum', () {
      expect(
        problems(
          '$shared\n$bipolar\n$mosfet'.replaceFirst(
            '  type  enum  "Bipolar"  options:"Bipolar,MOSFET"',
            '  type  string  Bipolar',
          ),
        ),
        contains(contains('which PROPERTIES must declare as an enum')),
      );
    });

    test('a problem in one configuration names it, at its line', () {
      final source = '$shared\n$bipolar\n${mosfet.replaceFirst('SIZE 72px 88px\n', '')}';
      final missing = PdlParser.parse(source).errors.single;
      expect(missing.message, 'in configuration "MOSFET": missing SIZE');
      expect(source.split('\n')[missing.line - 1], 'CONFIGURATION type "MOSFET"');
    });
  });

  test('a problem on a shared line is reported once, where it is', () {
    final source = '$shared\n$bipolar\n$mosfet'.replaceFirst(
      'CATEGORY basic',
      'CATEGORY basic\nWAT',
    );
    final result = PdlParser.parse(source);
    expect(result.errors.map((d) => d.message), ['unknown directive "WAT"']);
    expect(source.split('\n')[result.errors.single.line - 1], 'WAT');
  });
}
