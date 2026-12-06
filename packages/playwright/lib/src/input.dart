// `page.keyboard`, `page.mouse` e `page.touchscreen` do lado publico: cada
// chamada vira uma acao do trace, como no upstream (`client/input.ts` manda
// `Page.keyboardPress`, `Page.mouseMove`... pelo canal da pagina). Os
// objetos do core continuam fazendo o trabalho; as acoes internas (o
// `locator.press`, o clique de um `click()`) usam os do core direto e nao
// aparecem duas vezes.
import 'package:playwright_core/src/server/core_page.dart' show CorePage;
import 'package:playwright_core/src/server/keyboard.dart';
import 'package:playwright_core/src/server/mouse.dart';

import 'instrumented.dart';

Future<T> _call<T>(CorePage page, String method, Map<String, dynamic> params,
        Future<T> Function() body,
        {({double x, double y}) Function()? point}) =>
    instrumented(
        page: page,
        type: 'Page',
        method: method,
        params: {
          for (final entry in params.entries)
            if (entry.value != null) entry.key: entry.value,
        },
        body: () {
          // pageDispatcher.ts: `progress.metadata.point`, where the pointer
          // acted, which the viewer marks on the snapshot.
          if (point != null) currentCallMetadata?.point = point();
          return body();
        });

class KeyboardImpl implements Keyboard {
  final CorePage _page;
  final Keyboard _core;

  KeyboardImpl(this._page, this._core);

  @override
  Set<String> get modifiers => _core.modifiers;

  @override
  Future<void> down(String key) =>
      _call(_page, 'keyboardDown', {'key': key}, () => _core.down(key));

  @override
  Future<void> up(String key) =>
      _call(_page, 'keyboardUp', {'key': key}, () => _core.up(key));

  @override
  Future<void> insertText(String text) => _call(_page, 'keyboardInsertText',
      {'text': text}, () => _core.insertText(text));

  @override
  Future<void> press(String key, {Duration? delay}) => _call(
      _page,
      'keyboardPress',
      {'key': key, 'delay': delay?.inMilliseconds},
      () => _core.press(key, delay: delay));

  @override
  Future<void> type(String text, {Duration? delay}) => _call(
      _page,
      'keyboardType',
      {'text': text, 'delay': delay?.inMilliseconds},
      () => _core.type(text, delay: delay));

  @override
  Future<List<String>> ensureModifiers(List<String> modifiers) =>
      _core.ensureModifiers(modifiers);
}

class MouseImpl implements Mouse {
  final CorePage _page;
  final Mouse _core;

  MouseImpl(this._page, this._core);

  /// Where the mouse is now: the point of a `down`, `up` or `wheel`.
  ({double x, double y}) _current() => (x: _core.x, y: _core.y);

  @override
  double get x => _core.x;

  @override
  double get y => _core.y;

  @override
  Future<T> exclusive<T>(Future<T> Function() body) => _core.exclusive(body);

  @override
  Future<void> move(double x, double y, {int steps = 1}) => _call(
      _page,
      'mouseMove',
      {'x': x, 'y': y, 'steps': steps},
      () => _core.move(x, y, steps: steps),
      point: () => (x: x, y: y));

  @override
  Future<void> down({String button = 'left', int clickCount = 1}) => _call(
      _page,
      'mouseDown',
      {'button': button, 'clickCount': clickCount},
      () => _core.down(button: button, clickCount: clickCount),
      point: _current);

  @override
  Future<void> up({String button = 'left', int clickCount = 1}) => _call(
      _page,
      'mouseUp',
      {'button': button, 'clickCount': clickCount},
      () => _core.up(button: button, clickCount: clickCount),
      point: _current);

  @override
  Future<void> click(double x, double y,
          {String button = 'left',
          int clickCount = 1,
          Duration? delay,
          int? steps}) =>
      _call(
          _page,
          'mouseClick',
          {
            'x': x,
            'y': y,
            'button': button,
            'clickCount': clickCount,
            'delay': delay?.inMilliseconds,
            'steps': steps,
          },
          () => _core.click(x, y,
              button: button,
              clickCount: clickCount,
              delay: delay,
              steps: steps),
          point: () => (x: x, y: y));

  // Upstream's `mouse.dblclick` is `mouseClick` with two clicks.
  @override
  Future<void> dblclick(double x, double y,
          {String button = 'left', Duration? delay}) =>
      _call(
          _page,
          'mouseClick',
          {
            'x': x,
            'y': y,
            'button': button,
            'clickCount': 2,
            'delay': delay?.inMilliseconds,
          },
          () => _core.dblclick(x, y, button: button, delay: delay),
          point: () => (x: x, y: y));

  @override
  Future<void> wheel(double deltaX, double deltaY) => _call(_page, 'mouseWheel',
      {'deltaX': deltaX, 'deltaY': deltaY}, () => _core.wheel(deltaX, deltaY),
      point: _current);
}

class TouchscreenImpl implements Touchscreen {
  final CorePage _page;
  final Touchscreen _core;

  TouchscreenImpl(this._page, this._core);

  @override
  Future<void> tap(double x, double y) =>
      _call(_page, 'touchscreenTap', {'x': x, 'y': y}, () => _core.tap(x, y),
          point: () => (x: x, y: y));
}
