import 'dart:async';
import 'package:playwright_protocol/playwright_protocol.dart';
import '../remote_object_preview.dart';
import '../core_element_handle.dart';
import '../core_js_handle.dart';
import '../core_page.dart';
import 'wk_connection.dart';

/// A WebKit execution context, i.e. one frame's main world.
///
/// Mirrors upstream's `wkExecutionContext.ts`. Page-domain commands travel
/// through `Target.sendMessageToTarget`, so everything here goes through
/// [WkPageProxySession.sendToTarget].
class WkExecutionContext implements CoreExecutionContext {
  /// Either the page proxy session or a worker tunnel; both answer
  /// `Runtime.*` through [WkTargetSession.sendToTarget].
  final WkTargetSession session;
  final int? executionContextId;

  WkExecutionContext(this.session, this.executionContextId);

  final Completer<void> _destroyed = Completer<void>();

  /// Called when the frame got a new document. WebKit never answers a
  /// command still pending in the old one (a promise that was awaiting), so
  /// upstream rejects them itself (wkPage.ts#_onExecutionContextsCleared).
  void markDestroyed() {
    if (!_destroyed.isCompleted) _destroyed.complete();
  }

  Future<Map<String, dynamic>> _send(String method,
      [Map<String, dynamic>? params]) {
    if (_destroyed.isCompleted) {
      return Future.error(PlaywrightException(
          'Execution context was destroyed, most likely because of a '
          'navigation'));
    }
    return Future.any([
      session.sendToTarget(method, params),
      _destroyed.future.then<Map<String, dynamic>>((_) =>
          throw PlaywrightException('Execution context was destroyed, most '
              'likely because of a navigation')),
    ]);
  }

  /// Lets go of an intermediate object (the compiled function, the promise
  /// before it settles): WebKit keeps every remote object alive until it is
  /// released, so a leftover id kept a removed iframe from being collected.
  void _release(String objectId) {
    if (_destroyed.isCompleted) return;
    (session.sendToTarget('Runtime.releaseObject', {'objectId': objectId})
            as Future<dynamic>)
        .catchError((Object _) => <String, dynamic>{});
  }

  @override
  Object get contextId => executionContextId ?? 'default';

  @override
  Future<dynamic> rawEvaluate(String expression) async {
    // WebKit's `Runtime.evaluate` has no awaitPromise flag, and it does not
    // tag a promise with `subtype: 'promise'` either, so asking for the value
    // straight away hands back `{}` for anything asynchronous. Upstream
    // (wkExecutionContext.ts) runs every evaluation as one
    // `Runtime.callFunctionOn` with returnByValue and awaitPromise, which
    // answers a synchronous result in the same response. That matters when
    // the evaluation navigates synchronously (`location.reload()` on
    // about:blank): a second round trip after the code ran lands in a
    // document that is already gone.
    //
    // So the expression is first only *compiled*, as the body of a function
    // (nothing of it runs yet), and that function is then called by
    // `Runtime.callFunctionOn`, the single step that runs the code. `this` is
    // the function there; calling it bare gives the code the global `this`
    // a top-level evaluation would have. A rejected promise comes back as
    // `wasThrown`, which is how an async function that throws surfaces as an
    // error here instead of as a value.
    final compiled = await _send('Runtime.evaluate', {
      'expression': '(function() { return (\n$expression\n); })',
      'returnByValue': false,
      if (executionContextId != null) 'contextId': executionContextId,
    });
    final function = compiled['result'] as Map<String, dynamic>?;
    final functionId = function?['objectId'] as String?;
    if (compiled['wasThrown'] == true || functionId == null) {
      // Not an expression (a statement list, `1 + 2;`): evaluate it as a
      // program, then read the value off the handle.
      return _evaluateProgram(expression);
    }
    final Map<String, dynamic> result;
    try {
      result = await _send('Runtime.callFunctionOn', {
        'functionDeclaration': '(function() { return this(); })',
        'objectId': functionId,
        'returnByValue': true,
        'awaitPromise': true,
        // wkExecutionContext.ts: as a user gesture, like the other engines.
        'emulateUserGesture': true,
      });
    } finally {
      _release(functionId);
    }
    _checkThrown(result);
    return (result['result'] as Map<String, dynamic>?)?['value'];
  }

  /// [rawEvaluate] for a [program] that is not a single expression.
  Future<dynamic> _evaluateProgram(String program) async {
    final result = await _send('Runtime.evaluate', {
      'expression': program,
      'returnByValue': false,
      'emulateUserGesture': true,
      if (executionContextId != null) 'contextId': executionContextId,
    });
    _checkThrown(result);
    final remote = result['result'] as Map<String, dynamic>?;
    final objectId = remote?['objectId'] as String?;
    if (objectId == null) return remote?['value'];
    final Map<String, dynamic> byValue;
    try {
      byValue = await _send('Runtime.callFunctionOn', {
        'functionDeclaration': "(function() { 'use strict'; return this; })",
        'objectId': objectId,
        'returnByValue': true,
        'awaitPromise': true,
      });
    } finally {
      _release(objectId);
    }
    _checkThrown(byValue);
    return (byValue['result'] as Map<String, dynamic>?)?['value'];
  }

  @override
  Future<CoreJSHandle> rawEvaluateHandle(String expression) async {
    final result = await _send('Runtime.evaluate', {
      'expression': expression,
      'returnByValue': false,
      'emulateUserGesture': true,
      if (executionContextId != null) 'contextId': executionContextId,
    });
    _checkThrown(result);
    final remote = result['result'] as Map<String, dynamic>;
    final objectId = remote['objectId'] as String?;
    if (objectId == null) return createHandle(remote);
    // Same trick as [rawEvaluate]: Runtime.evaluate does not settle a
    // promise, so an async function would hand back the promise itself
    // instead of the element it resolves to.
    final Map<String, dynamic> settled;
    try {
      settled = await _send('Runtime.callFunctionOn', {
        'functionDeclaration': "(function() { 'use strict'; return this; })",
        'objectId': objectId,
        'returnByValue': false,
        'awaitPromise': true,
      });
    } catch (_) {
      _release(objectId);
      rethrow;
    }
    final settledId =
        (settled['result'] as Map<String, dynamic>?)?['objectId'] as String?;
    if (settledId != objectId) _release(objectId);
    _checkThrown(settled);
    return createHandle(settled['result'] as Map<String, dynamic>);
  }

  CoreJSHandle createHandle(Map<String, dynamic> remoteObject) {
    final objectId = remoteObject['objectId'] as String?;
    if (objectId == null) {
      throw PlaywrightException(
          'Expected a handle, got ${remoteObject['type']}');
    }
    if (remoteObject['subtype'] == 'node') {
      return WkElementHandle(this, objectId);
    }
    return WkJSHandle(this, objectId,
        preview: remoteObjectPreview(remoteObject, RemoteObjectDialect.webkit));
  }

  Future<dynamic> callFunctionOn(
      String functionDeclaration, List<Map<String, dynamic>> arguments,
      {required String objectId}) async {
    final result = await _send('Runtime.callFunctionOn', {
      'functionDeclaration': functionDeclaration,
      'objectId': objectId,
      'arguments': arguments,
      'returnByValue': true,
      'awaitPromise': true,
      'emulateUserGesture': true,
    });
    _checkThrown(result);
    return result['result']?['value'];
  }

  void _checkThrown(Map<String, dynamic> result) {
    if (result['wasThrown'] == true || result['exceptionDetails'] != null) {
      throw PlaywrightException('Evaluation failed: ${result['result']}');
    }
  }
}

/// A JavaScript object living in a WebKit execution context.
class WkJSHandle implements CoreJSHandle {
  final WkExecutionContext context;
  final String objectId;
  @override
  final String? preview;

  WkJSHandle(this.context, this.objectId, {this.preview});

  @override
  Future<dynamic> evaluate(String expression) {
    return context.callFunctionOn(
        expression,
        [
          {'objectId': objectId}
        ],
        objectId: objectId);
  }

  @override
  Future<Map<String, dynamic>> getProperties() async {
    final result = await context.session.sendToTarget('Runtime.getProperties', {
      'objectId': objectId,
      'ownProperties': true,
    });
    final props = <String, dynamic>{};
    for (final property in result['properties'] as List? ?? const []) {
      final map = property as Map<String, dynamic>;
      if (map['enumerable'] == false) continue;
      props[map['name'] as String] = map['value']?['value'];
    }
    return props;
  }

  @override
  Future<CoreJSHandle?> getPropertyHandle(String name) async {
    final result = await context.session.sendToTarget('Runtime.getProperties', {
      'objectId': objectId,
      'ownProperties': true,
    });
    for (final property in result['properties'] as List? ?? const []) {
      final map = property as Map<String, dynamic>;
      if (map['name'] != name) continue;
      final value = map['value'];
      if (value is! Map || value['objectId'] == null) return null;
      return context.createHandle(value.cast<String, dynamic>());
    }
    return null;
  }

  @override
  Future<void> dispose() async {
    await context.session
        .sendToTarget('Runtime.releaseObject', {'objectId': objectId});
  }
}

/// A DOM element living in a WebKit execution context.
class WkElementHandle extends WkJSHandle implements CoreElementHandle {
  WkElementHandle(super.context, super.objectId)
      : super(preview: 'JSHandle@node');

  @override
  Future<String> textContent() async {
    final result = await evaluate('(el) => el.textContent');
    return result?.toString() ?? '';
  }

  @override
  Future<void> click() async {
    await evaluate('(el) => el.click()');
  }

  @override
  Future<void> focus() async {
    await evaluate('(el) => el.focus()');
  }

  @override
  Future<void> fill(String value) async {
    await context.callFunctionOn('''
      (el, value) => {
        el.value = value;
        el.dispatchEvent(new Event('input', { bubbles: true }));
        el.dispatchEvent(new Event('change', { bubbles: true }));
      }
    ''', [
      {'objectId': objectId},
      {'value': value},
    ], objectId: objectId);
  }
}
