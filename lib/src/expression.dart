/// The little expression language a `.pdl` file's `BEHAVIOR` section is
/// written in.
///
/// It exists so a part can describe how it reacts — an LDR's resistance
/// falling with light, an LED lighting above a threshold — without shipping
/// code. That constraint is the point: these run inside the simulation
/// isolate, every frame, for every placed component, so the language is
/// deliberately total. There are no loops, no user-defined functions, no
/// assignment inside an expression, and no way to reach outside the values
/// handed in. An expression cannot hang, and the worst a bad one can do is
/// produce a wrong number.
///
/// Anything that genuinely needs control flow declares `LOGIC <name>` instead
/// and is implemented in Dart.
///
/// Grammar, loosest to tightest:
///
///     ternary    := or ( '?' ternary ':' ternary )?
///     or         := and ( '||' and )*
///     and        := equality ( '&&' equality )*
///     equality   := comparison ( ('=='|'!=') comparison )*
///     comparison := additive ( ('<'|'<='|'>'|'>=') additive )*
///     additive   := multiplicative ( ('+'|'-') multiplicative )*
///     multiplicative := unary ( ('*'|'/'|'%') unary )*
///     unary      := ('-'|'!') unary | primary
///     primary    := number | string | color | bool | call | path | '(' ternary ')'
///     call       := identifier '(' ( ternary (',' ternary)* )? ')'
///     path       := identifier ( '.' identifier )*
library;

import 'dart:math' as math;

import 'geometry.dart';

/// A value flowing through a PDL expression. Deliberately few kinds: numbers
/// do double duty as booleans-in-arithmetic and as voltages.
typedef PdlValue = Object; // num, bool, String, or PdlColor

/// Thrown when an expression cannot be parsed. Carries the offset so the
/// caller can point at the offending character.
class PdlExpressionException implements Exception {
  final String message;
  final int offset;
  final String source;

  const PdlExpressionException(this.message, this.offset, this.source);

  @override
  String toString() {
    final caret = '${' ' * offset}^';
    return 'PDL expression error at $offset: $message\n  $source\n  $caret';
  }
}

/// Everything an expression is allowed to see while it evaluates.
///
/// Passing this in rather than letting expressions reach for globals is what
/// keeps them pure: the same expression with the same context always produces
/// the same value, which is what makes them testable without a simulation.
class PdlEvalContext {
  /// Runtime state declared in the `STATE` section, by id.
  final Map<String, Object?> state;

  /// Per-instance properties declared in `PROPERTIES`, by id.
  final Map<String, Object?> properties;

  /// Analog voltage on a pin, by pin id. Missing pins read 0 V — an
  /// unconnected pin is not an error, it is a floating input.
  final double Function(String pinId) analog;

  /// Digital level on a pin. Defaults to the 2.5 V threshold every 5 V logic
  /// family in this simulator uses.
  final bool Function(String pinId, double threshold) digital;

  const PdlEvalContext({
    required this.state,
    required this.properties,
    required this.analog,
    required this.digital,
  });

  /// A context with no pins, for evaluating property-only expressions (a
  /// default value, a size) outside a running simulation.
  factory PdlEvalContext.static({
    Map<String, Object?> state = const {},
    Map<String, Object?> properties = const {},
  }) => PdlEvalContext(
    state: state,
    properties: properties,
    analog: (_) => 0,
    digital: (_, _) => false,
  );
}

/// A parsed, reusable expression. Parse once at load time; evaluate per frame.
abstract class PdlExpression {
  const PdlExpression();

  /// Parses [source], throwing [PdlExpressionException] if it is malformed.
  factory PdlExpression.parse(String source) => _Parser(source).parseExpression();

  Object? evaluate(PdlEvalContext context);

  /// Evaluates and coerces to a number, which is what most call sites want.
  /// `true` is 1 and `false` is 0; anything non-numeric is 0 rather than an
  /// exception, because a frame updater must not throw mid-simulation.
  double evaluateNumber(PdlEvalContext context) => _toNumber(evaluate(context));
}

double _toNumber(Object? v) => switch (v) {
  final num n => n.toDouble(),
  final bool b => b ? 1.0 : 0.0,
  final String s => double.tryParse(s) ?? 0.0,
  _ => 0.0,
};

bool _toBool(Object? v) => switch (v) {
  final bool b => b,
  final num n => n != 0,
  final String s => s.isNotEmpty && s != 'false',
  null => false,
  _ => true,
};

// ---------------------------------------------------------------------------
// Nodes
// ---------------------------------------------------------------------------

class _Literal extends PdlExpression {
  final Object? value;
  const _Literal(this.value);
  @override
  Object? evaluate(PdlEvalContext context) => value;
}

/// `state.x`, `prop.y`, or a bare `x` (which reads state then properties).
class _Path extends PdlExpression {
  final String scope;
  final String name;
  const _Path(this.scope, this.name);

  @override
  Object? evaluate(PdlEvalContext context) => switch (scope) {
    'state' => context.state[name],
    'prop' || 'property' || 'properties' => context.properties[name],
    // A bare name is a convenience for the common case of one namespace being
    // obvious. State wins because it is the one that changes.
    _ => context.state.containsKey(name) ? context.state[name] : context.properties[name],
  };
}

class _Unary extends PdlExpression {
  final String op;
  final PdlExpression operand;
  const _Unary(this.op, this.operand);

  @override
  Object? evaluate(PdlEvalContext context) {
    final v = operand.evaluate(context);
    return op == '-' ? -_toNumber(v) : !_toBool(v);
  }
}

class _Binary extends PdlExpression {
  final String op;
  final PdlExpression left;
  final PdlExpression right;
  const _Binary(this.op, this.left, this.right);

  @override
  Object? evaluate(PdlEvalContext context) {
    // Short-circuit before evaluating the right side, so `a && 1/a` is safe.
    if (op == '&&') return _toBool(left.evaluate(context)) && _toBool(right.evaluate(context));
    if (op == '||') return _toBool(left.evaluate(context)) || _toBool(right.evaluate(context));

    final l = left.evaluate(context);
    final r = right.evaluate(context);

    if (op == '==') return _equals(l, r);
    if (op == '!=') return !_equals(l, r);

    // String concatenation is the one non-numeric use of `+`; it makes
    // readouts (`"T=" + state.temp`) expressible without a format function.
    if (op == '+' && (l is String || r is String)) return '${_display(l)}${_display(r)}';

    final a = _toNumber(l);
    final b = _toNumber(r);
    return switch (op) {
      '+' => a + b,
      '-' => a - b,
      '*' => a * b,
      // Division by zero yields 0 rather than infinity: these values feed
      // SPICE and pixel geometry, and a NaN there poisons a whole frame.
      '/' => b == 0 ? 0.0 : a / b,
      '%' => b == 0 ? 0.0 : a % b,
      '<' => a < b,
      '<=' => a <= b,
      '>' => a > b,
      '>=' => a >= b,
      _ => 0.0,
    };
  }

  static bool _equals(Object? l, Object? r) {
    if (l is num || r is num) return _toNumber(l) == _toNumber(r);
    return l == r;
  }
}

String _display(Object? v) {
  if (v is double && v == v.roundToDouble() && v.isFinite) return v.toInt().toString();
  return '${v ?? ''}';
}

class _Ternary extends PdlExpression {
  final PdlExpression condition;
  final PdlExpression ifTrue;
  final PdlExpression ifFalse;
  const _Ternary(this.condition, this.ifTrue, this.ifFalse);

  @override
  Object? evaluate(PdlEvalContext context) =>
      _toBool(condition.evaluate(context)) ? ifTrue.evaluate(context) : ifFalse.evaluate(context);
}

class _Call extends PdlExpression {
  final String name;
  final List<PdlExpression> args;
  const _Call(this.name, this.args);

  double _n(PdlEvalContext c, int i) => i < args.length ? args[i].evaluateNumber(c) : 0.0;

  /// The pin functions take a *bare identifier* rather than a string, so
  /// `analog(a)` reads naturally. The parser keeps that identifier as a path,
  /// which is what this unwraps.
  String _pinId(int i) {
    final a = i < args.length ? args[i] : null;
    if (a is _Path) return a.name;
    if (a is _Literal && a.value is String) return a.value! as String;
    return '';
  }

  @override
  Object? evaluate(PdlEvalContext context) => switch (name) {
    'analog' => context.analog(_pinId(0)),
    'digital' => context.digital(_pinId(0), args.length > 1 ? _n(context, 1) : 2.5),
    'min' => math.min(_n(context, 0), _n(context, 1)),
    'max' => math.max(_n(context, 0), _n(context, 1)),
    'abs' => _n(context, 0).abs(),
    'floor' => _n(context, 0).floorToDouble(),
    'ceil' => _n(context, 0).ceilToDouble(),
    'round' => _n(context, 0).roundToDouble(),
    'sqrt' => math.sqrt(math.max(_n(context, 0), 0)),
    // Sensor curves are exponential — a thermistor's Beta equation, a diode's
    // I-V. Expressible as pow(2.718…, x) without these, but unreadably.
    'exp' => math.exp(_n(context, 0)),
    // Guarded: ln(0) is -infinity and ln(-1) is NaN, either of which would
    // poison a frame downstream.
    'ln' || 'log' => math.log(math.max(_n(context, 0), 1e-300)),
    'pow' => math.pow(_n(context, 0), _n(context, 1)).toDouble(),
    'clamp' => _n(context, 0).clamp(_n(context, 1), _n(context, 2)),
    'lerp' => _lerp(context),
    // `map(v, inLo, inHi, outLo, outHi)` — the Arduino idiom, and the single
    // most useful function for turning a sensor voltage into a display value.
    'map' => _map(context),
    _ => 0.0,
  };

  Object _lerp(PdlEvalContext c) {
    final t = _n(c, 2).clamp(0.0, 1.0);
    final a = args.isNotEmpty ? args[0].evaluate(c) : null;
    final b = args.length > 1 ? args[1].evaluate(c) : null;
    if (a is PdlColor && b is PdlColor) return PdlColor.lerp(a, b, t);
    return _toNumber(a) + (_toNumber(b) - _toNumber(a)) * t;
  }

  double _map(PdlEvalContext c) {
    final v = _n(c, 0);
    final inLo = _n(c, 1);
    final inHi = _n(c, 2);
    if (inHi == inLo) return _n(c, 3);
    return _n(c, 3) + (v - inLo) * (_n(c, 4) - _n(c, 3)) / (inHi - inLo);
  }
}

// ---------------------------------------------------------------------------
// Parser
// ---------------------------------------------------------------------------

class _Token {
  final String type; // 'num','str','color','id','op','eof'
  final String text;
  final int offset;
  const _Token(this.type, this.text, this.offset);
}

class _Parser {
  final String source;
  late final List<_Token> _tokens;
  var _index = 0;

  _Parser(this.source) {
    _tokens = _tokenize(source);
  }

  static const _operators = [
    '<=', '>=', '==', '!=', '&&', '||', //
    '+', '-', '*', '/', '%', '<', '>', '!', '(', ')', ',', '?', ':', '.',
  ];

  static List<_Token> _tokenize(String src) {
    final out = <_Token>[];
    var i = 0;
    while (i < src.length) {
      final c = src[i];
      if (c.trim().isEmpty) {
        i++;
        continue;
      }
      if (c == '#') {
        // Hex colour literal: #rgb, #rrggbb or #aarrggbb.
        final start = i;
        i++;
        final sb = StringBuffer();
        while (i < src.length && RegExp('[0-9a-fA-F]').hasMatch(src[i])) {
          sb.write(src[i]);
          i++;
        }
        out.add(_Token('color', sb.toString(), start));
        continue;
      }
      if (c == '"' || c == "'") {
        final start = i;
        final quote = c;
        i++;
        final sb = StringBuffer();
        while (i < src.length && src[i] != quote) {
          sb.write(src[i]);
          i++;
        }
        if (i >= src.length) throw PdlExpressionException('unterminated string', start, src);
        i++; // closing quote
        out.add(_Token('str', sb.toString(), start));
        continue;
      }
      if (RegExp('[0-9]').hasMatch(c)) {
        final start = i;
        while (i < src.length && RegExp('[0-9.]').hasMatch(src[i])) {
          i++;
        }
        out.add(_Token('num', src.substring(start, i), start));
        continue;
      }
      if (RegExp('[A-Za-z_]').hasMatch(c)) {
        final start = i;
        while (i < src.length && RegExp('[A-Za-z0-9_]').hasMatch(src[i])) {
          i++;
        }
        out.add(_Token('id', src.substring(start, i), start));
        continue;
      }
      final two = i + 1 < src.length ? src.substring(i, i + 2) : '';
      if (_operators.contains(two)) {
        out.add(_Token('op', two, i));
        i += 2;
        continue;
      }
      if (_operators.contains(c)) {
        out.add(_Token('op', c, i));
        i++;
        continue;
      }
      throw PdlExpressionException("unexpected character '$c'", i, src);
    }
    out.add(_Token('eof', '', src.length));
    return out;
  }

  _Token get _peek => _tokens[_index];
  bool _isOp(String text) => _peek.type == 'op' && _peek.text == text;

  _Token _advance() => _tokens[_index++];

  void _expect(String op) {
    if (!_isOp(op)) throw PdlExpressionException("expected '$op'", _peek.offset, source);
    _index++;
  }

  PdlExpression parseExpression() {
    final e = _ternary();
    if (_peek.type != 'eof') {
      throw PdlExpressionException("unexpected '${_peek.text}'", _peek.offset, source);
    }
    return e;
  }

  PdlExpression _ternary() {
    final condition = _binary(0);
    if (!_isOp('?')) return condition;
    _advance();
    final ifTrue = _ternary();
    _expect(':');
    return _Ternary(condition, ifTrue, _ternary());
  }

  static const _precedence = [
    ['||'],
    ['&&'],
    ['==', '!='],
    ['<', '<=', '>', '>='],
    ['+', '-'],
    ['*', '/', '%'],
  ];

  PdlExpression _binary(int level) {
    if (level >= _precedence.length) return _unary();
    var left = _binary(level + 1);
    while (_peek.type == 'op' && _precedence[level].contains(_peek.text)) {
      final op = _advance().text;
      left = _Binary(op, left, _binary(level + 1));
    }
    return left;
  }

  PdlExpression _unary() {
    if (_isOp('-') || _isOp('!')) {
      final op = _advance().text;
      return _Unary(op, _unary());
    }
    return _primary();
  }

  PdlExpression _primary() {
    final token = _peek;
    switch (token.type) {
      case 'num':
        _advance();
        final v = double.tryParse(token.text);
        if (v == null) {
          throw PdlExpressionException("'${token.text}' is not a number", token.offset, source);
        }
        return _Literal(v);
      case 'str':
        _advance();
        return _Literal(token.text);
      case 'color':
        _advance();
        return _Literal(parseColor(token.text, token.offset, source));
      case 'id':
        return _identifier();
      case 'op':
        if (token.text == '(') {
          _advance();
          final e = _ternary();
          _expect(')');
          return e;
        }
    }
    throw PdlExpressionException("unexpected '${token.text}'", token.offset, source);
  }

  PdlExpression _identifier() {
    final first = _advance().text;
    if (first == 'true') return const _Literal(true);
    if (first == 'false') return const _Literal(false);

    if (_isOp('(')) {
      _advance();
      final args = <PdlExpression>[];
      if (!_isOp(')')) {
        args.add(_ternary());
        while (_isOp(',')) {
          _advance();
          args.add(_ternary());
        }
      }
      _expect(')');
      return _Call(first, args);
    }

    if (_isOp('.')) {
      _advance();
      if (_peek.type != 'id') {
        throw PdlExpressionException('expected a name after "."', _peek.offset, source);
      }
      return _Path(first, _advance().text);
    }
    return _Path('', first);
  }

  /// `#rgb`, `#rrggbb` or `#aarrggbb`. Public so the section parser can reuse
  /// it for colour-typed property defaults.
  static PdlColor parseColor(String hex, [int offset = 0, String source = '']) {
    var h = hex;
    if (h.length == 3) h = h.split('').map((c) => '$c$c').join();
    if (h.length == 6) h = 'ff$h';
    if (h.length != 8) {
      throw PdlExpressionException('"#$hex" is not a colour', offset, source);
    }
    final v = int.tryParse(h, radix: 16);
    if (v == null) throw PdlExpressionException('"#$hex" is not a colour', offset, source);
    return PdlColor(v);
  }
}

/// Parses a `#rrggbb`-style literal outside an expression.
PdlColor pdlParseColor(String hex) =>
    _Parser.parseColor(hex.startsWith('#') ? hex.substring(1) : hex);
