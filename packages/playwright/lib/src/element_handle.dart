import 'dart:convert';

import 'package:playwright_core/src/server/core_element_handle.dart';
import 'package:playwright_core/src/server/selectors.dart';
import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException, PlaywrightTimeoutException;

import 'frame.dart';
import 'js_handle.dart';
import 'locator.dart';
import 'page.dart' show PageImpl;
import 'timeout_settings.dart';

/// Represents an in-page DOM element.
///
/// Upstream recommends [Locator] over handles: a handle points at one element
/// and goes stale when the DOM changes, while a locator re-resolves on every
/// use. The handle API exists because upstream has it and because some
/// operations (frame ownership, for one) are naturally expressed on a node.
///
/// The actions (click, fill, check...) run the same actionability checks a
/// locator does, against this one element. When the element has left the
/// DOM they fail at once with [ElementNotAttachedError] instead of waiting,
/// as upstream's do.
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

  // ---------------------------------------------------------------- query

  /// The first element matching [selector] inside this one, or null.
  ///
  /// Upstream's `elementHandle.$()`.
  Future<ElementHandle?> querySelector(String selector);

  /// Every element matching [selector] inside this one.
  ///
  /// Upstream's `elementHandle.$$()`.
  Future<List<ElementHandle>> querySelectorAll(String selector);

  /// Evaluate [expression] with the first element matching [selector]
  /// inside this one; throws when there is none. Upstream's `$eval`.
  Future<dynamic> evalOnSelector(String selector, String expression,
      {Object? arg, EvaluationWorld? world});

  /// Evaluate [expression] with the array of elements matching [selector]
  /// inside this one. Upstream's `$$eval`.
  Future<dynamic> evalOnSelectorAll(String selector, String expression,
      {Object? arg, EvaluationWorld? world});

  /// Wait until [selector], resolved inside this element, reaches [state].
  ///
  /// Returns a handle for the attached/visible states and null for
  /// detached/hidden, like [Frame.waitForSelector].
  Future<ElementHandle?> waitForSelector(String selector,
      {WaitForSelectorState state = WaitForSelectorState.visible,
      Duration? timeout,
      bool strict = false});

  /// Wait until the element is `visible`, `hidden`, `stable`, `enabled`,
  /// `disabled` or `editable`.
  ///
  /// A detached element counts as hidden; for every other state it throws
  /// [ElementNotAttachedError].
  Future<void> waitForElementState(String state, {Duration? timeout});

  // -------------------------------------------------------------- actions

  /// Clicks the element with a trusted mouse click, after the actionability
  /// checks. [modifiers], [steps] and [trial] work as in [Locator.click].
  Future<void> click(
      {String button = 'left',
      int clickCount = 1,
      Duration? delay,
      ({double x, double y})? position,
      List<String>? modifiers,
      int? steps,
      bool trial = false,
      Duration? timeout,
      bool force = false,
      bool noWaitAfter = false});

  /// Double-clicks the element.
  Future<void> dblclick(
      {String button = 'left',
      Duration? delay,
      ({double x, double y})? position,
      List<String>? modifiers,
      int? steps,
      bool trial = false,
      Duration? timeout,
      bool force = false});

  /// Moves the mouse over the element.
  Future<void> hover(
      {({double x, double y})? position,
      List<String>? modifiers,
      bool trial = false,
      Duration? timeout,
      bool force = false});

  /// Taps the element. Needs `hasTouch: true` on the context.
  Future<void> tap(
      {({double x, double y})? position,
      List<String>? modifiers,
      bool trial = false,
      Duration? timeout,
      bool force = false});

  /// Fills the element.
  Future<void> fill(String value, {Duration? timeout, bool force = false});

  /// Focuses the element.
  Future<void> focus();

  /// Focuses the element, then presses [key] (or a chord like `Control+A`).
  Future<void> press(String key, {Duration? timeout, bool noWaitAfter = false});

  /// Focuses the element, then types [text] key by key.
  Future<void> type(String text, {Duration? timeout});

  /// Checks a checkbox or radio. [position] and [trial] work as in
  /// [Locator.check].
  Future<void> check(
      {({double x, double y})? position,
      bool trial = false,
      Duration? timeout,
      bool force = false});

  /// Unchecks a checkbox.
  Future<void> uncheck(
      {({double x, double y})? position,
      bool trial = false,
      Duration? timeout,
      bool force = false});

  /// Checks or unchecks a checkbox or radio.
  Future<void> setChecked(bool checked,
      {({double x, double y})? position,
      bool trial = false,
      Duration? timeout,
      bool force = false});

  /// Selects options of a `<select>`; see [Locator.selectOption].
  Future<List<String>> selectOption(dynamic value,
      {Duration? timeout, bool force = false});

  /// Selects the element's text (or its input's value).
  Future<void> selectText({Duration? timeout});

  /// Sets the files of this `<input type=file>`; see [Locator.setInputFiles]
  /// for what [files] may be.
  Future<void> setInputFiles(Object files, {Duration? timeout});

  /// Dispatches a DOM event of [type] on the element.
  Future<void> dispatchEvent(String type,
      {Map<String, dynamic>? eventInit, Duration? timeout});

  /// A screenshot of the element; see [Locator.screenshot].
  Future<List<int>> screenshot(
      {String? path,
      String? type,
      int? quality,
      String scale = 'device',
      Duration? timeout,
      List<Locator> mask = const [],
      String maskColor = '#F0F',
      String animations = 'allow',
      String caret = 'hide',
      String? style,
      bool omitBackground = false});

  /// Scrolls the element into view if needed.
  Future<void> scrollIntoViewIfNeeded({Duration? timeout});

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

  /// The frame whose document the node belongs to now: an element created
  /// by one frame and moved into another (or into a popup) reports the
  /// latter. Null when the engine cannot tell.
  Future<Frame?> ownerFrame();
}

class ElementHandleImpl extends JSHandleImpl implements ElementHandle {
  final CoreElementHandle _coreElementHandle;
  final FrameImpl? _frame;

  ElementHandleImpl(this._coreElementHandle, {FrameImpl? frame})
      : _frame = frame,
        super(_coreElementHandle, frame: frame);

  @override
  ElementHandle? asElement() => this;

  // ------------------------------------------------------------- the trick

  Future<String>? _registration;

  /// Registers the element on its own window under a fresh id, once.
  ///
  /// The actions are built on [Locator], whose selector is resolved by the
  /// injected engine from JSON. An `internal:handle` part pointing at this id
  /// makes the locator resolve to exactly this element, so a handle gets the
  /// locator's actionability checks and trusted input without a second
  /// implementation of either. A detached element (or a navigated window,
  /// which drops the registry) fails the part, which surfaces as
  /// [ElementNotAttachedError].
  Future<String> _id() => _registration ??= _coreElementHandle.evaluate('''
        (el) => {
          const win = el.ownerDocument.defaultView;
          const registry = (win.__pwDartHandles ||= new Map());
          const id = 'h' + (win.__pwDartHandleSeq = (win.__pwDartHandleSeq || 0) + 1);
          registry.set(id, el);
          return id;
        }
      ''').then((id) => id as String);

  FrameImpl get _ownFrame {
    final frame = _frame;
    if (frame == null) {
      throw PlaywrightException(
          'This element handle does not know its frame, so it cannot act on '
          'the element');
    }
    return frame;
  }

  /// A locator resolving to this element, optionally narrowed by [more].
  Future<LocatorImpl> _locator(
          [List<Map<String, dynamic>> more = const []]) async =>
      LocatorImpl(
          _ownFrame, ParsedSelector([Selectors.handle(await _id()), ...more]));

  /// A locator for [selector] resolved inside this element.
  Future<LocatorImpl> _inner(String selector) async {
    final self = await _locator();
    return self.locator(selector) as LocatorImpl;
  }

  // ---------------------------------------------------------------- state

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
  Future<String> inputValue() async => (await evaluate('''(node) => {
        // dom.ts#inputValue: a <label> (or an element inside a button or
        // link) reads the value of the control it stands for.
        const el = window.__pwDart.retarget(node, 'follow-label');
        if (!el || !['INPUT', 'TEXTAREA', 'SELECT'].includes(el.nodeName))
          throw new Error('Node is not an <input>, <textarea> or <select> element');
        return el.value;
      }'''))?.toString() ?? '';

  @override
  Future<String?> getAttribute(String name) async {
    final result =
        await evaluate('(el) => el.getAttribute(${jsonEncode(name)})');
    return result as String?;
  }

  // ---------------------------------------------------------------- query

  @override
  Future<ElementHandle?> querySelector(String selector) async {
    final target = await _inner(selector);
    if (await target.count() == 0) return null;
    return target.first.elementHandle();
  }

  @override
  Future<List<ElementHandle>> querySelectorAll(String selector) async =>
      (await _inner(selector)).elementHandles();

  @override
  Future<dynamic> evalOnSelector(String selector, String expression,
      {Object? arg, EvaluationWorld? world}) async {
    final target = await _inner(selector);
    if (await target.count() == 0) {
      throw PlaywrightException(
          'Failed to find element matching selector "$selector"');
    }
    return target.evaluate(expression, arg: arg, strict: false, world: world);
  }

  @override
  Future<dynamic> evalOnSelectorAll(String selector, String expression,
          {Object? arg, EvaluationWorld? world}) async =>
      (await _inner(selector)).evaluateAll(expression, arg: arg, world: world);

  @override
  Future<ElementHandle?> waitForSelector(String selector,
      {WaitForSelectorState state = WaitForSelectorState.visible,
      Duration? timeout,
      bool strict = false}) async {
    final target = await _inner(selector);
    return target.waitForSelector(
        state: state, timeout: timeout, strict: strict);
  }

  static const _elementStates = {
    'visible',
    'hidden',
    'stable',
    'enabled',
    'disabled',
    'editable',
  };

  @override
  Future<void> waitForElementState(String state, {Duration? timeout}) async {
    if (!_elementStates.contains(state)) {
      throw ArgumentError.value(
          state, 'state', 'expected one of ${_elementStates.join(', ')}');
    }
    final effective = _frame == null
        ? (timeout ?? kDefaultTimeout)
        : timeoutSettingsForPage(_frame.coreFrame.page).timeout(timeout);
    final deadline = DateTime.now().add(effective);
    while (true) {
      final result = await _coreElementHandle.evaluate('''
        (el) => {
          if (!el.isConnected)
            return ${jsonEncode(state)} === 'hidden' ? 'ok' : 'detached';
          const missing = window.__pwDart.checkStates(el, [${jsonEncode(state)}]);
          return missing === null ? 'ok' : missing;
        }
      ''');
      if (result == 'ok') return;
      if (result == 'detached' || result == 'attached') {
        throw ElementNotAttachedError();
      }
      if (!DateTime.now().isBefore(deadline)) {
        throw PlaywrightTimeoutException(
            'Timeout ${effective.inMilliseconds}ms exceeded waiting for '
            'element to be $state',
            timeout: effective);
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  // -------------------------------------------------------------- actions

  @override
  Future<void> click(
          {String button = 'left',
          int clickCount = 1,
          Duration? delay,
          ({double x, double y})? position,
          List<String>? modifiers,
          int? steps,
          bool trial = false,
          Duration? timeout,
          bool force = false,
          bool noWaitAfter = false}) async =>
      (await _locator()).click(
          button: button,
          clickCount: clickCount,
          delay: delay,
          position: position,
          modifiers: modifiers,
          steps: steps,
          trial: trial,
          timeout: timeout,
          force: force,
          noWaitAfter: noWaitAfter);

  @override
  Future<void> dblclick(
          {String button = 'left',
          Duration? delay,
          ({double x, double y})? position,
          List<String>? modifiers,
          int? steps,
          bool trial = false,
          Duration? timeout,
          bool force = false}) async =>
      (await _locator()).dblclick(
          button: button,
          delay: delay,
          position: position,
          modifiers: modifiers,
          steps: steps,
          trial: trial,
          timeout: timeout,
          force: force);

  @override
  Future<void> hover(
          {({double x, double y})? position,
          List<String>? modifiers,
          bool trial = false,
          Duration? timeout,
          bool force = false}) async =>
      (await _locator()).hover(
          position: position,
          modifiers: modifiers,
          trial: trial,
          timeout: timeout,
          force: force);

  @override
  Future<void> tap(
          {({double x, double y})? position,
          List<String>? modifiers,
          bool trial = false,
          Duration? timeout,
          bool force = false}) async =>
      (await _locator()).tap(
          position: position,
          modifiers: modifiers,
          trial: trial,
          timeout: timeout,
          force: force);

  @override
  Future<void> fill(String value,
          {Duration? timeout, bool force = false}) async =>
      (await _locator()).fill(value, timeout: timeout, force: force);

  @override
  Future<void> focus() async => (await _locator()).focus();

  @override
  Future<void> press(String key,
          {Duration? timeout, bool noWaitAfter = false}) async =>
      (await _locator()).press(key, timeout: timeout, noWaitAfter: noWaitAfter);

  @override
  Future<void> type(String text, {Duration? timeout}) async =>
      (await _locator()).pressSequentially(text, timeout: timeout);

  @override
  Future<void> check(
          {({double x, double y})? position,
          bool trial = false,
          Duration? timeout,
          bool force = false}) async =>
      (await _locator()).check(
          position: position, trial: trial, timeout: timeout, force: force);

  @override
  Future<void> uncheck(
          {({double x, double y})? position,
          bool trial = false,
          Duration? timeout,
          bool force = false}) async =>
      (await _locator()).uncheck(
          position: position, trial: trial, timeout: timeout, force: force);

  @override
  Future<void> setChecked(bool checked,
          {({double x, double y})? position,
          bool trial = false,
          Duration? timeout,
          bool force = false}) async =>
      (await _locator()).setChecked(checked,
          position: position, trial: trial, timeout: timeout, force: force);

  @override
  Future<List<String>> selectOption(dynamic value,
          {Duration? timeout, bool force = false}) async =>
      (await _locator()).selectOption(value, timeout: timeout, force: force);

  @override
  Future<void> selectText({Duration? timeout}) async =>
      (await _locator()).selectText(timeout: timeout);

  @override
  Future<void> setInputFiles(Object files, {Duration? timeout}) async =>
      (await _locator()).setInputFiles(files, timeout: timeout);

  @override
  Future<void> dispatchEvent(String type,
          {Map<String, dynamic>? eventInit, Duration? timeout}) async =>
      (await _locator())
          .dispatchEvent(type, eventInit: eventInit, timeout: timeout);

  @override
  Future<List<int>> screenshot(
          {String? path,
          String? type,
          int? quality,
          String scale = 'device',
          Duration? timeout,
          List<Locator> mask = const [],
          String maskColor = '#F0F',
          String animations = 'allow',
          String caret = 'hide',
          String? style,
          bool omitBackground = false}) async =>
      (await _locator()).screenshot(
          path: path,
          type: type,
          quality: quality,
          scale: scale,
          timeout: timeout,
          mask: mask,
          maskColor: maskColor,
          animations: animations,
          caret: caret,
          style: style,
          omitBackground: omitBackground);

  @override
  Future<void> scrollIntoViewIfNeeded({Duration? timeout}) async =>
      (await _locator()).scrollIntoViewIfNeeded(timeout: timeout);

  @override
  Future<BoundingBox?> boundingBox() async {
    // Upstream answers from the protocol: null for an element with no
    // boxes (display: none), and the top-level viewport as the origin, with
    // every owning iframe's position and transform applied by the engine,
    // also for an owner in another origin.
    final frame = _frame;
    if (frame != null) {
      final rect =
          await frame.coreFrame.page.getBoundingBox(_coreElementHandle);
      if (rect == null) return null;
      return BoundingBox(rect.x, rect.y, rect.width, rect.height);
    }
    // A handle that does not know its page: sum the owners through the DOM,
    // which reaches the same-origin ones.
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
    // Only an iframe/frame owns a frame: the engines also report the frame
    // of any node *inside* one (document.documentElement of the child).
    final isOwner = await evaluate(
        "(el) => el.nodeName === 'IFRAME' || el.nodeName === 'FRAME'");
    if (isOwner != true) return null;
    final child = await frame.coreFrame.page.contentFrame(_coreElementHandle);
    if (child == null) return null;
    return FrameImpl(child, frame.page());
  }

  /// dom.ts#_ownerFrame: the engine names the frame of the node's document,
  /// which is looked up in this page and then in the other pages of the
  /// context.
  @override
  Future<Frame?> ownerFrame() async {
    final frame = _frame;
    if (frame == null) return null;
    final corePage = frame.coreFrame.page;
    final frameId = await corePage.ownerFrameId(_coreElementHandle);
    if (frameId == null) return null;
    for (final page in [corePage, ...?corePage.browserContext?.pages]) {
      for (final candidate in page.frames) {
        if (candidate.id != frameId) continue;
        return FrameImpl(candidate,
            identical(page, corePage) ? frame.page() : PageImpl.forCore(page));
      }
    }
    return null;
  }

  @override
  Future<void> dispose() async {
    final registration = _registration;
    if (registration != null) {
      // Best effort: the window may already be gone, and with it the entry.
      await registration
          .then((id) => _coreElementHandle
              .evaluate('(el) => el.ownerDocument.defaultView.__pwDartHandles'
                  '?.delete(${jsonEncode(id)})'))
          .catchError((Object _) => null);
    }
    await super.dispose();
  }
}
