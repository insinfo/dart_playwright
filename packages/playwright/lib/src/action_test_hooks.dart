import 'dart:async';

import 'package:meta/meta.dart';

/// Upstream's `__testHook*` action options, for the specs that need to step
/// into the middle of an action.
///
/// Upstream passes them as untyped extra options (`{ __testHookBeforeStable }
/// as any`); a typed Dart API has nowhere to hide them, so they travel in a
/// zone instead: [runWithActionTestHooks] sets them for every action started
/// inside its body. Not part of the public API: `package:playwright` does
/// not export this library.
@visibleForTesting
class ActionTestHooks {
  /// Called by a pointer action (click, hover, tap, drag...) on every
  /// attempt, after the element was resolved and before its actionability is
  /// checked. Upstream's `__testHookBeforeStable`.
  final FutureOr<void> Function()? beforeStable;

  /// Called by `waitForSelector` after the element was found, before the
  /// handle to it is taken. Upstream's `__testHookBeforeAdoptNode`.
  final FutureOr<void> Function()? beforeAdoptNode;

  /// Fails the action on its first unsuccessful attempt instead of waiting,
  /// with the reason it would have retried for. Upstream's
  /// `__testHookNoAutoWaiting`.
  final bool noAutoWaiting;

  /// Called by a click once its input was dispatched, before it waits for
  /// the navigations it started. Upstream's `__testHookAfterPointerAction`.
  final FutureOr<void> Function()? afterPointerAction;

  const ActionTestHooks(
      {this.beforeStable,
      this.beforeAdoptNode,
      this.noAutoWaiting = false,
      this.afterPointerAction});
}

const _hooksKey = #playwrightActionTestHooks;

/// The hooks set for the action running in this zone, if any.
@internal
ActionTestHooks? get currentActionTestHooks =>
    Zone.current[_hooksKey] as ActionTestHooks?;

/// Runs [body] with [hooks] applied to every action it starts.
@visibleForTesting
Future<T> runWithActionTestHooks<T>(
        ActionTestHooks hooks, Future<T> Function() body) =>
    runZoned(body, zoneValues: {_hooksKey: hooks});
