// Port of upstream's isomorphic/utilityScriptSerializers.ts, for the values
// `evaluate` hands back.
//
// The engines' own by-value transfer is JSON: NaN, -0, Infinity, undefined,
// dates, URLs, regexps, bigints, typed arrays and cyclic objects are lost or
// make the call fail ("Object reference chain is too long" for `window`).
// Upstream serializes the result in the page with its own format and parses it
// on the client; this does the same.
import 'dart:convert';
import 'dart:typed_data';

import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException;

import 'core_page.dart' show isExecutionContextGone, wrapEvaluationExpression;

/// The in-page serializer, a function of the value. Written so a page that
/// breaks `Array.prototype.push`/`map` or redefines `Date`/`URL`/`RegExp` does
/// not break it.
const String kEvaluationSerializerSource = r'''
(value) => {
  const typedArrayKinds = [
    ['i8', 'Int8Array'], ['ui8', 'Uint8Array'], ['ui8c', 'Uint8ClampedArray'],
    ['i16', 'Int16Array'], ['ui16', 'Uint16Array'], ['i32', 'Int32Array'],
    ['ui32', 'Uint32Array'], ['f32', 'Float32Array'], ['f64', 'Float64Array'],
    ['bi64', 'BigInt64Array'], ['bui64', 'BigUint64Array'],
  ];
  const tag = obj => { try { return Object.prototype.toString.call(obj); } catch (e) { return ''; } };
  const isA = (obj, name) => {
    try {
      const ctor = globalThis[name];
      if (typeof ctor === 'function' && obj instanceof ctor) return true;
    } catch (e) {}
    return tag(obj) === '[object ' + name + ']';
  };
  const isError = obj => {
    try {
      return obj instanceof Error || (obj && Object.getPrototypeOf(obj) && Object.getPrototypeOf(obj).name === 'Error');
    } catch (e) { return false; }
  };
  const toBase64 = array => {
    if ('toBase64' in array) return array.toBase64();
    const bytes = new Uint8Array(array.buffer, array.byteOffset, array.byteLength);
    let binary = '';
    for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
    return btoa(binary);
  };
  const visited = new WeakMap();
  let lastId = 0;
  const serialize = value => {
    if (value && typeof value === 'object') {
      if (typeof globalThis.Window === 'function' && value instanceof globalThis.Window) return 'ref: <Window>';
      if (typeof globalThis.Document === 'function' && value instanceof globalThis.Document) return 'ref: <Document>';
      if (typeof globalThis.Node === 'function' && value instanceof globalThis.Node) return 'ref: <Node>';
    }
    return inner(value);
  };
  const inner = value => {
    if (typeof value === 'symbol') return { v: 'undefined' };
    if (Object.is(value, undefined)) return { v: 'undefined' };
    if (Object.is(value, null)) return { v: 'null' };
    if (Object.is(value, NaN)) return { v: 'NaN' };
    if (Object.is(value, Infinity)) return { v: 'Infinity' };
    if (Object.is(value, -Infinity)) return { v: '-Infinity' };
    if (Object.is(value, -0)) return { v: '-0' };
    if (typeof value === 'boolean' || typeof value === 'number' || typeof value === 'string') return value;
    if (typeof value === 'bigint') return { bi: value.toString() };
    if (isError(value)) {
      let stack;
      if (value.stack && String(value.stack).startsWith(value.name + ': ' + value.message))
        stack = value.stack;
      else
        stack = value.name + ': ' + value.message + '\n' + value.stack;
      return { e: { n: value.name, m: value.message, s: stack } };
    }
    if (isA(value, 'Date')) return { d: Date.prototype.toJSON.call(value) };
    if (isA(value, 'URL')) return { u: String(value.href) };
    if (isA(value, 'RegExp')) return { r: { p: value.source, f: value.flags } };
    for (let i = 0; i < typedArrayKinds.length; i++) {
      if (isA(value, typedArrayKinds[i][1])) return { ta: { b: toBase64(value), k: typedArrayKinds[i][0] } };
    }
    if (isA(value, 'ArrayBuffer')) return { ab: { b: toBase64(new Uint8Array(value)) } };
    if (typeof value === 'function') return undefined;
    if (typeof value !== 'object') return undefined;
    const seen = visited.get(value);
    if (seen) return { ref: seen };
    if (Array.isArray(value)) {
      const a = [];
      const id = ++lastId;
      visited.set(value, id);
      for (let i = 0; i < value.length; ++i) a[a.length] = serialize(value[i]);
      return { a, id };
    }
    const o = [];
    const id = ++lastId;
    visited.set(value, id);
    const keys = Object.keys(value);
    for (let i = 0; i < keys.length; i++) {
      const name = keys[i];
      let item;
      try { item = value[name]; } catch (e) { continue; }
      if (name === 'toJSON' && typeof item === 'function')
        o[o.length] = { k: name, v: { o: [], id: 0 } };
      else
        o[o.length] = { k: name, v: serialize(item) };
    }
    let jsonWrapper;
    try {
      if (o.length === 0 && value.toJSON && typeof value.toJSON === 'function')
        jsonWrapper = { value: value.toJSON() };
    } catch (e) {}
    if (jsonWrapper) return inner(jsonWrapper.value);
    return { o, id };
  };
  return serialize(value);
}
''';

/// Wraps [expression] (already turned into a call when it is a function) so
/// that it evaluates to the serialized form of its awaited value.
///
/// As upstream's utility script (`_promiseAwareJsonValueNoThrow`), the
/// expression runs synchronously and only a thenable result is awaited: a
/// synchronous `throw 'qwerty'` then stays a synchronous exception, which
/// Juggler reports with its value (for a rejected promise it reports an
/// empty `exceptionDetails`).
///
/// The newlines keep a trailing `// comment` from swallowing the paren.
String wrapForSerialization(String expression) =>
    '(() => { const __pwSerialize = $kEvaluationSerializerSource; '
    'const __pwValue = (\n$expression\n); '
    "if (__pwValue && typeof __pwValue === 'object' && "
    "typeof __pwValue.then === 'function') "
    'return (async () => __pwSerialize(await __pwValue))(); '
    'return __pwSerialize(__pwValue); })()';

/// Evaluates [expression] through [evaluate] and returns the value upstream
/// would: see [parseEvaluationResult].
///
/// A string that is a statement list rather than an expression (`1 + 2;`)
/// cannot be wrapped; it is retried as is, which is what upstream ends up
/// doing for it too.
Future<dynamic> evaluateSerialized(
    Future<dynamic> Function(String) evaluate, String expression) async {
  final call = wrapEvaluationExpression(expression.trim());
  final dynamic serialized;
  try {
    serialized = await evaluate(wrapForSerialization(call));
  } catch (error) {
    if (isSyntaxError('$error')) return evaluate(expression);
    if (isReferenceChainTooLong(error)) {
      throw PlaywrightException(kReferenceChainTooLong);
    }
    // Upstream's wording, which names the navigation for what it is.
    if (isExecutionContextGone(error)) {
      throw PlaywrightException(
          'Execution context was destroyed, most likely because of a '
          'navigation');
    }
    rethrow;
  }
  return parseEvaluationResult(serialized);
}

/// Whether the wrapped evaluation failed to parse. Firefox does not always
/// name the error: Juggler reports `missing ) in parenthetical` alone.
/// Whether an engine refused [message]'s source as no valid expression.
bool isSyntaxError(String message) =>
    message.contains('SyntaxError') ||
    message.contains('missing ) in parenthetical') ||
    message.contains('expected expression') ||
    message.contains('Unexpected token');

/// A JavaScript `Error` that came back as a value.
///
/// Upstream recreates an `Error` on the client; here it is a plain value
/// object with the three fields the page reported.
class EvaluatedJsError {
  final String name;
  final String message;
  final String stack;
  const EvaluatedJsError(this.name, this.message, this.stack);

  @override
  String toString() => '$name: $message';
}

/// Port of `parseEvaluationResultValue`.
///
/// `undefined` and `null` both become `null`; NaN, the infinities and -0 are
/// the [double] ones; a date is a UTC [DateTime], a URL a [Uri], a regexp a
/// [RegExp], a bigint a [BigInt], a typed array the matching `dart:typed_data`
/// list, an `ArrayBuffer` a [ByteBuffer]. Shared and cyclic references come
/// back as the same Dart object.
dynamic parseEvaluationResult(dynamic value, [Map<int, Object>? refs]) {
  refs ??= <int, Object>{};
  if (value is! Map) return value;
  if (value.containsKey('ref')) return refs[(value['ref'] as num).toInt()];
  if (value.containsKey('v')) {
    switch (value['v']) {
      case 'NaN':
        return double.nan;
      case 'Infinity':
        return double.infinity;
      case '-Infinity':
        return double.negativeInfinity;
      case '-0':
        return -0.0;
      default:
        return null;
    }
  }
  if (value.containsKey('d')) return DateTime.parse(value['d'] as String);
  if (value.containsKey('u')) return Uri.parse(value['u'] as String);
  if (value.containsKey('bi')) return BigInt.parse(value['bi'] as String);
  if (value.containsKey('e')) {
    final e = value['e'] as Map;
    return EvaluatedJsError('${e['n']}', '${e['m']}', '${e['s']}');
  }
  if (value.containsKey('r')) {
    final r = value['r'] as Map;
    final flags = '${r['f']}';
    return RegExp('${r['p']}',
        caseSensitive: !flags.contains('i'),
        multiLine: flags.contains('m'),
        dotAll: flags.contains('s'),
        unicode: flags.contains('u'));
  }
  if (value.containsKey('a')) {
    final result = <dynamic>[];
    refs[(value['id'] as num).toInt()] = result;
    for (final item in value['a'] as List) {
      result.add(parseEvaluationResult(item, refs));
    }
    return result;
  }
  if (value.containsKey('o')) {
    final result = <String, dynamic>{};
    refs[(value['id'] as num).toInt()] = result;
    for (final entry in value['o'] as List) {
      final k = (entry as Map)['k'] as String;
      if (k == '__proto__') continue;
      result[k] = parseEvaluationResult(entry['v'], refs);
    }
    return result;
  }
  if (value.containsKey('ta')) {
    final ta = value['ta'] as Map;
    final bytes = Uint8List.fromList(base64Decode(ta['b'] as String));
    final buffer = bytes.buffer;
    return switch (ta['k']) {
      'i8' => Int8List.view(buffer),
      'ui8' => bytes,
      'ui8c' => Uint8ClampedList.view(buffer),
      'i16' => Int16List.view(buffer),
      'ui16' => Uint16List.view(buffer),
      'i32' => Int32List.view(buffer),
      'ui32' => Uint32List.view(buffer),
      'f32' => Float32List.view(buffer),
      'f64' => Float64List.view(buffer),
      'bi64' => Int64List.view(buffer),
      'bui64' => Uint64List.view(buffer),
      _ => bytes,
    };
  }
  if (value.containsKey('ab')) {
    final ab = value['ab'] as Map;
    return Uint8List.fromList(base64Decode(ab['b'] as String)).buffer;
  }
  return value;
}

/// Upstream's wording for a result too deep for the engine to hand back
/// (crExecutionContext.ts, wkExecutionContext.ts).
const String kReferenceChainTooLong =
    'Cannot serialize result: object reference chain is too long.';

/// Whether [error] is the engine refusing a result that nests too deep.
bool isReferenceChainTooLong(Object error) {
  final message = '$error';
  return message.contains('Object reference chain is too long') ||
      message.contains('CBOR: stack limit exceeded') ||
      message.contains('Object has too long reference chain');
}

// ------------------------------------------------------------ arguments

/// JavaScript's `undefined`, for an evaluation argument.
///
/// Dart has a single `null`; inside an argument it stands for JavaScript's
/// `null`, and this constant for `undefined`:
///
/// ```dart
/// await page.evaluate('({ a, b }) => a === undefined && b === null',
///     arg: {'a': undefined, 'b': null});
/// ```
///
/// Leaving `arg` out also calls the function with `undefined`, and so does
/// passing `null` as the whole argument, which Dart cannot tell apart from
/// leaving it out. On the way back both `undefined` and `null` become
/// `null`, as in upstream's other typed clients (Java, .NET, Python).
const JSUndefined undefined = JSUndefined._();

/// The type of [undefined].
final class JSUndefined {
  const JSUndefined._();

  @override
  String toString() => 'undefined';
}

/// Port of the client's `serializeValue` (protocol/serializers.ts), in the
/// format the page reads with [kEvaluationParserSource].
///
/// `null` is JavaScript's `null` and [undefined] its `undefined`; NaN, the
/// infinities and -0 travel as such; a [DateTime] is a `Date`, a [Uri] a
/// `URL`, a [RegExp] a `RegExp`, a [BigInt] a `bigint`, an
/// [EvaluatedJsError] an `Error`, a `dart:typed_data` list the matching
/// typed array and a [ByteBuffer] an `ArrayBuffer`. A [List] is an array and
/// a [Map] with [String] keys an object; shared and cyclic references stay
/// shared. A [Map] with other keys and a [Set] are what a JavaScript `Map`
/// and `Set` are to upstream's serializer: objects without properties.
///
/// [handleSerializer] is offered every non-primitive value first; what it
/// returns (when not null) is used as the serialized form, which is how a
/// handle becomes `{h: index}`. Anything else (a function, an arbitrary
/// object) throws, naming where in the argument it was found.
Object serializeArgument(Object? value,
    {Object? Function(Object value)? handleSerializer}) {
  final visited = Map<Object, int>.identity();
  var lastId = 0;

  Object serialize(Object? value, String path) {
    if (value == null) return const {'v': 'null'};
    if (value is JSUndefined) return const {'v': 'undefined'};
    if (value is bool || value is String || value is int) return value;
    if (value is double) {
      if (value.isNaN) return const {'v': 'NaN'};
      if (value == double.infinity) return const {'v': 'Infinity'};
      if (value == double.negativeInfinity) return const {'v': '-Infinity'};
      if (value == 0 && value.isNegative) return const {'v': '-0'};
      return value;
    }
    final handle = handleSerializer?.call(value);
    if (handle != null) return handle;
    if (value is BigInt) return {'bi': value.toString()};
    if (value is DateTime) return {'d': _dateToJson(value)};
    if (value is Uri) return {'u': value.toString()};
    if (value is RegExp) {
      final flags = [
        if (!value.isCaseSensitive) 'i',
        if (value.isMultiLine) 'm',
        if (value.isDotAll) 's',
        if (value.isUnicode) 'u',
      ].join();
      return {
        'r': {'p': value.pattern, 'f': flags}
      };
    }
    if (value is EvaluatedJsError) {
      return {
        'e': {'n': value.name, 'm': value.message, 's': value.stack}
      };
    }
    if (value is TypedData) {
      final kind = _typedArrayKind(value);
      if (kind != null) {
        final bytes =
            value.buffer.asUint8List(value.offsetInBytes, value.lengthInBytes);
        return {
          'ta': {'b': base64Encode(bytes), 'k': kind}
        };
      }
    }
    if (value is ByteBuffer) {
      return {
        'ab': {'b': base64Encode(value.asUint8List())}
      };
    }
    final seen = visited[value];
    if (seen != null) return {'ref': seen};
    if (value is List) {
      final id = ++lastId;
      visited[value] = id;
      final items = <Object>[];
      for (var i = 0; i < value.length; i++) {
        items.add(serialize(value[i], '$path[$i]'));
      }
      return {'a': items, 'id': id};
    }
    if (value is Map) {
      final id = ++lastId;
      visited[value] = id;
      final entries = <Object>[];
      if (value.keys.every((key) => key is String)) {
        for (final entry in value.entries) {
          final name = entry.key as String;
          final at = path.isEmpty ? name : '$path.$name';
          entries.add({'k': name, 'v': serialize(entry.value, at)});
        }
      }
      return {'o': entries, 'id': id};
    }
    if (value is Set) {
      final id = ++lastId;
      visited[value] = id;
      return {'o': const <Object>[], 'id': id};
    }
    final position = path.isEmpty ? '' : ' at position "$path"';
    throw ArgumentError(
        'Attempting to serialize unexpected value$position: $value');
  }

  return serialize(value, '');
}

/// `Date.prototype.toJSON`: UTC, to the millisecond.
String _dateToJson(DateTime date) =>
    DateTime.fromMillisecondsSinceEpoch(date.millisecondsSinceEpoch,
            isUtc: true)
        .toIso8601String();

String? _typedArrayKind(TypedData value) => switch (value) {
      Int8List() => 'i8',
      Uint8ClampedList() => 'ui8c',
      Uint8List() => 'ui8',
      Int16List() => 'i16',
      Uint16List() => 'ui16',
      Int32List() => 'i32',
      Uint32List() => 'ui32',
      Float32List() => 'f32',
      Float64List() => 'f64',
      Int64List() => 'bi64',
      Uint64List() => 'bui64',
      _ => null,
    };

/// A JS expression evaluating to the argument [serialized] (the output of
/// [serializeArgument]) describes. [handles] are JS expressions for the
/// objects its `{h: index}` entries point at.
String argumentExpression(Object serialized,
        [List<String> handles = const []]) =>
    '($kEvaluationParserSource)(${jsonEncode(serialized)}, '
    '[${handles.join(', ')}])';

/// The in-page parser of an argument serialized by [serializeArgument]: a
/// function of the serialized value and of the array of objects its `{h}`
/// entries point at. Port of upstream's `parseEvaluationResultValue`
/// (isomorphic/utilityScriptSerializers.ts).
const String kEvaluationParserSource = r'''
(value, handles) => {
  const typedArrayKinds = {
    i8: 'Int8Array', ui8: 'Uint8Array', ui8c: 'Uint8ClampedArray',
    i16: 'Int16Array', ui16: 'Uint16Array', i32: 'Int32Array',
    ui32: 'Uint32Array', f32: 'Float32Array', f64: 'Float64Array',
    bi64: 'BigInt64Array', bui64: 'BigUint64Array',
  };
  const toBytes = base64 => {
    const binary = atob(base64);
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
    return bytes;
  };
  const refs = new Map();
  const parse = value => {
    if (typeof value !== 'object' || value === null) return value;
    if ('ref' in value) return refs.get(value.ref);
    if ('v' in value) {
      switch (value.v) {
        case 'null': return null;
        case 'NaN': return NaN;
        case 'Infinity': return Infinity;
        case '-Infinity': return -Infinity;
        case '-0': return -0;
        default: return undefined;
      }
    }
    if ('d' in value) return new Date(value.d);
    if ('u' in value) return new URL(value.u);
    if ('bi' in value) return BigInt(value.bi);
    if ('e' in value) {
      const error = new Error(value.e.m);
      error.name = value.e.n;
      error.stack = value.e.s;
      return error;
    }
    if ('r' in value) return new RegExp(value.r.p, value.r.f);
    if ('a' in value) {
      const result = [];
      refs.set(value.id, result);
      for (let i = 0; i < value.a.length; i++) result[i] = parse(value.a[i]);
      return result;
    }
    if ('o' in value) {
      const result = {};
      refs.set(value.id, result);
      for (let i = 0; i < value.o.length; i++) {
        const k = value.o[i].k;
        if (k === '__proto__') continue;
        result[k] = parse(value.o[i].v);
      }
      return result;
    }
    if ('h' in value) return handles[value.h];
    if ('ta' in value) return new globalThis[typedArrayKinds[value.ta.k]](toBytes(value.ta.b).buffer);
    if ('ab' in value) return toBytes(value.ab.b).buffer;
    return value;
  };
  return parse(value);
}
''';
