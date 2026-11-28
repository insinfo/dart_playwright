import '../mouse.dart';
import 'ff_connection.dart';
import '../keyboard.dart';
import '../us_keyboard_layout.dart';

/// ffInput.ts#kFirefoxKeyOverrides: Firefox has AudioVolume* as `key`
/// values, but a synthesized volume key needs Firefox's own `code` and
/// `keyCode` (Volume*, 181-183), or nsITextInputProcessor rejects it.
const _firefoxKeyOverrides = <String, ({String code, int keyCode})>{
  'AudioVolumeMute': (code: 'VolumeMute', keyCode: 181),
  'AudioVolumeDown': (code: 'VolumeDown', keyCode: 182),
  'AudioVolumeUp': (code: 'VolumeUp', keyCode: 183),
};

/// Juggler's modifier bitmask (Alt=1, Control=2, Shift=4, Meta=8).
int _ffModifiersMask(Set<String> modifiers) {
  var mask = 0;
  if (modifiers.contains('Alt')) mask |= 1;
  if (modifiers.contains('Control')) mask |= 2;
  if (modifiers.contains('Shift')) mask |= 4;
  if (modifiers.contains('Meta')) mask |= 8;
  return mask;
}

/// Juggler keyboard event sink (Page.dispatchKeyEvent / Page.insertText).
class FfRawKeyboard implements RawKeyboard {
  final dynamic session;

  FfRawKeyboard(this.session);

  @override
  Future<void> keyDown(
      Set<String> modifiers, KeyDescription d, bool autoRepeat) async {
    // Firefox figures out Enter by itself, so '\r' text is dropped.
    final text = d.text == '\r' ? '' : d.text;
    final override = _firefoxKeyOverrides[d.key];
    await session.send('Page.dispatchKeyEvent', {
      'type': 'keydown',
      'keyCode': override?.keyCode ?? d.keyCodeWithoutLocation,
      'code': override?.code ?? d.code,
      'key': d.key,
      'repeat': autoRepeat,
      'location': d.location,
      'text': text,
    });
  }

  @override
  Future<void> keyUp(Set<String> modifiers, KeyDescription d) async {
    final override = _firefoxKeyOverrides[d.key];
    await session.send('Page.dispatchKeyEvent', {
      'type': 'keyup',
      'key': d.key,
      'keyCode': override?.keyCode ?? d.keyCodeWithoutLocation,
      'code': override?.code ?? d.code,
      'location': d.location,
      'repeat': false,
    });
  }

  @override
  Future<void> sendText(String text) async {
    await session.send('Page.insertText', {'text': text});
  }
}

/// Firefox (Juggler) mouse events, dispatched with `Page.dispatchMouseEvent`.
///
/// Juggler numbers the buttons (0 left, 1 middle, 2 right) and wants integer
/// coordinates, unlike CDP.
class FfRawMouse implements RawMouse {
  final FfSession session;

  FfRawMouse(this.session);

  static const Map<String, int> _buttonCode = {
    'none': 0,
    'left': 0,
    'middle': 1,
    'right': 2,
  };

  @override
  Future<void> move(double x, double y,
      {required String button,
      required int buttons,
      Set<String> modifiers = const {}}) async {
    await session.send('Page.dispatchMouseEvent', {
      'type': 'mousemove',
      'button': _buttonCode[button] ?? 0,
      'buttons': buttons,
      'x': x.floor(),
      'y': y.floor(),
      'modifiers': _ffModifiersMask(modifiers),
    });
  }

  @override
  Future<void> down(double x, double y,
      {required String button,
      required int buttons,
      required int clickCount,
      Set<String> modifiers = const {}}) async {
    await session.send('Page.dispatchMouseEvent', {
      'type': 'mousedown',
      'button': _buttonCode[button] ?? 0,
      'buttons': buttons,
      'x': x.floor(),
      'y': y.floor(),
      'modifiers': _ffModifiersMask(modifiers),
      'clickCount': clickCount,
    });
  }

  @override
  Future<void> up(double x, double y,
      {required String button,
      required int buttons,
      required int clickCount,
      Set<String> modifiers = const {}}) async {
    await session.send('Page.dispatchMouseEvent', {
      'type': 'mouseup',
      'button': _buttonCode[button] ?? 0,
      'buttons': buttons,
      'x': x.floor(),
      'y': y.floor(),
      'modifiers': _ffModifiersMask(modifiers),
      'clickCount': clickCount,
    });
  }

  @override
  Future<void> wheel(double x, double y, double deltaX, double deltaY,
      {Set<String> modifiers = const {}}) async {
    await session.send('Page.dispatchWheelEvent', {
      'x': x.floor(),
      'y': y.floor(),
      'deltaX': deltaX,
      'deltaY': deltaY,
      'deltaZ': 0,
      'modifiers': _ffModifiersMask(modifiers),
    });
  }
}

/// Firefox taps through a single high-level Juggler command. `modifiers` is
/// required here, unlike the other two.
class FfRawTouchscreen implements RawTouchscreen {
  final FfSession session;

  FfRawTouchscreen(this.session);

  @override
  Future<void> tap(double x, double y) async {
    await session
        .send('Page.dispatchTapEvent', {'x': x, 'y': y, 'modifiers': 0});
  }
}
