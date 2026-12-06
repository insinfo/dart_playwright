import 'dart:convert';

import 'package:playwright_core/src/server/core_js_handle.dart';
import 'package:playwright_core/src/server/core_page.dart'
    show CoreWorld, isFunctionExpression;
import 'package:playwright_core/src/server/remote_object_preview.dart'
    show jsString;
import 'package:playwright_core/src/server/evaluation_serializer.dart'
    show
        argumentExpression,
        isReferenceChainTooLong,
        kEvaluationSerializerSource,
        kReferenceChainTooLong,
        parseEvaluationResult,
        serializeArgument,
        wrapForSerialization,
        JSUndefined,
        undefined;
import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException;

import 'element_handle.dart';
import 'frame.dart';
import 'instrumented.dart' show withApiName;

/// The JavaScript world an evaluation runs in: upstream's `world` option.
///
/// [main] is the page's own world, where its scripts run. [utility] is an
/// isolated world Playwright creates in every frame: it shares the DOM with
/// the page but not its globals, so what page scripts do to `window` or to
/// the built-in prototypes is not seen there.
enum EvaluationWorld {
  main,
  utility;

  /// The engine-level world.
  CoreWorld get core => switch (this) {
        EvaluationWorld.main => CoreWorld.main,
        EvaluationWorld.utility => CoreWorld.utility,
      };
}

const String _kOtherContext =
    'JSHandles can be evaluated only in the context they were created!';

/// Represents an in-page JavaScript object.
abstract class JSHandle {
  /// Evaluates the expression using this handle as an argument.
  ///
  /// [arg], when given, is the function's second argument, serialized as
  /// [Page.evaluate] serializes it: handles inside it arrive as the objects
  /// they point at.
  ///
  /// [world] runs it in another world of the handle's frame; only an element
  /// can move there (it is adopted), see [EvaluationWorld].
  Future<dynamic> evaluate(String expression,
      {Object? arg, EvaluationWorld? world});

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

/// Where a handle's object lives: a frame's document or a worker. Handles
/// reach back to it to hand out more handles from the same context.
abstract interface class HandleScope {
  /// Evaluates [expression] here, see [Page.evaluate].
  Future<dynamic> evaluate(String expression, {Object? arg});

  /// Like [evaluate], but returns a handle to the result.
  Future<JSHandle> evaluateHandle(String expression, {Object? arg});

  /// Takes the value parked under [key] in `globalThis.__pwDartSlots` as a
  /// handle.
  Future<JSHandle> takeSlotHandle(String key);

  /// Wraps an engine handle of this context in the public API type.
  JSHandle wrapHandle(CoreJSHandle handle);
}

/// An evaluation argument turned into a JS expression, see
/// [prepareArgument].
class PreparedArgument {
  /// A JS expression that evaluates to the argument in the page.
  final String js;

  final Future<void> Function()? _release;

  const PreparedArgument._(this.js, [this._release]);

  /// Forgets the handles parked for [js]. Never throws.
  Future<void> release() async {
    await _release?.call().catchError((Object _) {});
  }
}

/// Reads the object parked under a key, failing as upstream does when the
/// evaluation runs in another context than the handle's (the slot lives on
/// the handle context's global object).
///
/// An element handle crosses into another frame, as upstream adopts it
/// (`dom.ts#adoptIfNeeded`): its slot is found on the global of the frame
/// that holds it, as long as that frame is reachable, that is, same origin.
/// Other handles stay in their context, as upstream's.
const String _kSlotReadJs = '((key, isElement) => { '
    'const slots = globalThis.__pwDartSlots; '
    'if (slots && slots.has(key)) return slots.get(key); '
    'if (isElement) { '
    'const seen = new Set(); '
    'const find = (win) => { '
    'if (!win || seen.has(win)) return undefined; '
    'seen.add(win); '
    'try { const s = win.__pwDartSlots; '
    'if (s && s.has(key)) return { value: s.get(key) }; } catch (e) {} '
    'let count = 0; try { count = win.frames.length; } catch (e) {} '
    'for (let i = 0; i < count; i++) { '
    'let child; try { child = win.frames[i]; } catch (e) { continue; } '
    'const found = find(child); if (found) return found; } '
    'return undefined; }; '
    'let top = window; try { top = window.top; } catch (e) {} '
    'const found = find(top); '
    'if (found) return found.value; '
    "throw new Error('Unable to adopt element handle from a different "
    "document'); } "
    "throw new Error('JSHandles can be evaluated only in the context they "
    "were created!'); })";

/// Port of the client's `serializeArgument` (jsHandle.ts): turns [arg] into a
/// JS expression for the page, see [serializeArgument] for what each Dart
/// value becomes.
///
/// A [JSHandle] anywhere inside [arg] arrives as the object it points at.
/// Upstream ships handles next to the serialized value; the engines here
/// only evaluate source, so each object is first parked on its own
/// context's global under a fresh key and the expression reads it back from
/// there. Reading does not consume the slot (an action retries its
/// evaluation); [PreparedArgument.release] does. A null [arg] is no
/// argument: the expression is `undefined`.
///
/// [world] is the world the expression runs in: an element handle of
/// another world is adopted into it (`dom.ts#adoptIfNeeded`), any other
/// handle of another world is refused.
Future<PreparedArgument> prepareArgument(Object? arg,
    {CoreWorld world = CoreWorld.main}) async {
  if (arg == null) return const PreparedArgument._('undefined');
  final handles = <JSHandleImpl>[];
  final serialized = serializeArgument(arg, handleSerializer: (value) {
    if (value is PrimitiveJSHandle) return value._serialized;
    if (value is! JSHandleImpl) return null;
    var index = handles.indexWhere((handle) => identical(handle, value));
    if (index < 0) {
      if (value._disposed) throw PlaywrightException('JSHandle is disposed!');
      handles.add(value);
      index = handles.length - 1;
    }
    return {'h': index};
  });
  if (handles.isEmpty) {
    return PreparedArgument._(argumentExpression(serialized));
  }
  final keys = [for (final _ in handles) FrameImpl.newSlotKey()];
  // The object each slot is parked from: the handle's own, or the element
  // adopted into [world].
  final owners = List<CoreJSHandle?>.filled(handles.length, null);
  final adopted = <CoreJSHandle>[];
  Future<void> release() async {
    await Future.wait([
      for (var i = 0; i < handles.length; i++)
        if (owners[i] case final owner?)
          owner
              .evaluate('() => { globalThis.__pwDartSlots?.delete('
                  '${jsonEncode(keys[i])}); }')
              .catchError((Object _) => null),
    ]);
    await Future.wait(
        [for (final handle in adopted) handle.dispose().catchError((_) {})]);
  }

  try {
    for (var i = 0; i < handles.length; i++) {
      owners[i] = await handles[i]._inWorld(world, adopted);
    }
    await Future.wait([
      for (var i = 0; i < handles.length; i++)
        owners[i]!.evaluate('(object) => { '
            '(globalThis.__pwDartSlots ||= new Map())'
            '.set(${jsonEncode(keys[i])}, object); }'),
    ]);
  } catch (_) {
    await release();
    rethrow;
  }
  final reads = [
    for (var i = 0; i < keys.length; i++)
      '$_kSlotReadJs(${jsonEncode(keys[i])}, '
          '${handles[i] is ElementHandle})'
  ];
  return PreparedArgument._(argumentExpression(serialized, reads), release);
}

/// Runs [body] with [arg] prepared for [world], releasing it afterwards.
Future<T> withArgument<T>(Object? arg, Future<T> Function(String argJs) body,
    {CoreWorld world = CoreWorld.main}) async {
  final prepared = await prepareArgument(arg, world: world);
  try {
    return await body(prepared.js);
  } finally {
    await prepared.release();
  }
}

/// Maps the engines' "too deep to hand back" refusals to upstream's message.
Future<T> _mapSerializationErrors<T>(Future<T> evaluation) async {
  try {
    return await evaluation;
  } catch (error) {
    if (isReferenceChainTooLong(error)) {
      throw PlaywrightException(kReferenceChainTooLong);
    }
    rethrow;
  }
}

class JSHandleImpl implements JSHandle {
  final CoreJSHandle _coreHandle;

  /// What [toString] prints after `JSHandle@`, computed in the background
  /// the way upstream does; until it arrives the handle reads as `object`.
  String? _preview;

  /// The frame or worker whose context the object lives in, when known.
  /// Needed to get a handle back from [evaluateHandle].
  final HandleScope? _scope;

  /// The frame whose context the object lives in, when it is a frame's.
  FrameImpl? get handleFrame => _scope is FrameImpl ? _scope : null;

  /// The world of [handleFrame] the object lives in.
  final CoreWorld world;

  JSHandleImpl(this._coreHandle,
      {FrameImpl? frame, HandleScope? scope, this.world = CoreWorld.main})
      : _scope = scope ?? frame {
    // dom.ts#_initializePreview: a node's markup arrives in the background;
    // until then the handle reads as `JSHandle@node`.
    if (this is ElementHandle) {
      _coreHandle.evaluate(_kPreviewJs).then((value) {
        if (value is String) _preview = 'JSHandle@$value';
      }, onError: (Object _) {});
    }
  }

  /// The engine handle this wraps.
  CoreJSHandle get coreHandle => _coreHandle;

  /// Upstream's preview: the engine's rendering of the object (`Window`,
  /// `Map(0)`, `/foo/`), or `JSHandle@<type>` when it has none.
  @override
  String toString() => _preview ?? _coreHandle.preview ?? 'JSHandle@object';

  /// `injectedScript.previewNode`, for a handle to a DOM node.
  static const String _kPreviewJs = r'''(o) => {
    const oneLine = s => s.replace(/\n/g, '↵').replace(/\t/g, '⇆');
    const trim = (s, cap) => { if (s.length <= cap) return s; const chars = [...s]; return chars.length > cap ? chars.slice(0, cap - 1).join('') + '…' : s; };
    if (typeof Node !== 'undefined' && o instanceof Node) {
      if (o.nodeType === Node.TEXT_NODE)
        return oneLine('#text=' + (o.nodeValue || ''));
      if (o.nodeType !== Node.ELEMENT_NODE)
        return oneLine('<' + o.nodeName.toLowerCase() + ' />');
      const booleanAttributes = new Set(['checked', 'selected', 'disabled', 'readonly', 'multiple']);
      const autoClosing = new Set(['AREA', 'BASE', 'BR', 'COL', 'COMMAND', 'EMBED', 'HR', 'IMG', 'INPUT', 'KEYGEN', 'LINK', 'MENUITEM', 'META', 'PARAM', 'SOURCE', 'TRACK', 'WBR']);
      const attrs = [];
      for (let i = 0; i < o.attributes.length; i++) {
        const { name, value } = o.attributes[i];
        if (name === 'style')
          continue;
        if (!value && booleanAttributes.has(name))
          attrs.push(' ' + name);
        else
          attrs.push(' ' + name + '="' + value + '"');
      }
      attrs.sort((a, b) => a.length - b.length);
      const attrText = trim(attrs.join(''), 500);
      const tag = o.nodeName.toLowerCase();
      if (autoClosing.has(o.nodeName))
        return oneLine('<' + tag + attrText + '/>');
      const children = o.childNodes;
      let onlyText = false;
      if (children.length <= 5) {
        onlyText = true;
        for (let i = 0; i < children.length; i++)
          onlyText = onlyText && children[i].nodeType === Node.TEXT_NODE;
      }
      const text = onlyText ? (o.textContent || '') : (children.length ? '…' : '');
      return oneLine('<' + tag + attrText + '>' + trim(text, 50) + '</' + tag + '>');
    }
    if (o === null) return 'null';
    if (typeof o === 'object' || typeof o === 'function')
      return Array.isArray(o) ? 'array' : typeof o;
    return String(o);
  }''';

  void _checkNotDisposed() {
    if (_disposed) throw PlaywrightException('JSHandle is disposed!');
  }

  /// The call [evaluate] and [evaluateHandle] make with the handle in
  /// `handle` and the argument expression [argJs].
  static String _callOn(String expression, String argJs) =>
      isFunctionExpression(expression)
          ? '($expression)(handle, $argJs)'
          : '($expression)';

  /// The object behind this handle in [target]: itself in its own world, an
  /// element adopted into another one (added to [adopted], for the caller
  /// to dispose), and upstream's error for anything else.
  Future<CoreJSHandle> _inWorld(
      CoreWorld target, List<CoreJSHandle> adopted) async {
    if (target == world) return _coreHandle;
    final frame = handleFrame;
    if (this is! ElementHandle || frame == null) {
      throw PlaywrightException(_kOtherContext);
    }
    final moved = await frame.coreFrame.adoptElementHandle(_coreHandle, target);
    adopted.add(moved);
    return moved;
  }

  @override
  Future<dynamic> evaluate(String expression,
          {Object? arg, EvaluationWorld? world}) =>
      withApiName(() async {
        _checkNotDisposed();
        // dom.ts#internalEvaluateExpression: the frame's context of [world],
        // the element adopted into it.
        final target = world?.core ?? this.world;
        final adopted = <CoreJSHandle>[];
        try {
          final owner = await _inWorld(target, adopted);
          return await withArgument(arg, (argJs) async {
            // Through the serializer, as upstream's utility script does: NaN,
            // -0, dates, cycles and the like come back as such.
            final serialized =
                await _mapSerializationErrors(owner.evaluate('(handle) => '
                    '${wrapForSerialization(_callOn(expression, argJs))}'));
            return parseEvaluationResult(serialized);
          }, world: target);
        } finally {
          for (final handle in adopted) {
            await handle.dispose().catchError((Object _) {});
          }
        }
      });

  /// The result is parked in the page under a fresh key by an evaluation on
  /// this handle, then fetched as a handle from the frame's context.
  ///
  /// The engines can evaluate a function *on* a handle but hand back only
  /// values from that; a handle comes back only from a plain evaluation, so
  /// the two are chained through the page.
  @override
  Future<JSHandle> evaluateHandle(String expression, {Object? arg}) =>
      withApiName(() async {
        _checkNotDisposed();
        final frame = _scope;
        if (frame == null) {
          throw PlaywrightException(
              'evaluateHandle needs the frame this handle belongs to, and this '
              'handle was not created from one');
        }
        final key = FrameImpl.newSlotKey();
        await withArgument(
            arg,
            (argJs) => _coreHandle.evaluate('async (handle) => { '
                '(globalThis.__pwDartSlots ||= new Map())'
                '.set(${jsonEncode(key)}, await ${_callOn(expression, argJs)}); }'));
        return frame.takeSlotHandle(key);
      });

  @override
  Future<dynamic> jsonValue() async =>
      // The same serializer as evaluate (upstream uses it for both): dates,
      // URLs, -0 and cycles survive, and toJSON is not called.
      parseEvaluationResult(await _coreHandle
          .evaluate('(object) => ($kEvaluationSerializerSource)(object)'));

  @override
  ElementHandle? asElement() => null;

  /// javascript.ts#getProperty: the property is copied onto a fresh object
  /// and read back from it through the protocol, which runs no page code and
  /// so hands a promise over as a promise; an evaluation would await it.
  @override
  Future<JSHandle> getProperty(String propertyName) => withApiName(() async {
        final wrapper = await evaluateHandle(
            '(object, name) => { const result = { __proto__: null }; '
            'result[name] = object[name]; return result; }',
            arg: propertyName);
        if (wrapper is! JSHandleImpl) {
          return evaluateHandle('(object, name) => object[name]',
              arg: propertyName);
        }
        try {
          final property =
              await wrapper._coreHandle.getPropertyHandle(propertyName);
          final frame = _scope;
          if (property != null && frame != null)
            return frame.wrapHandle(property);
          // Not an object: a value handle, as before.
          return await wrapper.evaluateHandle('(object, name) => object[name]',
              arg: propertyName);
        } finally {
          await wrapper.dispose().catchError((Object _) {});
        }
      });

  @override
  Future<Map<String, dynamic>> getProperties() =>
      withApiName(() => _coreHandle.getProperties());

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
/// all a primitive is: it is kept serialized, so that NaN, -0, `undefined`
/// or a bigint go back into the page unchanged when the handle is passed as
/// an argument.
class PrimitiveJSHandle implements JSHandle {
  /// The value, as the in-page serializer wrote it.
  final Object? _serialized;
  final dynamic _value;
  final HandleScope _frame;

  PrimitiveJSHandle(Object? serialized, this._frame)
      : _serialized = serialized ?? const {'v': 'undefined'},
        _value = parseEvaluationResult(serialized);

  /// The handle and the argument, unpacked again in the page.
  String _call(String expression) => isFunctionExpression(expression)
      ? '(args) => ($expression)(args[0], args[1])'
      : expression;

  @override
  Future<dynamic> evaluate(String expression,
          {Object? arg, EvaluationWorld? world}) =>
      // A primitive is a value: it goes to any world as it is.
      switch (_frame) {
        final FrameImpl frame when world != null => frame.evaluate(
            _call(expression),
            arg: [this, arg ?? undefined],
            world: world),
        final scope =>
          scope.evaluate(_call(expression), arg: [this, arg ?? undefined]),
      };

  @override
  Future<JSHandle> evaluateHandle(String expression, {Object? arg}) =>
      _frame.evaluateHandle(_call(expression), arg: [this, arg ?? undefined]);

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

  /// JavaScript's `String(value)`, as upstream's handle to a value reads.
  @override
  String toString() {
    final serialized = _serialized;
    if (serialized is Map && serialized['v'] is String) {
      // undefined, null, NaN, Infinity, -Infinity; String(-0) is `0`.
      final special = serialized['v'] as String;
      return special == '-0' ? '0' : special;
    }
    final value = _value;
    if (value is JSUndefined) return 'undefined';
    if (value is double) {
      if (value.isNaN) return 'NaN';
      if (value.isInfinite) return value > 0 ? 'Infinity' : '-Infinity';
    }
    return jsString(value);
  }
}
