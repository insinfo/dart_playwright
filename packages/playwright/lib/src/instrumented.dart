import 'dart:async';

import 'package:meta/meta.dart';
import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException;

import 'package:playwright_core/src/server/core_page.dart';

import 'locator.dart' show ElementError, StrictModeViolation;
import 'package:playwright_core/src/server/trace/instrumentation.dart';
import 'package:playwright_core/src/server/trace/trace_events.dart';
import 'package:playwright_core/src/server/trace/trace_utils.dart';

/// Re-exported so `playwright_test` can name an attachment without taking a
/// dependency on `playwright_core` of its own: `step.dart` already imports
/// this file, for the instrumentation it cannot get anywhere else.
export 'package:playwright_core/src/server/trace/instrumentation.dart'
    show CoreCallAttachment;

/// Zone key holding the id of the call currently running.
///
/// A public method that calls another public method (`check` clicks, `clear`
/// fills) must not produce two unrelated rows: the viewer nests them when the
/// inner one carries the outer one's id as `parentId`. A zone value is what
/// survives the `await`s in between and stays correct when two calls run at
/// once, which a plain field would not.
const _callIdKey = #playwrightTraceCallId;

/// Zone key holding the metadata of the call currently running.
///
/// [currentCallMetadata] is the only way in for something that wants to add
/// to a call it did not start — an attachment, today. The id alone would not
/// do: the recorder holds no table of calls by id, on purpose, because a
/// table of every call that ever ran is a leak with a nicer name.
const _metadataKey = #playwrightTraceCallMetadata;

/// The public API call running in this zone, or null outside one.
CoreCallMetadata? get currentCallMetadata =>
    Zone.current[_metadataKey] as CoreCallMetadata?;

/// Reports one public API call to the context's instrumentation and runs it.
///
/// This is where the trace gets its actions. Upstream mints a `CallMetadata`
/// per protocol message because every call crosses a wire; here the calls are
/// plain Dart, so the public API layer is the only place that knows a call
/// happened, and it says so here.
///
/// [type] and [method] are upstream's protocol names (`Frame`/`click`,
/// `Page`/`reload`), not this port's Dart names, because the viewer looks the
/// pair up in its own table to decide what to call the row. An unknown pair
/// still renders — as the bare method name — so a method upstream does not
/// have is not a problem, just a plainer label.
///
/// With nothing listening this costs one boolean check, which is what makes it
/// safe to sprinkle over the API surface.
Future<T> instrumented<T>({
  required CorePage? page,
  required String type,
  required String method,
  Map<String, dynamic>? params,
  String? title,
  required Future<T> Function() body,
}) {
  return withApiName(() => _report(
        page?.browserContext?.instrumentation,
        page: page,
        type: type,
        method: method,
        params: params,
        title: title,
        body: body,
      ));
}

/// Same, for a call that has no page of its own (a context-level one).
Future<T> instrumentedOnContext<T>({
  required CoreInstrumentation? instrumentation,
  required String type,
  required String method,
  Map<String, dynamic>? params,
  String? title,
  required Future<T> Function() body,
}) {
  return withApiName(() => _report(
        instrumentation,
        page: null,
        type: type,
        method: method,
        params: params,
        title: title,
        body: body,
      ));
}

/// Zone key holding the name of the public API call running
/// (`page.goto`), set by the outermost one.
const _apiNameKey = #playwrightApiName;

/// The errors already named after a call: an error shared by several waiters
/// (a page that closed) must not collect one prefix per waiter.
final Expando<bool> _named = Expando<bool>('playwright.apiName');

/// channelOwner.ts#_wrapApiCall: the outermost public call names the
/// errors that escape it, `page.goto: Timeout 30000ms exceeded.`. Inner
/// calls (a `check` that clicks) leave the name to it.
Future<T> withApiName<T>(Future<T> Function() body) {
  if (Zone.current[_apiNameKey] != null) return body();
  final apiName = apiNameFromStack(StackTrace.current);
  if (apiName == null) return body();
  return runZoned(() async {
    try {
      return await body();
    } on PlaywrightException catch (error) {
      if (_named[error] != true) {
        _named[error] = true;
        // Upstream's message of an error the page side raised starts with
        // `Error: `, which these print in front instead.
        final inner = error is ElementError || error is StrictModeViolation
            ? 'Error: ${error.message}'
            : error.message;
        error.message = '$apiName: $inner';
      }
      // channelOwner.ts#_wrapApiCall: the error's stack is the caller's,
      // the frames that led to the API call, not the engine's event handler
      // that happened to fail it. The current stack carries the awaiters.
      Error.throwWithStackTrace(error, StackTrace.current);
    }
  }, zoneValues: {_apiNameKey: apiName});
}

/// The public call at the bottom of this library's frames in [stack], in
/// upstream's notation: `PageImpl.goto` is `page.goto`, `continue_` is
/// `continue`. Null when the frames carry no names (an obfuscated build).
@visibleForTesting
String? apiNameFromStack(StackTrace stack) {
  String? outermost;
  for (final line in stack.toString().split('\n')) {
    final match = _frame.firstMatch(line);
    if (match == null) continue;
    final member = match.group(1)!;
    final location = match.group(2)!;
    if (location.startsWith('dart:')) continue;
    if (!location.startsWith('package:playwright/')) {
      if (outermost != null) break;
      continue;
    }
    outermost = member;
  }
  if (outermost == null) return null;
  // `PageImpl.goto.<anonymous closure>` and the like.
  final parts = outermost.split('.');
  if (parts.length < 2) return null;
  var type = parts[0];
  var method = parts[1];
  if (type.startsWith('_') ||
      method.startsWith('_') ||
      method.startsWith('<')) {
    return null;
  }
  if (type.endsWith('Impl')) type = type.substring(0, type.length - 4);
  if (method.endsWith('_')) method = method.substring(0, method.length - 1);
  return '${_lowerFirst(type)}.$method';
}

/// `#3      PageImpl.goto (package:playwright/src/page.dart:951:7)`.
final _frame = RegExp(r'^#\d+\s+(\S+(?: \S+)*?) \((\S+?):\d+(?::\d+)?\)\s*$');

String _lowerFirst(String name) {
  // `APIRequestContext` is upstream's `apiRequestContext`, `JSHandle` its
  // `jsHandle`: the leading capitals go down together.
  final upper = RegExp('^[A-Z]+').firstMatch(name)?.group(0) ?? '';
  if (upper.length <= 1 || upper.length == name.length) {
    return name[0].toLowerCase() + name.substring(1);
  }
  final keep = upper.length - 1;
  return name.substring(0, keep).toLowerCase() + name.substring(keep);
}

Future<T> _report<T>(
  CoreInstrumentation? instrumentation, {
  required CorePage? page,
  required String type,
  required String method,
  Map<String, dynamic>? params,
  String? title,
  required Future<T> Function() body,
}) {
  if (instrumentation == null || !instrumentation.hasListeners) return body();

  final metadata = CoreCallMetadata(
    type: type,
    method: method,
    title: title,
    params: params,
    page: page,
    parentId: Zone.current[_callIdKey] as String?,
    stack: instrumentation.captureStacks ? captureStack() : null,
  );

  return runZoned(() async {
    await instrumentation.onBeforeCall(metadata);
    try {
      final result = await body();
      metadata.endTime = TraceClock.monotonicTime();
      await instrumentation.onAfterCall(metadata);
      return result;
    } catch (error, stackTrace) {
      metadata.endTime = TraceClock.monotonicTime();
      metadata.error = (
        message: _messageOf(error),
        name: error.runtimeType.toString(),
        stack: stackTrace.toString(),
      );
      // The `after` event has to be written even when the call threw — that
      // red row is the whole reason someone opens a trace.
      await instrumentation.onAfterCall(metadata);
      rethrow;
    }
  }, zoneValues: {_callIdKey: metadata.id, _metadataKey: metadata});
}

/// `Exception: boom` reads badly in the viewer's error row; `boom` is what the
/// reader wants, with the class name already carried separately.
String _messageOf(Object error) {
  final text = error.toString();
  final name = error.runtimeType.toString();
  if (text.startsWith('$name: ')) return text.substring(name.length + 2);
  return text;
}
