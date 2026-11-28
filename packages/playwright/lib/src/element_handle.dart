import 'dart:convert';

import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException, TimeoutException;
import 'package:playwright_core/src/server/core_element_handle.dart';

import 'frame.dart';
import 'js_handle.dart';
import 'locator.dart';

/// Represents an in-page DOM element.
///
/// Upstream recommends [Locator] over handles: a handle points at one element
/// and goes stale when the DOM changes, while a locator re-resolves on every
/// use. The handle API exists because upstream has it and because some
/// operations (frame ownership, for one) are naturally expressed on a node.
abstract class ElementHandle extends JSHandle {
  /// Gets the text content of the element.
  Future<String> textContent();

  /// The rendered inner text.
  Future<String> innerText();

  /// The inner HTML.
  Future<String> innerHTML();

  /// The value of an input/textarea/select.
  Future<String> inputValue();

  /// An attribute value, or null when absent.
  Future<String?> getAttribute(String name);

  /// Clicks the element.
  Future<void> click();

  /// Fills the element.
  Future<void> fill(String value);

  /// Focuses the element.
  Future<void> focus();

  /// Scrolls the element into view if needed.
  Future<void> scrollIntoViewIfNeeded();

  /// The element's box in its own frame's viewport, or null when not rendered.
  Future<BoundingBox?> boundingBox();

  Future<bool> isVisible();
  Future<bool> isHidden();
  Future<bool> isEnabled();
  Future<bool> isDisabled();
  Future<bool> isEditable();
  Future<bool> isChecked();

  /// The frame this element owns, when it is an `iframe`/`frame`.
  Future<Frame?> contentFrame();

  /// The frame this element belongs to, when known.
  Frame? ownerFrame();
}

class ElementHandleImpl extends JSHandleImpl implements ElementHandle {
  final CoreElementHandle _coreElementHandle;
  final FrameImpl? _frame;

  ElementHandleImpl(this._coreElementHandle, {FrameImpl? frame})
      : _frame = frame,
        super(_coreElementHandle);

  @override
  Future<String> textContent() => _coreElementHandle.textContent();

  @override
  Future<String> innerText() async => (await evaluate('''(el) => {
        if (el.namespaceURI !== 'http://www.w3.org/1999/xhtml')
          throw new Error('Node is not an HTMLElement');
        return el.innerText;
      }'''))?.toString() ?? '';

  @override
  Future<String> innerHTML() async =>
      (await evaluate('(el) => el.innerHTML'))?.toString() ?? '';

  @override
  Future<String> inputValue() async => (await evaluate('''(el) => {
        if (!['INPUT', 'TEXTAREA', 'SELECT'].includes(el.nodeName))
          throw new Error('Node is not an <input>, <textarea> or <select> element');
        return el.value;
      }'''))?.toString() ?? '';

  @override
  Future<String?> getAttribute(String name) async {
    final result =
        await evaluate('(el) => el.getAttribute(${jsonEncode(name)})');
    return result as String?;
  }

  static int _nextToken = 0;

  /// Runs [body] with a JS expression that evaluates to this element inside
  /// its frame.
  ///
  /// The engine-level input helpers take a resolver expression, as a locator
  /// hands them; a handle has no selector, so the element is parked in a
  /// page-side map for the duration of the action and the expression reads it
  /// back from there.
  Future<T> _withResolver<T>(Future<T> Function(String resolver) body) async {
    final token = ++_nextToken;
    await evaluate('(el) => { (window.__pwHandles = window.__pwHandles || '
        'new Map()).set($token, el); }');
    try {
      return await body(
          '(window.__pwHandles && window.__pwHandles.get($token))');
    } finally {
      await evaluate('(el) => { window.__pwHandles && '
              'window.__pwHandles.delete($token); }')
          .catchError((Object _) => null);
    }
  }

  /// Upstream's ElementHandle._retryAction for a handle: waits for [states],
  /// failing at once when the element is gone, since a handle cannot be
  /// re-resolved the way a selector can.
  Future<void> _waitForStates(String resolver, List<String> states,
      {Duration timeout = const Duration(seconds: 30)}) async {
    final frame = _frame!.coreFrame;
    final deadline = DateTime.now().add(timeout);
    Object? last;
    while (true) {
      final result = await frame.evaluateInjected('''
        () => {
          const el = $resolver;
          if (!el || !el.isConnected) return 'error:notconnected';
          return window.__pwDart.checkStates(el, ${jsonEncode(states)});
        }
      ''');
      if (result == null) return;
      if (result == 'error:notconnected' || result == 'attached') {
        throw PlaywrightException('Element is not attached to the DOM');
      }
      last = result;
      if (!DateTime.now().isBefore(deadline)) {
        throw TimeoutException(
            'Timeout ${timeout.inMilliseconds}ms exceeded: element is not '
            '$last',
            timeout: timeout);
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  @override
  Future<void> click() async {
    final frame = _frame;
    if (frame == null) return _coreElementHandle.click();
    await _withResolver((resolver) async {
      await _waitForStates(
          resolver, const ['visible', 'stable', 'enabled', 'receivesEvents']);
      await frame.coreFrame.page.clickTarget(frame.coreFrame, resolver);
    });
  }

  @override
  Future<void> fill(String value) async {
    final frame = _frame;
    if (frame == null) return _coreElementHandle.fill(value);
    await _withResolver((resolver) async {
      await _waitForStates(resolver, const ['visible', 'enabled', 'editable']);
      final result = await frame.coreFrame.evaluateInjected('''
        () => {
          try {
            return { value: window.__pwDart.fill($resolver, ${jsonEncode(value)}) };
          } catch (e) {
            return { error: e.message };
          }
        }
      ''') as Map;
      if (result['error'] != null) {
        throw PlaywrightException('${result['error']}');
      }
      if (result['value'] != 'needsinput') return;
      final page = frame.coreFrame.page;
      if (value.isNotEmpty) {
        await page.keyboard.insertText(value);
      } else {
        await page.keyboard.press('Delete');
      }
    });
  }

  @override
  Future<void> focus() async {
    final frame = _frame;
    if (frame == null) return _coreElementHandle.focus();
    await _withResolver((resolver) async {
      final connected = await frame.coreFrame.evaluateInjected(
          '() => { const el = $resolver; return !!el && el.isConnected; }');
      if (connected != true) {
        throw PlaywrightException('Element is not attached to the DOM');
      }
      await frame.coreFrame.page.focusTarget(frame.coreFrame, resolver);
    });
  }

  @override
  Future<void> scrollIntoViewIfNeeded() async {
    await evaluate(
        "(el) => el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' })");
  }

  @override
  Future<BoundingBox?> boundingBox() async {
    // Upstream answers from the protocol: null for an element with no
    // boxes (display: none), and the top-level viewport as the origin, so a
    // box inside an iframe is shifted by every owning iframe's content box.
    final result = await evaluate('''
      (el) => {
        if (!el.isConnected || el.getClientRects().length === 0)
          return null;
        const rect = el.getBoundingClientRect();
        let x = rect.x, y = rect.y;
        let win = el.ownerDocument.defaultView;
        while (win && win !== win.parent) {
          let owner = null;
          try { owner = win.frameElement; } catch (e) { break; }
          if (!owner) break;
          const ownerRect = owner.getBoundingClientRect();
          const style = owner.ownerDocument.defaultView.getComputedStyle(owner);
          x += ownerRect.x + (parseFloat(style.borderLeftWidth) || 0) + (parseFloat(style.paddingLeft) || 0);
          y += ownerRect.y + (parseFloat(style.borderTopWidth) || 0) + (parseFloat(style.paddingTop) || 0);
          win = win.parent;
        }
        return { x, y, width: rect.width, height: rect.height };
      }
    ''');
    if (result is! Map) return null;
    return BoundingBox(
      (result['x'] as num).toDouble(),
      (result['y'] as num).toDouble(),
      (result['width'] as num).toDouble(),
      (result['height'] as num).toDouble(),
    );
  }

  @override
  Future<bool> isVisible() async =>
      await evaluate(
          '(el) => window.__pwDart.elementState(el, "visible").matches') ==
      true;

  @override
  Future<bool> isHidden() async => !await isVisible();

  @override
  Future<bool> isEnabled() async =>
      await evaluate(
          '(el) => window.__pwDart.elementState(el, "enabled").matches') ==
      true;

  @override
  Future<bool> isDisabled() async => !await isEnabled();

  @override
  Future<bool> isEditable() async => await evaluate('''
        (el) => {
          try {
            return window.__pwDart.elementState(el, "editable").matches;
          } catch (e) {
            return false;
          }
        }
      ''') == true;

  @override
  Future<bool> isChecked() async =>
      await evaluate(
          '(el) => window.__pwDart.elementState(el, "checked").matches') ==
      true;

  @override
  Future<Frame?> contentFrame() async {
    final frame = _frame;
    if (frame == null) return null;
    final child = await frame.coreFrame.page.contentFrame(_coreElementHandle);
    if (child == null) return null;
    return FrameImpl(child, frame.page());
  }

  @override
  Frame? ownerFrame() => _frame;
}
