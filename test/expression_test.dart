import 'package:pinbench_pdl/pinbench_pdl.dart';
import 'package:test/test.dart';

/// The expression language `BEHAVIOR` rules are written in.
///
/// These run every frame inside the simulation isolate, so the properties
/// worth pinning are not just "does arithmetic work" but the total-ness: a
/// malformed or hostile expression must fail at *parse* time, and an
/// evaluated one must never throw, hang, or produce NaN into SPICE.
void main() {
  PdlEvalContext ctx({
    Map<String, Object?> state = const {},
    Map<String, Object?> properties = const {},
    Map<String, double> pins = const {},
  }) => PdlEvalContext(
    state: state,
    properties: properties,
    analog: (id) => pins[id] ?? 0,
    digital: (id, threshold) => (pins[id] ?? 0) >= threshold,
  );

  double eval(String src, [PdlEvalContext? context]) =>
      PdlExpression.parse(src).evaluateNumber(context ?? ctx());

  group('arithmetic and precedence', () {
    test('follows normal precedence rather than left-to-right', () {
      expect(eval('2 + 3 * 4'), 14);
      expect(eval('(2 + 3) * 4'), 20);
      expect(eval('10 - 2 - 3'), 5); // left-associative
      expect(eval('-3 + 5'), 2);
    });

    test('comparisons and logic', () {
      expect(eval('3 > 2'), 1);
      expect(eval('3 < 2'), 0);
      expect(eval('1 && 0'), 0);
      expect(eval('1 || 0'), 1);
      expect(eval('!0'), 1);
      expect(eval('2 == 2.0'), 1);
      expect(eval('2 != 3'), 1);
    });

    test('ternary nests to the right', () {
      expect(eval('1 ? 10 : 20'), 10);
      expect(eval('0 ? 10 : 20'), 20);
      expect(eval('0 ? 1 : 0 ? 2 : 3'), 3);
    });
  });

  group('values from the simulation', () {
    test('reads state and properties, by scope and bare', () {
      final c = ctx(state: {'lux': 40.0}, properties: {'gain': 2.0});
      expect(eval('state.lux * prop.gain', c), 80);
      expect(eval('lux', c), 40, reason: 'a bare name should find state');
      expect(eval('gain', c), 2, reason: 'a bare name should fall through to properties');
    });

    test('state shadows a property of the same name', () {
      final c = ctx(state: {'v': 1.0}, properties: {'v': 99.0});
      expect(eval('v', c), 1, reason: 'the value that changes should win');
    });

    test('an unknown name is 0, not a crash', () {
      expect(eval('nothingHere + 1'), 1);
    });

    test('pin functions take a bare pin id', () {
      final c = ctx(pins: {'a': 3.3, 'b': 1.0});
      expect(eval('analog(a)', c), closeTo(3.3, 1e-9));
      expect(eval('digital(a)', c), 1, reason: '3.3V is above the 2.5V default threshold');
      expect(eval('digital(b)', c), 0);
      expect(eval('digital(b, 0.5)', c), 1, reason: 'an explicit threshold should be honoured');
    });

    test('an unconnected pin floats at 0V rather than erroring', () {
      expect(eval('analog(nc)'), 0);
    });
  });

  group('functions', () {
    test('the arduino-style map, which is the point of the language', () {
      // 0–5 V onto 0–1023, the reading every analogRead-based part wants.
      final c = ctx(pins: {'a': 2.5});
      expect(eval('map(analog(a), 0, 5, 0, 1023)', c), closeTo(511.5, 1e-9));
    });

    test('clamp, min, max, round', () {
      expect(eval('clamp(15, 0, 10)'), 10);
      expect(eval('clamp(-5, 0, 10)'), 0);
      expect(eval('min(3, 7)'), 3);
      expect(eval('max(3, 7)'), 7);
      expect(eval('round(2.6)'), 3);
    });

    test('lerp interpolates colours, so brightness can drive a fill', () {
      final expr = PdlExpression.parse('lerp(#000000, #ff0000, 0.5)');
      final value = expr.evaluate(ctx());
      expect(value, isA<PdlColor>());
      expect((value! as PdlColor).r, closeTo(0.5, 0.01));
    });

    test('exp and ln, for sensor curves', () {
      expect(eval('exp(0)'), 1);
      expect(eval('exp(1)'), closeTo(2.718281828, 1e-6));
      expect(eval('ln(exp(2))'), closeTo(2, 1e-9));
    });

    test('ln is guarded so a zero or negative input cannot produce -inf/NaN', () {
      // A NaN here reaches SPICE and poisons the whole frame's solve.
      expect(eval('ln(0)').isFinite, isTrue);
      expect(eval('ln(-5)').isFinite, isTrue);
    });

    test('an unknown function is 0 rather than an exception', () {
      expect(eval('bogus(1, 2)'), 0);
    });
  });

  group('totality — the reason this language is not a scripting runtime', () {
    test('division by zero is 0, not infinity or NaN', () {
      // These values feed SPICE and pixel geometry; one NaN poisons a frame.
      expect(eval('1 / 0'), 0);
      expect(eval('1 % 0'), 0);
      expect(eval('5 / (2 - 2)'), 0);
    });

    test('&& and || short-circuit, so a guard actually guards', () {
      var evaluated = false;
      final c = PdlEvalContext(
        state: const {'zero': 0},
        properties: const {},
        analog: (_) {
          evaluated = true;
          return 1;
        },
        digital: (_, _) => false,
      );
      expect(PdlExpression.parse('state.zero && analog(a)').evaluateNumber(c), 0);
      expect(evaluated, isFalse, reason: 'the right side should never have run');
    });

    test('non-numeric values coerce instead of throwing', () {
      final c = ctx(properties: {'label': 'hello', 'flag': true});
      expect(eval('prop.label * 2', c), 0);
      expect(eval('prop.flag + 1', c), 2, reason: 'true is 1 in arithmetic');
    });

    test('string concatenation formats whole numbers without a decimal tail', () {
      final expr = PdlExpression.parse('"T=" + state.t');
      expect(expr.evaluate(ctx(state: {'t': 21.0})), 'T=21');
    });
  });

  group('malformed input fails at parse time, not at frame time', () {
    for (final bad in ['2 +', '(1 + 2', '1 ? 2', 'foo(', '"unterminated', r'2 $ 3', '.5', 'a..b']) {
      test('rejects `$bad`', () {
        expect(
          () => PdlExpression.parse(bad),
          throwsA(isA<PdlExpressionException>()),
          reason: 'a bad rule must be caught when the part loads, not mid-simulation',
        );
      });
    }

    test('the error points at the offending offset', () {
      try {
        PdlExpression.parse('1 + * 2');
        fail('should have thrown');
      } on PdlExpressionException catch (e) {
        expect(e.offset, 4);
        expect(e.toString(), contains('^'));
      }
    });
  });

  test('a parsed expression is reusable across frames', () {
    final expr = PdlExpression.parse('analog(a) * 2');
    expect(expr.evaluateNumber(ctx(pins: {'a': 1})), 2);
    expect(expr.evaluateNumber(ctx(pins: {'a': 2})), 4);
  });
}
