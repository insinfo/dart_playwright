import 'dart:convert';

import 'package:playwright_core/src/server/core_js_handle.dart';
import 'package:playwright_core/src/server/core_page.dart';
import 'package:playwright_core/src/server/evaluation_serializer.dart'
    show evaluateSerialized, kEvaluationSerializerSource;

import 'console_message.dart';
import 'frame.dart' show FrameImpl;
import 'instrumented.dart' show withApiName;
import 'js_handle.dart';
import 'waiter.dart';

/// A Web Worker running in the page.
///
/// Obtained from [Page.workers], [Page.onWorker] or [Page.waitForWorker]. A
/// worker disappears from `page.workers` when it terminates and when its page
/// closes; both produce [onClose].
abstract class Worker {
  /// The script URL the worker was created from.
  String url();

  /// Whether the worker has terminated.
  bool isClosed();

  /// Evaluates [expression] inside the worker and returns the value.
  ///
  /// Waits for the worker's execution context, so this is safe to call the
  /// moment the `worker` event arrives. [arg] is passed to a function
  /// expression as [Page.evaluate] passes it.
  Future<dynamic> evaluate(String expression, {Object? arg});

  /// Evaluates [expression] inside the worker and returns a handle to it.
  Future<JSHandle> evaluateHandle(String expression, {Object? arg});

  /// Fires once, when the worker terminates.
  Stream<Worker> get onClose;

  /// Every console message the worker's script logs.
  ///
  /// The same messages also reach `page.onConsole` (for a dedicated worker)
  /// or `context.onConsole` (for a service worker), as upstream does.
  Stream<ConsoleMessage> get onConsole;

  /// Waits for the worker to terminate.
  Future<Worker> waitForClose({Duration? timeout});
}

class WorkerImpl implements Worker, HandleScope {
  final CoreWorker _coreWorker;

  WorkerImpl(this._coreWorker);

  /// The single wrapper per core worker, so `page.workers` and the `worker`
  /// event hand out the same object.
  factory WorkerImpl.forCore(CoreWorker core) =>
      _wrappers[core] ??= WorkerImpl(core);

  static final _wrappers = Expando<WorkerImpl>();

  @override
  String url() => _coreWorker.url;

  @override
  bool isClosed() => _coreWorker.isClosed;

  @override
  Future<dynamic> evaluate(String expression, {Object? arg}) =>
      withApiName(() async {
        // A string that is not a function ignores the argument, as upstream's.
        if (arg == null || !isFunctionExpression(expression)) {
          return evaluateSerialized(_coreWorker.evaluate, expression);
        }
        return withArgument(
            arg,
            (argJs) => evaluateSerialized(
                _coreWorker.evaluate, '() => ($expression)($argJs)'));
      });

  /// As a frame does: the value is parked in the worker, then taken as a
  /// handle, so a primitive result still produces one.
  @override
  Future<JSHandle> evaluateHandle(String expression, {Object? arg}) =>
      withApiName(() async {
        final key = FrameImpl.newSlotKey();
        Future<void> park(String value) => _coreWorker
            .evaluate('async () => { (globalThis.__pwDartSlots ||= new Map())'
                '.set(${jsonEncode(key)}, await $value); }');
        if (isFunctionExpression(expression)) {
          await withArgument(arg,
              (argJs) => park('($expression)(${arg == null ? '' : argJs})'));
        } else {
          await park('($expression)');
        }
        return takeSlotHandle(key);
      });

  @override
  Future<JSHandle> takeSlotHandle(String key) async {
    final literal = jsonEncode(key);
    final probe = await _coreWorker.evaluate('''
      () => {
        const slots = globalThis.__pwDartSlots;
        const value = slots ? slots.get($literal) : undefined;
        const isObject = (typeof value === 'object' && value !== null) ||
            typeof value === 'function' || typeof value === 'symbol';
        if (!isObject && slots)
          slots.delete($literal);
        return isObject ? { object: true } :
            { object: false, value: ($kEvaluationSerializerSource)(value) };
      }
    ''');
    if (probe is Map && probe['object'] != true) {
      return PrimitiveJSHandle(probe['value'], this);
    }
    final handle = await _coreWorker.evaluateHandle('''
      () => {
        const slots = globalThis.__pwDartSlots;
        const value = slots.get($literal);
        slots.delete($literal);
        return value;
      }
    ''');
    return wrapHandle(handle);
  }

  @override
  JSHandle wrapHandle(CoreJSHandle handle) => JSHandleImpl(handle, scope: this);

  @override
  Stream<Worker> get onClose =>
      _coreWorker.stream<CoreWorker>('close').map((_) => this);

  @override
  Stream<ConsoleMessage> get onConsole => _coreWorker
      .stream<CoreConsoleMessage>('console')
      .map((message) => ConsoleMessageImpl(message));

  @override
  Future<Worker> waitForClose({Duration? timeout}) =>
      waitForStreamEvent('close', onClose, timeout: timeout);
}
