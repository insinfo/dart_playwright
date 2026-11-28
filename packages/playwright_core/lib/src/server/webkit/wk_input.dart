import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException;
import '../core_page.dart' show CorePage;
import '../mouse.dart';
import '../keyboard.dart';
import '../mac_editing_commands.dart';
import '../us_keyboard_layout.dart';
import 'wk_connection.dart';

/// WebKit modifier bitmask (Shift=1, Control=2, Alt=4, Meta=8).
///
/// Note this differs from the CDP mask used elsewhere.
int _wkModifiersMask(Set<String> modifiers) {
  var mask = 0;
  if (modifiers.contains('Shift')) mask |= 1;
  if (modifiers.contains('Control')) mask |= 2;
  if (modifiers.contains('Alt')) mask |= 4;
  if (modifiers.contains('Meta')) mask |= 8;
  return mask;
}

/// WebKit keyboard event sink.
///
/// Key events are a pageProxy-level command (`Input.dispatchKeyEvent`) while
/// text insertion is a page-target command (`Page.insertText`).
class WkRawKeyboard implements RawKeyboard {
  final WkPageProxySession session;

  WkRawKeyboard(this.session);

  @override
  Future<void> keyDown(
      Set<String> modifiers, KeyDescription d, bool autoRepeat) async {
    // On macOS, WebKit applies editing keys (Backspace, arrows, Enter...)
    // through NSResponder selectors; without them the key is not consumed
    // by the focused editor and can trigger app shortcuts instead.
    final commands = macEditingCommandsFor(modifiers, d.code);
    await session.send('Input.dispatchKeyEvent', {
      'type': 'keyDown',
      'modifiers': _wkModifiersMask(modifiers),
      'windowsVirtualKeyCode': d.keyCode,
      'code': d.code,
      'key': d.key,
      'text': d.text,
      'unmodifiedText': d.text,
      'autoRepeat': autoRepeat,
      if (commands.isNotEmpty) 'macCommands': commands,
      'isKeypad': d.location == keypadLocation,
    });
  }

  @override
  Future<void> keyUp(Set<String> modifiers, KeyDescription d) async {
    await session.send('Input.dispatchKeyEvent', {
      'type': 'keyUp',
      'modifiers': _wkModifiersMask(modifiers),
      'key': d.key,
      'windowsVirtualKeyCode': d.keyCode,
      'code': d.code,
      'isKeypad': d.location == keypadLocation,
    });
  }

  @override
  Future<void> sendText(String text) async {
    await session.sendToTarget('Page.insertText', {'text': text});
  }
}

/// WebKit mouse events. `Input.dispatchMouseEvent` is a pageProxy-level
/// command, not a page-target one.
class WkRawMouse implements RawMouse {
  final WkPageProxySession session;
  CorePage? _page;

  WkRawMouse(this.session);

  /// The page this mouse drives (upstream `RawMouseImpl.setPage`): [wheel]
  /// evaluates in its main frame and reads its context's `isMobile`.
  void setPage(CorePage page) {
    _page = page;
  }

  @override
  Future<void> move(double x, double y,
      {required String button,
      required int buttons,
      Set<String> modifiers = const {}}) async {
    await session.send('Input.dispatchMouseEvent', {
      'type': 'move',
      'button': button,
      'buttons': buttons,
      'x': x,
      'y': y,
      'modifiers': _wkModifiersMask(modifiers),
    });
  }

  @override
  Future<void> down(double x, double y,
      {required String button,
      required int buttons,
      required int clickCount,
      Set<String> modifiers = const {}}) async {
    await session.send('Input.dispatchMouseEvent', {
      'type': 'down',
      'button': button,
      'buttons': buttons,
      'x': x,
      'y': y,
      'modifiers': _wkModifiersMask(modifiers),
      'clickCount': clickCount,
    });
  }

  @override
  Future<void> up(double x, double y,
      {required String button,
      required int buttons,
      required int clickCount,
      Set<String> modifiers = const {}}) async {
    await session.send('Input.dispatchMouseEvent', {
      'type': 'up',
      'button': button,
      'buttons': buttons,
      'x': x,
      'y': y,
      'modifiers': _wkModifiersMask(modifiers),
      'clickCount': clickCount,
    });
  }

  @override
  Future<void> wheel(double x, double y, double deltaX, double deltaY,
      {Set<String> modifiers = const {}}) async {
    final page = _page!;
    if (page.browserContext?.options.isMobile ?? false) {
      throw PlaywrightException(
          'Mouse wheel is not supported in mobile WebKit');
    }
    // Upstream wkInput.ts `wheel`. On macOS the wheel event is hit-tested by
    // the UI-process scrolling tree before it reaches the web process, and
    // that tree only learns about the page's wheel listeners (its event
    // region) in a rendering update. Without one since the listener was
    // added, the event is consumed there: no `wheel` event, no scroll.
    await session.sendToTarget('Page.updateScrollingState');
    // Wheel events hit the compositor first, so wait one frame for it to be
    // synced. This must go through the frame's evaluate, which awaits the
    // promise: WebKit's Runtime.evaluate ignores `awaitPromise` and would
    // hand back the pending Promise at once, skipping the wait. The port has
    // no utility world, so this runs in the main one.
    await page.mainFrame.evaluate('new Promise(requestAnimationFrame)');
    await session.send('Input.dispatchWheelEvent', {
      'x': x,
      'y': y,
      'deltaX': deltaX,
      'deltaY': deltaY,
      'modifiers': _wkModifiersMask(modifiers),
    });
  }
}

/// WebKit taps on the pageProxy session, not the page target.
class WkRawTouchscreen implements RawTouchscreen {
  final WkPageProxySession session;

  WkRawTouchscreen(this.session);

  @override
  Future<void> tap(double x, double y) async {
    await session
        .send('Input.dispatchTapEvent', {'x': x, 'y': y, 'modifiers': 0});
  }
}
