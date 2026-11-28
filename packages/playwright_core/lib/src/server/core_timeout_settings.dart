// Derived from Playwright (https://github.com/microsoft/playwright),
// Copyright (c) Microsoft Corporation, licensed under the Apache License,
// Version 2.0. Ported to Dart and modified; the modifications are summarized
// in the NOTICE file of this package.
//
// Upstream source: packages/playwright-core/src/client/timeoutSettings.ts.

/// The default timeout of every action and navigation when nobody set one.
const Duration kDefaultPlaywrightTimeout = Duration(seconds: 30);

/// The default timeouts of a context or a page.
///
/// Port of upstream's `TimeoutSettings`. A page's settings have the
/// context's as parent, so `context.setDefaultTimeout` reaches every page that
/// did not set its own, and a page's own setting wins over the context's.
///
/// [Duration.zero] means "no timeout", as `0` does upstream; the `OrNull`
/// accessors translate it into the `null` the waiters of this port take for
/// "wait forever".
class CoreTimeoutSettings {
  /// Resolves the parent lazily: a page learns its context after it is built.
  final CoreTimeoutSettings? Function()? _parent;

  Duration? _defaultTimeout;
  Duration? _defaultNavigationTimeout;

  CoreTimeoutSettings({CoreTimeoutSettings? Function()? parent})
      : _parent = parent;

  /// What `setDefaultTimeout` stored, or null when it never ran (or was
  /// reset with null).
  Duration? get defaultTimeout => _defaultTimeout;

  /// What `setDefaultNavigationTimeout` stored, or null.
  Duration? get defaultNavigationTimeout => _defaultNavigationTimeout;

  void setDefaultTimeout(Duration? timeout) {
    if (timeout != null && timeout.isNegative) {
      throw ArgumentError.value(timeout, 'timeout', 'Must not be negative');
    }
    _defaultTimeout = timeout;
  }

  void setDefaultNavigationTimeout(Duration? timeout) {
    if (timeout != null && timeout.isNegative) {
      throw ArgumentError.value(timeout, 'timeout', 'Must not be negative');
    }
    _defaultNavigationTimeout = timeout;
  }

  /// The timeout of an action: [explicit] when given, else this object's
  /// default, else the parent's, else [kDefaultPlaywrightTimeout].
  Duration timeout([Duration? explicit]) {
    if (explicit != null) return explicit;
    final own = _defaultTimeout;
    if (own != null) return own;
    final parent = _parent?.call();
    if (parent != null) return parent.timeout();
    return kDefaultPlaywrightTimeout;
  }

  /// The timeout of a navigation: [explicit], else the navigation default,
  /// else the action default, else the parent's, else
  /// [kDefaultPlaywrightTimeout] — upstream's order.
  Duration navigationTimeout([Duration? explicit]) {
    if (explicit != null) return explicit;
    final navigation = _defaultNavigationTimeout;
    if (navigation != null) return navigation;
    final own = _defaultTimeout;
    if (own != null) return own;
    final parent = _parent?.call();
    if (parent != null) return parent.navigationTimeout();
    return kDefaultPlaywrightTimeout;
  }

  /// [timeout], with [Duration.zero] turned into null ("wait forever").
  Duration? timeoutOrNull([Duration? explicit]) => _orNull(timeout(explicit));

  /// [navigationTimeout], with [Duration.zero] turned into null.
  Duration? navigationTimeoutOrNull([Duration? explicit]) =>
      _orNull(navigationTimeout(explicit));

  static Duration? _orNull(Duration value) =>
      value == Duration.zero ? null : value;
}
