import 'dart:convert';

import 'package:playwright_core/src/server/core_js_handle.dart';
import 'package:playwright_core/src/server/evaluation_serializer.dart'
    show kEvaluationSerializerSource, parseEvaluationResult;
import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException;

import 'element_handle.dart';
import 'frame.dart';

/// Represents an in-page JavaScript object.
abstract class JSHandle {
  /// Evaluates the expression using this handle as an argument.
  ///
  /// [arg], when given, is the function's second argument. It travels as
  /// JSON, so it carries what `jsonEncode` carries; handles cannot be passed
  /// this way.
  Future<dynamic> evaluate(String expression, {Object? arg});

  /// Like [evaluate], but returns a handle to the result instead of its
  /// value.
  Future<JSHandle> evaluateHandle(String expression, {Object? arg});

  /// The object's JSON value, as `JSON.parse(JSON.stringify(object))` would
  /// produce it. Throws when the object does not survive that trip (a cyclic
  /// one, for instance).
  Future<dynamic> jsonValue();

  /// This handle as an [ElementHandle] when it points at a DOM element, null
  /// otherwise.
  ElementHandle? asElement();

  /// A handle to the property [propertyName] of the object.
  Future<JSHandle> getProperty(String propertyName);

  /// Gets the own enumerable properties of this object, by value.
  ///
  /// Upstream hands back a map of handles; this port returns the values, as
  /// it always has. Use [getProperty] for a handle to one of them.
  Future<Map<String, dynamic>> getProperties();

  /// Releases the remote object in the browser.
  Future<void> dispose();
}

/// The `(handle) => fn(handle, arg)` wrapper [JSHandle.evaluate] sends.
String handleCallExpression(String expression, Object? arg) => arg == null
    ? expression
    : '(handle) => ($expression)(handle, ${jsonEncode(arg)})';

class JSHandleImpl implements JSHandle {
  final CoreJSHandle _coreHandle;

  /// The frame whose context the object lives in, when known. Needed to get
  /// a handle back from [evaluateHandle].
  final FrameImpl? handleFrame;

  JSHandleImpl(this._coreHandle, {FrameImpl? frame}) : handleFrame = frame;

  /// The engine handle this wraps.
  CoreJSHandle get coreHandle => _coreHandle;

  @override
  Future<dynamic> evaluate(String expression, {Object? arg}) =>
      _coreHandle.evaluate(handleCallExpression(expression, arg));

  /// The result is parked in the page under a fresh key by an evaluation on
  /// this handle, then fetched as a handle from the frame's context.
  ///
  /// The engines can evaluate a function *on* a handle but hand back only
  /// values from that; a handle comes back only from a plain evaluation, so
  /// the two are chained through the page.
  @override
  Future<JSHandle> evaluateHandle(String expression, {Object? arg}) async {
    final frame = handleFrame;
    if (frame == null) {
      throw PlaywrightException(
          'evaluateHandle needs the frame this handle belongs to, and this '
          'handle was not created from one');
    }
    final key = FrameImpl.newSlotKey();
    final call = arg == null
        ? '($expression)(handle)'
        : '($expression)(handle, ${jsonEncode(arg)})';
    await _coreHandle.evaluate('async (handle) => { '
        '(globalThis.__pwDartSlots ||= new Map())'
        '.set(${jsonEncode(key)}, await $call); }');
    return frame.takeSlotHandle(key);
  }

  @override
  Future<dynamic> jsonValue() async =>
      // The same serializer as evaluate (upstream uses it for both): dates,
      // URLs, -0 and cycles survive, and toJSON is not called.
      parseEvaluationResult(await _coreHandle
          .evaluate('(object) => ($kEvaluationSerializerSource)(object)'));

  @override
  ElementHandle? asElement() => null;

  @override
  Future<JSHandle> getProperty(String propertyName) =>
      evaluateHandle('(object, name) => object[name]', arg: propertyName);

  @override
  Future<Map<String, dynamic>> getProperties() => _coreHandle.getProperties();

  bool _disposed = false;

  /// Upstream allows disposing twice; the second release would ask the engine
  /// about an object it already forgot.
  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _coreHandle.dispose();
  }
}

/// A handle to a primitive value (a number, a string, `null`...).
///
/// Upstream's handles can point at primitives because its protocol keeps
/// their value next to the (absent) object id. The engines here only make
/// handles for objects, so a primitive result is carried by value, which is
/// all a primitive is.
class PrimitiveJSHandle implements JSHandle {
  final Object? _value;
  final FrameImpl _frame;

  PrimitiveJSHandle(this._value, this._frame);

  String get _literal => jsonEncode(_value);

  String _call(String expression, Object? arg) => arg == null
      ? '() => ($expression)($_literal)'
      : '() => ($expression)($_literal, ${jsonEncode(arg)})';

  @override
  Future<dynamic> evaluate(String expression, {Object? arg}) =>
      _frame.coreFrame.evaluate(_call(expression, arg));

  @override
  Future<JSHandle> evaluateHandle(String expression, {Object? arg}) =>
      _frame.evaluateHandle(_call(expression, arg));

  @override
  Future<dynamic> jsonValue() async => _value;

  @override
  ElementHandle? asElement() => null;

  @override
  Future<JSHandle> getProperty(String propertyName) => evaluateHandle(
      '(value, name) => value === null || value === undefined '
      '? undefined : value[name]',
      arg: propertyName);

  @override
  Future<Map<String, dynamic>> getProperties() async => const {};

  @override
  Future<void> dispose() async {}

  @override
  String toString() => 'JSHandle@$_value';
}
