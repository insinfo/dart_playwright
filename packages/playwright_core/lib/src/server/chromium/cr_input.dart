import 'dart:io';

import '../mouse.dart';
import '../keyboard.dart';
import '../mac_editing_commands.dart';
import '../us_keyboard_layout.dart';

/// crInput.ts#_commandsForCode: on macOS the editing shortcuts (Meta+A,
/// Meta+C, Meta+Z, Shift+Meta+ArrowUp...) are NSResponder selectors the
/// embedder applies; a headless Chromium only performs them when the key
/// event carries them as `commands`.
List<String> _commandsForCode(String code, Set<String> modifiers) {
  if (!Platform.isMacOS) return const [];
  return macEditingCommandsFor(modifiers, code)
      // Commands that insert text are not supported.
      .where((c) => !c.startsWith('insert'))
      // Chromium's names have no trailing colon.
      .map((c) => c.substring(0, c.length - 1))
      .toList();
}

/// CDP keyboard event sink (Input.dispatchKeyEvent / Input.insertText).
class CrRawKeyboard implements RawKeyboard {
  final dynamic session;

  CrRawKeyboard(this.session);

  @override
  Future<void> keyDown(
      Set<String> modifiers, KeyDescription d, bool autoRepeat) async {
    await session.send('Input.dispatchKeyEvent', {
      'type': d.text.isNotEmpty ? 'keyDown' : 'rawKeyDown',
      'modifiers': toModifiersMask(modifiers),
      'windowsVirtualKeyCode': d.keyCodeWithoutLocation,
      'code': d.code,
      'commands': _commandsForCode(d.code, modifiers),
      'key': d.key,
      'text': d.text,
      'unmodifiedText': d.text,
      'autoRepeat': autoRepeat,
      'location': d.location,
      'isKeypad': d.location == keypadLocation,
    });
  }

  @override
  Future<void> keyUp(Set<String> modifiers, KeyDescription d) async {
    await session.send('Input.dispatchKeyEvent', {
      'type': 'keyUp',
      'modifiers': toModifiersMask(modifiers),
      'key': d.key,
      'windowsVirtualKeyCode': d.keyCodeWithoutLocation,
      'code': d.code,
      'location': d.location,
    });
  }

  @override
  Future<void> sendText(String text) async {
    await session.send('Input.insertText', {'text': text});
  }
}

/// Chromium mouse events, dispatched with `Input.dispatchMouseEvent`.
class CrRawMouse implements RawMouse {
  final dynamic session;

  CrRawMouse(this.session);

  @override
  Future<void> move(double x, double y,
      {required String button, required int buttons}) async {
    await session.send('Input.dispatchMouseEvent', {
      'type': 'mouseMoved',
      'x': x,
      'y': y,
      'button': button,
      'buttons': buttons,
    });
  }

  @override
  Future<void> down(double x, double y,
      {required String button,
      required int buttons,
      required int clickCount}) async {
    await session.send('Input.dispatchMouseEvent', {
      'type': 'mousePressed',
      'x': x,
      'y': y,
      'button': button,
      'buttons': buttons,
      'clickCount': clickCount,
    });
  }

  @override
  Future<void> up(double x, double y,
      {required String button,
      required int buttons,
      required int clickCount}) async {
    await session.send('Input.dispatchMouseEvent', {
      'type': 'mouseReleased',
      'x': x,
      'y': y,
      'button': button,
      'buttons': buttons,
      'clickCount': clickCount,
    });
  }

  @override
  Future<void> wheel(double x, double y, double deltaX, double deltaY) async {
    await session.send('Input.dispatchMouseEvent', {
      'type': 'mouseWheel',
      'x': x,
      'y': y,
      'deltaX': deltaX,
      'deltaY': deltaY,
      'modifiers': 0,
    });
  }
}

/// Chromium taps: the only engine that wants the raw pair. `touchEnd` must
/// carry no points, and both go out together (crInput.ts:168).
class CrRawTouchscreen implements RawTouchscreen {
  final dynamic session;

  CrRawTouchscreen(this.session);

  @override
  Future<void> tap(double x, double y) async {
    await Future.wait<dynamic>([
      session.send('Input.dispatchTouchEvent', {
        'type': 'touchStart',
        'modifiers': 0,
        'touchPoints': [
          {'x': x, 'y': y}
        ],
      }) as Future<dynamic>,
      session.send('Input.dispatchTouchEvent', {
        'type': 'touchEnd',
        'modifiers': 0,
        'touchPoints': <Map<String, dynamic>>[],
      }) as Future<dynamic>,
    ]);
  }
}
