import 'package:playwright_core/src/server/core_browser.dart';
import 'package:playwright_core/src/server/core_page.dart';

/// The 30 seconds upstream uses when nobody set a default.
const Duration kDefaultTimeout = Duration(seconds: 30);

/// What a zero timeout turns into.
///
/// Upstream reads `timeout: 0` as "no timeout at all". The waits in this port
/// are deadline based, so "forever" is spelled as a deadline nobody reaches.
const Duration _noTimeout = Duration(days: 365);

/// Upstream's `TimeoutSettings`: the default timeout of actions and of
/// navigations, with a page inheriting from its context.
///
/// A page's settings fall back to its context's, and the context's to
/// [kDefaultTimeout]; `setDefaultNavigationTimeout` wins over
/// `setDefaultTimeout` for navigations, exactly as upstream orders them.
///
/// [Duration.zero] means "no timeout", as `0` does upstream.
class TimeoutSettings {
  final TimeoutSettings? _parent;
  Duration? _defaultTimeout;
  Duration? _defaultNavigationTimeout;

  TimeoutSettings([this._parent]);

  void setDefaultTimeout(Duration? timeout) => _defaultTimeout = timeout;

  void setDefaultNavigationTimeout(Duration? timeout) =>
      _defaultNavigationTimeout = timeout;

  ({Duration? timeout, Duration? navigation})? _suspended;

  /// Turns both defaults off (to "no timeout") until [resume], as upstream's
  /// `page.pause()` does for the length of the pause.
  void suspend() {
    _suspended ??=
        (timeout: _defaultTimeout, navigation: _defaultNavigationTimeout);
    _defaultTimeout = Duration.zero;
    _defaultNavigationTimeout = Duration.zero;
  }

  /// Restores the defaults [suspend] turned off.
  void resume() {
    final saved = _suspended;
    if (saved == null) return;
    _suspended = null;
    _defaultTimeout = saved.timeout;
    _defaultNavigationTimeout = saved.navigation;
  }

  /// The default set here or on the parent, ignoring the built-in one.
  Duration? get _ownTimeout => _defaultTimeout ?? _parent?._ownTimeout;

  Duration? get _ownNavigationTimeout =>
      _defaultNavigationTimeout ?? _parent?._ownNavigationTimeout;

  /// The timeout of an action: [explicit] when given, else the default.
  Duration timeout([Duration? explicit]) =>
      _effective(explicit ?? _ownTimeout ?? kDefaultTimeout);

  /// The timeout of a navigation: [explicit] when given, else the navigation
  /// default, else the action default.
  Duration navigationTimeout([Duration? explicit]) => _effective(
      explicit ?? _ownNavigationTimeout ?? _ownTimeout ?? kDefaultTimeout);

  static Duration _effective(Duration timeout) =>
      timeout == Duration.zero ? _noTimeout : timeout;
}

final Expando<TimeoutSettings> _contextSettings =
    Expando<TimeoutSettings>('playwright.contextTimeouts');
final Expando<TimeoutSettings> _pageSettings =
    Expando<TimeoutSettings>('playwright.pageTimeouts');

/// The timeout settings of [context], created on first use.
///
/// `BrowserContext.setDefaultTimeout` belongs here: every page of the context
/// reads through to it.
TimeoutSettings timeoutSettingsForContext(CoreBrowserContext context) =>
    _contextSettings[context] ??= TimeoutSettings();

/// The timeout settings of [page], whose parent is its context's.
TimeoutSettings timeoutSettingsForPage(CorePage page) {
  final existing = _pageSettings[page];
  if (existing != null) return existing;
  final context = page.browserContext;
  return _pageSettings[page] = TimeoutSettings(
      context == null ? null : timeoutSettingsForContext(context));
}
