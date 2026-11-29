import 'dart:io';

import '../mouse.dart';
import '../keyboard.dart';
import '../mac_editing_commands.dart';
import '../us_keyboard_layout.dart';
import 'cr_drag_drop.dart';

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

/// CDP's modifier bitmask (Alt=1, Control=2, Meta=4, Shift=8).
int _crModifiersMask(Set<String> modifiers) {
  var mask = 0;
  if (modifiers.contains('Alt')) mask |= 1;
  if (modifiers.contains('Control')) mask |= 2;
  if (modifiers.contains('Meta')) mask |= 4;
  if (modifiers.contains('Shift')) mask |= 8;
  return mask;
}

/// CDP keyboard event sink (Input.dispatchKeyEvent / Input.insertText).
class CrRawKeyboard implements RawKeyboard {
  final dynamic session;

  /// The page's drag manager: Escape cancels the drag in progress.
  final CrDragManager? dragManager;

  CrRawKeyboard(this.session, {this.dragManager});

  @override
  Future<void> keyDown(
      Set<String> modifiers, KeyDescription d, bool autoRepeat) async {
    if (d.code == 'Escape' && await (dragManager?.cancelDrag() ?? false)) {
      return;
    }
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

  /// The page's drag manager, which takes over a move that starts an HTML5
  /// drag (see [CrDragManager]). Without one the browser is left alone.
  final CrDragManager? dragManager;

  CrRawMouse(this.session, {this.dragManager});

  @override
  Future<void> move(double x, double y,
      {required String button,
      required int buttons,
      Set<String> modifiers = const {}}) async {
    Future<void> actualMove() async {
      await session.send('Input.dispatchMouseEvent', {
        'type': 'mouseMoved',
        'x': x,
        'y': y,
        'button': button,
        'buttons': buttons,
        'modifiers': _crModifiersMask(modifiers),
        // crInput.ts: a pressed button is a pressure of 0.5.
        'force': buttons != 0 ? 0.5 : 0,
      });
    }

    final manager = dragManager;
    if (manager == null) return actualMove();
    await manager.interceptDragCausedByMove(
        x, y, button, _crModifiersMask(modifiers), actualMove);
  }

  @override
  Future<void> down(double x, double y,
      {required String button,
      required int buttons,
      required int clickCount,
      Set<String> modifiers = const {}}) async {
    // During a drag the press already happened: the browser is not told.
    if (dragManager?.isDragging ?? false) return;
    await session.send('Input.dispatchMouseEvent', {
      'type': 'mousePressed',
      'x': x,
      'y': y,
      'button': button,
      'buttons': buttons,
      'modifiers': _crModifiersMask(modifiers),
      // crInput.ts: a pressed button is a pressure of 0.5.
      'force': buttons != 0 ? 0.5 : 0,
      'clickCount': clickCount,
    });
  }

  @override
  Future<void> up(double x, double y,
      {required String button,
      required int buttons,
      required int clickCount,
      Set<String> modifiers = const {}}) async {
    final manager = dragManager;
    if (manager != null && manager.isDragging) {
      await manager.drop(x, y, _crModifiersMask(modifiers));
      return;
    }
    await session.send('Input.dispatchMouseEvent', {
      'type': 'mouseReleased',
      'x': x,
      'y': y,
      'button': button,
      'buttons': buttons,
      'modifiers': _crModifiersMask(modifiers),
      'clickCount': clickCount,
    });
  }

  @override
  Future<void> wheel(double x, double y, double deltaX, double deltaY,
      {Set<String> modifiers = const {}}) async {
    await session.send('Input.dispatchMouseEvent', {
      'type': 'mouseWheel',
      'x': x,
      'y': y,
      'deltaX': deltaX,
      'deltaY': deltaY,
      'modifiers': _crModifiersMask(modifiers),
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
