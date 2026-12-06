import 'dart:async' as dart_async show TimeoutException, Zone;
import 'dart:convert';
import 'dart:io';

import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException, PlaywrightTimeoutException;
import 'package:playwright_core/src/accessibility.dart';
import 'package:playwright_core/src/server/core_js_handle.dart';
import 'package:playwright_core/src/server/core_element_handle.dart';
import 'package:playwright_core/src/server/core_page.dart';
import 'package:playwright_core/src/server/evaluation_serializer.dart'
    show
        argumentExpression,
        kEvaluationSerializerSource,
        parseEvaluationResult,
        serializeArgument,
        undefined;
import 'package:playwright_core/src/server/selectors.dart';
import 'package:playwright_isomorphic/playwright_isomorphic.dart'
    show
        asLocator,
        asLocatorDescription,
        constructURLBasedOnBaseURL,
        Languages,
        renderAriaSnapshotAsYaml;

import 'abort_signal.dart';
import 'action_test_hooks.dart';
import 'call_log.dart';
import 'element_handle.dart';
import 'api_request.dart' show FilePayload;
import 'input_files.dart';
import 'instrumented.dart';
import 'frame.dart';
import 'screenshot_queue.dart';
import 'test_id.dart';
import 'frame_locator.dart';
import 'js_handle.dart';
import 'mime_types.dart';
import 'page.dart';
import 'timeout_settings.dart';

export 'package:playwright_core/src/server/selectors.dart'
    show RoleOptions, Selectors, TextMatch;

/// The default timeout for locator actions and waits, when neither the page
/// nor the context set one with `setDefaultTimeout`.
const Duration kDefaultLocatorTimeout = kDefaultTimeout;

/// The element states a locator can wait for.
enum WaitForSelectorState { attached, detached, visible, hidden }

/// What an aria snapshot is for: upstream's `mode` option of
/// [Page.ariaSnapshot] and [Locator.ariaSnapshot].
enum AriaSnapshotMode {
  /// Upstream's `default`: the tree `toMatchAriaSnapshot` compares against.
  defaultMode,

  /// Upstream's `ai`: the snapshot an agent reads. Generic containers are
  /// listed, every node that can be clicked carries a `[ref=e2]` that
  /// `aria-ref=e2` locates, `[active]` marks the focused element and
  /// `[cursor=pointer]` the click targets, and the content of the iframes is
  /// stitched in, its refs prefixed by the frame (`f1e2`).
  ai,
}

/// A rectangle in the top-level viewport's coordinates.
class BoundingBox {
  final double x;
  final double y;
  final double width;
  final double height;

  const BoundingBox(this.x, this.y, this.width, this.height);

  @override
  String toString() => 'BoundingBox($x, $y, $width, $height)';
}

/// Thrown when a locator resolves to more than one element while strict.
///
/// The message is upstream's: `strict mode violation: <locator> resolved to N
/// elements:` followed by a preview of each.
class StrictModeViolation extends PlaywrightException {
  StrictModeViolation(super.message);
  @override
  String toString() => 'Error: $message';
}

/// The element was found but the call cannot apply to it: `inputValue` on a
/// `<div>`, `isChecked` on something that is not a checkbox, or a page
/// function that threw. Waiting cannot fix it, so it is not retried.
class ElementError extends PlaywrightException {
  ElementError(super.message);

  @override
  String toString() => 'Error: $message';
}

/// Thrown when a selector cannot be parsed or uses an engine wrongly.
///
/// Mirrors upstream's `InvalidSelectorError`: a malformed selector is a bug in
/// the test, so it is reported at once instead of being retried until the
/// locator times out.
/// Thrown when an element handle is used after its element left the DOM.
///
/// Upstream's "Element is not attached to the DOM": a handle points at one
/// node, so waiting cannot bring it back, and the action fails at once.
class ElementNotAttachedError extends PlaywrightException {
  ElementNotAttachedError(
      [super.message = 'Element is not attached to the DOM']);
  @override
  String toString() => 'ElementNotAttachedError: $message';
}

class InvalidSelectorError extends PlaywrightException {
  InvalidSelectorError(super.message);
  @override
  String toString() => 'InvalidSelectorError: $message';
}

/// The `getBy*` family and `locator`, shared by [Page], [Frame], [Locator]
/// and [FrameLocator].
///
/// Every member is expressed through [byParts], which each class implements by
/// appending the parts to its own selector.
mixin LocatorFactory {
  /// Builds a locator from raw selector engine parts, relative to this root.
  Locator byParts(List<Map<String, dynamic>> parts);

  /// The parts [locator] appends for an inner [Locator]: a chain by default.
  /// Each root checks that [inner] belongs to its frame.
  List<Map<String, dynamic>> partsForInnerLocator(Locator inner) =>
      [Selectors.chain(inner.selector)];

  /// A locator for [selectorOrLocator], optionally narrowed the way
  /// `locator(selector, { hasText, has })` does upstream.
  ///
  /// [selectorOrLocator] is a selector [String] or a [Locator], as upstream's
  /// `string | Locator`. Under a locator, an inner [Locator] is resolved
  /// inside each element this one matches (upstream's `internal:chain`); the
  /// inner locator has to belong to the same frame.
  Locator locator(Object selectorOrLocator,
      {Pattern? hasText, Pattern? hasNotText, Locator? has, Locator? hasNot}) {
    _checkInnerFrame(this, has, 'has');
    _checkInnerFrame(this, hasNot, 'hasNot');
    final List<Map<String, dynamic>> parts;
    if (selectorOrLocator is String) {
      parts = [...Selectors.parse(selectorOrLocator).parts];
    } else if (selectorOrLocator is Locator) {
      parts = [...partsForInnerLocator(selectorOrLocator)];
    } else {
      throw ArgumentError.value(selectorOrLocator, 'selectorOrLocator',
          'expected a selector String or a Locator');
    }
    parts.addAll(filterParts([..._rootPartsOf(this), ...parts],
        hasText: hasText, hasNotText: hasNotText, has: has, hasNot: hasNot));
    return byParts(parts);
  }

  /// Locates an element by its ARIA role, with the accessible-name and state
  /// filters of upstream's `getByRole`.
  Locator getByRole(String role,
      {Object? checked,
      bool? disabled,
      bool? expanded,
      bool? includeHidden,
      int? level,
      Pattern? name,
      Object? pressed,
      bool? selected,
      Pattern? description,
      bool exact = false}) {
    return byParts([
      Selectors.byRole(
          role,
          RoleOptions(
            checked: checked,
            disabled: disabled,
            expanded: expanded,
            includeHidden: includeHidden,
            level: level,
            name: name,
            pressed: pressed,
            selected: selected,
            description: description,
            exact: exact,
          ))
    ]);
  }

  /// Locates an element containing [text].
  ///
  /// Whitespace is normalised on both sides. Without `exact`, matching is a
  /// case-insensitive substring; with it, the whole normalised text must be
  /// equal. A [RegExp] is matched against the raw text, as upstream does.
  Locator getByText(Pattern text, {bool exact = false}) =>
      byParts([Selectors.byText(text, exact: exact)]);

  /// Locates a form control by its associated label or `aria-label`.
  Locator getByLabel(Pattern text, {bool exact = false}) =>
      byParts([Selectors.byLabel(text, exact: exact)]);

  /// Locates an input by its `placeholder`.
  Locator getByPlaceholder(Pattern text, {bool exact = false}) =>
      byParts([Selectors.byPlaceholder(text, exact: exact)]);

  /// Locates an element by its `alt` attribute.
  Locator getByAltText(Pattern text, {bool exact = false}) =>
      byParts([Selectors.byAltText(text, exact: exact)]);

  /// Locates an element by its `title` attribute.
  Locator getByTitle(Pattern text, {bool exact = false}) =>
      byParts([Selectors.byTitle(text, exact: exact)]);

  /// Locates an element by its test id attribute (`data-testid` by default).
  Locator getByTestId(Pattern testId, {String? attributeName}) => byParts([
        Selectors.byTestId(testId,
            attributeName: attributeName ?? testIdAttributeName)
      ]);

  /// A [FrameLocator] for the iframe matched by [selector].
  FrameLocator frameLocator(String selector) =>
      FrameLocatorImpl(locator(selector) as LocatorImpl);
}

/// The frame a [LocatorFactory] builds its locators against.
Frame? _frameOf(Object factory) {
  if (factory is Locator) return factory.frame;
  if (factory is Frame) return factory;
  if (factory is FrameLocator) return factory.owner.frame;
  return null;
}

/// Upstream's `Inner "has" locator must belong to the same frame.`
void _checkInnerFrame(Object factory, Locator? inner, String option) {
  if (inner == null) return;
  final own = _frameOf(factory);
  if (own != null && inner.frame != own) {
    throw ArgumentError('Inner "$option" locator must belong to the same '
        'frame.');
  }
}

/// The parts of [inner] as a nested selector (`has`, `and`, `or`, `chain`)
/// appended after [outer].
///
/// As upstream's `parseSelector` does, a frame prefix the two selectors
/// share is dropped from [inner], so `frameLocator(f).locator(x)` can combine
/// with another locator that starts with the same `frameLocator(f)`. A `*`
/// capture inside that prefix is an error, raised on the first query like
/// upstream.
List<Map<String, dynamic>> nestedPartsFor(
    List<Map<String, dynamic>> outer, List<Map<String, dynamic>> inner) {
  // The "any-frame" token applies to the whole selector, so it is not part of
  // the prefix [inner] may share: an [inner] that repeats it keeps it, and is
  // rejected when the locator is resolved.
  if (outer.isNotEmpty && outer.first['engine'] == 'anyFrame') {
    outer = outer.sublist(1);
  }
  final lastFrame = inner.lastIndexWhere((p) => p['engine'] == 'frame');
  if (lastFrame == -1 || outer.length < lastFrame + 1) return inner;
  String key(Map<String, dynamic> part) =>
      jsonEncode(Map.of(part)..remove('capture'));
  for (var i = 0; i <= lastFrame; i++) {
    if (key(inner[i]) != key(outer[i])) return inner;
  }
  if (inner.take(lastFrame + 1).any((p) => p['capture'] == true)) {
    return [
      {
        'engine': 'invalid',
        'message': 'Can not capture the selector before diving into the '
            'frame. Only use * after the last frame has been selected',
      }
    ];
  }
  return inner.sublist(lastFrame + 1);
}

/// The selector parts a [LocatorFactory] appends to.
List<Map<String, dynamic>> _rootPartsOf(Object factory) {
  if (factory is Locator) return factory.selector.parts;
  if (factory is FrameLocator) {
    return [...factory.owner.selector.parts, Selectors.frame()];
  }
  return const [];
}

/// The `has`/`hasNot`/`hasText`/`hasNotText` filter parts, appended after
/// [outer].
List<Map<String, dynamic>> filterParts(List<Map<String, dynamic>> outer,
    {Pattern? hasText, Pattern? hasNotText, Locator? has, Locator? hasNot}) {
  return [
    if (hasText != null) Selectors.hasText(hasText),
    if (hasNotText != null) Selectors.hasNotText(hasNotText),
    if (has != null)
      {'engine': 'has', 'parts': nestedPartsFor(outer, has.selector.parts)},
    if (hasNot != null)
      {
        'engine': 'hasNot',
        'parts': nestedPartsFor(outer, hasNot.selector.parts)
      },
  ];
}

/// A way to find one or more elements, re-resolved on every use.
abstract class Locator with LocatorFactory {
  /// The selector this locator resolves.
  ParsedSelector get selector;

  /// The frame the selector is resolved against.
  Frame get frame;

  /// The page this locator belongs to.
  Page get page;

  // ------------------------------------------------------------ composition

  /// The first matching element.
  Locator get first;

  /// The last matching element.
  Locator get last;

  /// The [index]-th matching element (0-based; negative counts from the end).
  Locator nth(int index);

  /// Narrows this locator, as upstream's `locator.filter()` does.
  ///
  /// [visible] keeps only the visible (true) or hidden (false) matches.
  Locator filter(
      {Pattern? hasText,
      Pattern? hasNotText,
      Locator? has,
      Locator? hasNot,
      bool? visible});

  /// Matches elements matched by both this locator and [other].
  Locator and(Locator other);

  /// Matches elements matched by either this locator or [other].
  Locator or(Locator other);

  /// Only the visible (or, with `visible: false`, the hidden) matches.
  Locator visible({bool value = true});

  /// Treats this locator's element as an iframe and returns its content.
  FrameLocator contentFrame();

  /// The same locator, named [description] in traces, errors and
  /// [toString].
  ///
  /// Upstream's `locator.describe()`: it appends an `internal:describe`
  /// part, which matches whatever the locator already matched.
  Locator describe(String description);

  /// The name given with [describe], or null.
  ///
  /// Only a description at the end of the selector counts, as upstream:
  /// `describe('x').first` has none.
  String? description();

  /// The `innerText` of every match, in document order.
  Future<List<String>> allInnerTexts();

  /// The `textContent` of every match, in document order.
  Future<List<String>> allTextContents();

  /// The individual matches, as one locator each.
  Future<List<Locator>> all();

  // ---------------------------------------------------------------- actions

  /// Click the element.
  ///
  /// [modifiers] (`Alt`, `Control`, `ControlOrMeta`, `Meta`, `Shift`) are
  /// the only modifier keys held during the click; the ones held before are
  /// restored afterwards. Without it the currently held modifiers are used.
  /// [steps] is the number of mouse moves on the way to the element (one by
  /// default). With [trial] only the actionability checks run and the click
  /// itself is skipped; [modifiers] are still pressed.
  ///
  /// A click that starts a navigation waits for it to commit, as upstream's
  /// does, so what follows sees the new page; [noWaitAfter] returns as soon
  /// as the input was dispatched.
  Future<void> click(
      {String button = 'left',
      int clickCount = 1,
      Duration? delay,
      ({double x, double y})? position,
      List<String>? modifiers,
      int? steps,
      bool trial = false,
      Duration? timeout,
      bool strict = true,
      bool force = false,
      bool noWaitAfter = false});

  /// Double-click the element. [modifiers], [steps] and [trial] work as in
  /// [click].
  Future<void> dblclick(
      {String button = 'left',
      Duration? delay,
      ({double x, double y})? position,
      List<String>? modifiers,
      int? steps,
      bool trial = false,
      Duration? timeout,
      bool strict = true,
      bool force = false});

  /// Hover over the element. [modifiers] and [trial] work as in [click].
  Future<void> hover(
      {({double x, double y})? position,
      List<String>? modifiers,
      bool trial = false,
      Duration? timeout,
      bool strict = true,
      bool force = false});

  /// Fill an input field.
  Future<void> fill(String text,
      {Duration? timeout, bool strict = true, bool force = false});

  /// Set the files of this `<input type=file>`.
  ///
  /// [files] is a file path (`String`), an in-memory [FilePayload]
  /// (`(name: ..., mimeType: ..., buffer: ...)`), or a list of either; paths
  /// and payloads cannot be mixed. A path to a directory uploads the whole
  /// directory to an `<input webkitdirectory>`. An empty list clears the
  /// input.
  ///
  /// The engines resolve paths in the browser process, so the files have to
  /// exist where the browser runs. Payloads are built in the page and are
  /// capped at 50MB in total; pass a path for anything larger.
  Future<void> setInputFiles(Object files,
      {Duration? timeout, bool strict = true});

  /// Tap this element, as a finger would.
  ///
  /// Needs the context to have been created with `hasTouch: true`; without it
  /// the engines discard the touch event and nothing happens. [modifiers] and
  /// [trial] work as in [click].
  Future<void> tap({
    ({double x, double y})? position,
    List<String>? modifiers,
    bool trial = false,
    Duration? timeout,
    bool strict = true,
    bool force = false,
  });

  /// Take a screenshot of this element.
  ///
  /// Waits for the element to be visible and stable, scrolls it into view and
  /// captures exactly its box. [type], [quality] and [scale] work as in
  /// [Page.screenshot].
  Future<List<int>> screenshot({
    String? path,
    String? type,
    int? quality,
    String scale = 'device',
    Duration? timeout,
    bool strict = true,
    List<Locator> mask,
    String maskColor,
    String animations,
    String caret,
    String? style,
    bool omitBackground,
  });

  /// Clear the input field.
  Future<void> clear(
      {Duration? timeout, bool strict = true, bool force = false});

  /// Focus the element.
  Future<void> focus({Duration? timeout, bool strict = true});

  /// Remove focus from the element.
  Future<void> blur({Duration? timeout, bool strict = true});

  /// Focus the element then press [key] (or a chord like 'Control+A').
  ///
  /// The press waits for the navigation it starts to commit, unless
  /// [noWaitAfter]; see [click].
  Future<void> press(String key,
      {Duration? timeout,
      bool strict = true,
      bool force = false,
      bool noWaitAfter = false});

  /// Focus the element then type [text] character by character, firing
  /// real keyboard events for each character.
  Future<void> pressSequentially(String text,
      {Duration? timeout, bool strict = true, bool force = false});

  /// Upstream's deprecated alias of [pressSequentially].
  @Deprecated('Use pressSequentially')
  Future<void> type(String text,
          {Duration? timeout, bool strict = true, bool force = false}) =>
      pressSequentially(text, timeout: timeout, strict: strict, force: force);

  /// Check a checkbox/radio element.
  ///
  /// [position] is where to click, relative to the element's top-left
  /// corner. With [trial] only the actionability checks run and the
  /// checkbox is left as it is.
  Future<void> check(
      {({double x, double y})? position,
      bool trial = false,
      Duration? timeout,
      bool strict = true,
      bool force = false});

  /// Uncheck a checkbox element. [position] and [trial] work as in [check].
  Future<void> uncheck(
      {({double x, double y})? position,
      bool trial = false,
      Duration? timeout,
      bool strict = true,
      bool force = false});

  /// Check or uncheck depending on [checked]. [position] and [trial] work as
  /// in [check].
  Future<void> setChecked(bool checked,
      {({double x, double y})? position,
      bool trial = false,
      Duration? timeout,
      bool strict = true,
      bool force = false});

  /// Select option(s) in a `<select>` element.
  ///
  /// Values are matched against each option's `value`, then its label, as
  /// upstream's `selectOption` does. Returns the selected values.
  Future<List<String>> selectOption(dynamic value,
      {Duration? timeout, bool strict = true, bool force = false});

  /// Drag this element onto [target].
  ///
  /// Performs a real press-move-release with the protocol mouse, so pages
  /// relying on HTML5 drag events or on pointer tracking see a genuine drag.
  /// [steps] is the number of mouse moves from the source to the target (one
  /// by default). With [trial] only the actionability checks of both
  /// elements run.
  Future<void> dragTo(Locator target,
      {({double x, double y})? sourcePosition,
      ({double x, double y})? targetPosition,
      int? steps,
      bool trial = false,
      Duration? timeout,
      bool strict = true,
      bool force = false});

  /// Scroll the element into view if it is not already.
  Future<void> scrollIntoViewIfNeeded({Duration? timeout, bool strict = true});

  /// Select the element's text content.
  Future<void> selectText({Duration? timeout, bool strict = true});

  /// Dispatch a DOM event on the element.
  Future<void> dispatchEvent(String type,
      {Map<String, dynamic>? eventInit, Duration? timeout, bool strict = true});

  // ----------------------------------------------------------------- state

  /// Get the text content of the element.
  Future<String> textContent({Duration? timeout, bool strict = true});

  /// Get the rendered inner text of the element.
  Future<String> innerText({Duration? timeout, bool strict = true});

  /// Get the inner HTML of the element.
  Future<String> innerHTML({Duration? timeout, bool strict = true});

  /// Get the current value of an input/textarea/select element.
  Future<String> inputValue({Duration? timeout, bool strict = true});

  /// Get an attribute value, or null if absent.
  Future<String?> getAttribute(String name,
      {Duration? timeout, bool strict = true});

  /// Number of elements matching the selector.
  Future<int> count();

  /// Whether the first matching element is visible.
  ///
  /// Strict like upstream: several matches throw [StrictModeViolation].
  /// [strict] false checks the first match, which is what `frame.isVisible`
  /// does.
  Future<bool> isVisible({bool strict = true});

  /// Whether the element is hidden (not visible or absent).
  Future<bool> isHidden({bool strict = true});

  /// Whether the first matching element is enabled (not disabled).
  Future<bool> isEnabled({Duration? timeout, bool strict = true});

  /// Whether the element is disabled.
  Future<bool> isDisabled({Duration? timeout, bool strict = true});

  /// Whether the element accepts text editing.
  Future<bool> isEditable({Duration? timeout, bool strict = true});

  /// Whether a checkbox/radio element is checked.
  Future<bool> isChecked({Duration? timeout, bool strict = true});

  /// The element's box in the top-level viewport, or null when not rendered.
  Future<BoundingBox?> boundingBox({Duration? timeout, bool strict = true});

  /// The element's computed ARIA role, or null when it has none.
  Future<String?> ariaRole({Duration? timeout, bool strict = true});

  /// The element's accessible name.
  Future<String> accessibleName({Duration? timeout, bool strict = true});

  /// The element's subtree as upstream's aria snapshot YAML.
  ///
  /// The element itself is the root of the snapshot, so the first line is the
  /// element's own role. See [Page.ariaSnapshot] for the format and for what
  /// this port leaves out.
  ///
  /// [depth] limits how deep the tree goes: nodes at that depth keep a single
  /// text child but drop their other children. [boxes] adds each node's
  /// rounded client rect as `[box=x,y,width,height]`.
  ///
  /// [mode] picks upstream's `ai` snapshot instead; see [AriaSnapshotMode].
  /// That one does not wait for the element: a locator that matches nothing
  /// fails at once.
  Future<String> ariaSnapshot(
      {Duration? timeout,
      bool strict = true,
      int? depth,
      bool boxes = false,
      AriaSnapshotMode mode = AriaSnapshotMode.defaultMode});

  /// The same snapshot as [ariaSnapshot], as upstream's `AriaSnapshotJSON`:
  /// a list whose items are nodes (maps with `role`, `name`, `level`, `url`,
  /// `text`, `children`, `box`, ...) and, inside `children`, plain strings
  /// for text.
  Future<List<Object>> ariaSnapshotJSON(
      {Duration? timeout,
      bool strict = true,
      int? depth,
      bool boxes = false,
      AriaSnapshotMode mode = AriaSnapshotMode.defaultMode});

  /// A new locator for the element this one matches, written the way upstream
  /// recommends: test ids, roles and other user-facing attributes rather than
  /// CSS. The element is looked up once, without waiting; with no match this
  /// throws `No element matching <selector>`.
  ///
  /// This is how an `aria-ref=e5` from an `ai` aria snapshot becomes a
  /// locator a test can keep, through any iframes on the way.
  Future<Locator> normalize();

  /// The element's subtree as an accessibility tree.
  ///
  /// Same tree as [Page.accessibilitySnapshot], rooted at this element
  /// instead of at the page body.
  Future<AccessibilitySnapshot> accessibilitySnapshot(
      {bool interestingOnly = true, Duration? timeout, bool strict = true});

  // ------------------------------------------------------------ evaluation

  /// Evaluate [expression], a function of the element.
  ///
  /// [arg] is passed as the function's second argument, encoded as JSON.
  /// [world] runs it in the frame's utility world, see [EvaluationWorld].
  Future<dynamic> evaluate(String expression,
      {Object? arg,
      Duration? timeout,
      bool strict = true,
      EvaluationWorld? world});

  /// Evaluate [expression], a function of the array of all matches and of
  /// [arg], which travels as JSON. [world] as in [evaluate].
  Future<dynamic> evaluateAll(String expression,
      {Object? arg, EvaluationWorld? world});

  /// Evaluate [expression] against the element, returning a handle.
  Future<JSHandle> evaluateHandle(String expression,
      {Duration? timeout, bool strict = true});

  /// A handle to the first matching element.
  Future<ElementHandle> elementHandle({Duration? timeout, bool strict = true});

  /// Handles for every matching element.
  Future<List<ElementHandle>> elementHandles();

  // --------------------------------------------------------------- waiting

  /// Wait until the selector reaches [state], or throw on timeout.
  Future<void> waitFor(
      {WaitForSelectorState state = WaitForSelectorState.visible,
      Duration? timeout,
      bool strict = true});
}

class LocatorImpl extends Locator {
  final FrameImpl _frame;
  final ParsedSelector _selector;

  LocatorImpl(this._frame, this._selector);

  @override
  ParsedSelector get selector => _selector;

  @override
  Frame get frame => _frame;

  /// The frame implementation, for locators built from this one.
  FrameImpl get frameImpl => _frame;

  @override
  Page get page => _frame.page();

  @override
  Locator byParts(List<Map<String, dynamic>> parts) =>
      LocatorImpl(_frame, _selector.append(parts));

  @override
  List<Map<String, dynamic>> partsForInnerLocator(Locator inner) {
    if (inner.frame != _frame) {
      throw PlaywrightException('Locators must belong to the same frame.');
    }
    // A frame prefix shared with this locator is dropped; any other frame
    // boundary left in [inner] is rejected when the locator is resolved, with
    // upstream's "Frame locators are not allowed inside composite locators".
    return [
      {
        'engine': 'chain',
        'parts': nestedPartsFor(_selector.parts, inner.selector.parts)
      }
    ];
  }

  @override
  String toString() =>
      asLocatorDescription(Languages.javascript, _selector.description);

  // ------------------------------------------------------------ composition

  @override
  Locator get first => byParts([Selectors.nth(0)]);

  @override
  Locator get last => byParts([Selectors.nth(-1)]);

  @override
  Locator nth(int index) => byParts([Selectors.nth(index)]);

  @override
  Locator visible({bool value = true}) => byParts([Selectors.visible(value)]);

  @override
  Locator filter(
      {Pattern? hasText,
      Pattern? hasNotText,
      Locator? has,
      Locator? hasNot,
      bool? visible}) {
    _checkInnerFrame(this, has, 'has');
    _checkInnerFrame(this, hasNot, 'hasNot');
    return byParts([
      ...filterParts(selector.parts,
          hasText: hasText, hasNotText: hasNotText, has: has, hasNot: hasNot),
      if (visible != null) Selectors.visible(visible),
    ]);
  }

  @override
  Locator and(Locator other) {
    _checkSameFrame(other);
    return byParts([
      {
        'engine': 'and',
        'parts': nestedPartsFor(selector.parts, other.selector.parts)
      }
    ]);
  }

  @override
  Locator or(Locator other) {
    _checkSameFrame(other);
    return byParts([
      {
        'engine': 'or',
        'parts': nestedPartsFor(selector.parts, other.selector.parts)
      }
    ]);
  }

  void _checkSameFrame(Locator other) {
    if (other.frame != frame) {
      throw ArgumentError('Locators must belong to the same frame.');
    }
  }

  @override
  FrameLocator contentFrame() => FrameLocatorImpl(this);

  @override
  Locator describe(String description) =>
      byParts([Selectors.describe(description)]);

  @override
  String? description() {
    final parts = _selector.parts;
    if (parts.isEmpty || parts.last['engine'] != 'describe') return null;
    return parts.last['description'] as String?;
  }

  @override
  Future<List<String>> allInnerTexts() async {
    final result = await evaluateAll('(els) => els.map(e => e.innerText)');
    return [for (final text in result as List) '$text'];
  }

  @override
  Future<List<String>> allTextContents() async {
    final result =
        await evaluateAll("(els) => els.map(e => e.textContent || '')");
    return [for (final text in result as List) '$text'];
  }

  @override
  Future<List<Locator>> all() async {
    final total = await count();
    return [for (var i = 0; i < total; i++) nth(i)];
  }

  // ------------------------------------------------------------- internals

  /// The JS expression resolving this locator's last selector group inside the
  /// frame the earlier groups landed in.
  static String _resolverJs(List<Map<String, dynamic>> parts, bool strict) =>
      'window.__pwDart.query(${jsonEncode(parts)}, $strict)';

  /// The `(frame, parts)` pair a screenshot mask needs.
  ///
  /// Returns null when the frame chain does not resolve, which is what
  /// upstream's `callOnSelector` does for a mask that matches nothing: a mask
  /// is decoration, so it never fails the capture.
  Future<CoreScreenshotMask?> resolveForMask() async {
    try {
      final resolved = await _resolveFrames(false);
      return (frame: resolved.frame as Object, parts: resolved.parts);
    } catch (_) {
      return null;
    }
  }

  /// The frame rules of upstream's `frameSelectors.ts`: no frame boundary
  /// inside a composite (`and`, `or`, `has`, ...) and no `*` capture before
  /// the last boundary.
  void _checkFrameParts() {
    final description = _selector.description;
    void visit(List<Map<String, dynamic>> parts, bool nested) {
      for (final part in parts) {
        if (nested && part['engine'] == 'anyFrame') {
          throw InvalidSelectorError(
              'frameLocator() is not allowed inside composite locators, '
              'while querying "${asLocator(Languages.javascript, description)}"');
        }
        if (nested && part['engine'] == 'frame') {
          throw InvalidSelectorError(
              'Frame locators are not allowed inside composite locators, '
              'while querying "${asLocator(Languages.javascript, _selector.description)}"');
        }
        final inner = part['parts'];
        if (inner is List) visit(inner.cast<Map<String, dynamic>>(), true);
      }
    }

    visit(_selector.parts, false);
    final parts = _selector.parts;
    // splitSelectorByFrame's rules, with upstream's messages. The scope of an
    // element handle query is the leading `internal:handle` part here, an
    // argument upstream, so "any-frame" may come right after it.
    final anyFrameIndex = _anyFrameIndex;
    for (var i = 0; i < parts.length; i++) {
      if (parts[i]['engine'] == 'anyFrame' && i != anyFrameIndex) {
        throw InvalidSelectorError(
            '"any-frame" is only allowed as the first selector token, while '
            'parsing selector $description');
      }
      if (parts[i]['engine'] == 'frame' &&
          (i == 0 ||
              parts[i - 1]['engine'] == 'frame' ||
              parts[i - 1]['engine'] == 'anyFrame')) {
        throw InvalidSelectorError(
            'Selector cannot start with entering frame, select the iframe '
            'first');
      }
    }
    if (anyFrameIndex != -1 && parts.length == anyFrameIndex + 1) {
      throw InvalidSelectorError('Selector cannot be empty after '
          'frameLocator(), while parsing selector $description');
    }
    if (parts.isNotEmpty && parts.last['engine'] == 'frame') {
      throw InvalidSelectorError('Selector cannot end with entering frame, '
          'while parsing selector $description');
    }
    final lastFrame = parts.lastIndexWhere((p) => p['engine'] == 'frame');
    if (lastFrame != -1 &&
        parts.take(lastFrame).any((p) => p['capture'] == true)) {
      throw InvalidSelectorError(
          'Can not capture the selector before diving into the frame. Only '
          'use * after the last frame has been selected');
    }
  }

  /// Walks the frame boundaries in the selector, returning the frame the last
  /// group must be resolved in together with that group.
  Future<({CoreFrame frame, List<Map<String, dynamic>> parts})> _resolveFrames(
      bool strict) async {
    _checkFrameParts();
    if (_isAnyFrame) {
      final matches = await _resolveAnyFrame(strict);
      if (matches.isEmpty) {
        throw _NotResolved('no frame has an element matching $this');
      }
      if (matches.length > 1) {
        throw ElementError(
            'frameLocator() matched elements in multiple frames, while '
            'querying "$this"');
      }
      return matches.single;
    }
    return _resolveFramesFrom(_frame.coreFrame, _selector.parts, strict);
  }

  /// Whether the selector starts with `internal:control=any-frame`, possibly
  /// after the `internal:handle` scope of an element handle query.
  bool get _isAnyFrame => _anyFrameIndex != -1;

  /// Where the leading `internal:control=any-frame` is: 0, 1 after an
  /// `internal:handle` scope, or -1 without one.
  int get _anyFrameIndex {
    final parts = _selector.parts;
    if (parts.isNotEmpty && parts[0]['engine'] == 'anyFrame') return 0;
    if (parts.length > 1 &&
        parts[0]['engine'] == 'handle' &&
        parts[1]['engine'] == 'anyFrame') {
      return 1;
    }
    return -1;
  }

  /// Upstream's `any-frame`: the rest of the selector is resolved starting in
  /// every frame of the subtree, and each frame where it matches is kept.
  Future<List<({CoreFrame frame, List<Map<String, dynamic>> parts})>>
      _resolveAnyFrame(bool strict) async {
    final anyFrameIndex = _anyFrameIndex;
    final rest = _selector.parts.sublist(anyFrameIndex + 1);
    // The handle scope, as upstream's `scope`: it applies in this frame only,
    // and restricts the other frames to the ones inside it.
    final scope = anyFrameIndex == 1 ? _selector.parts[0] : null;
    final self = _frame.coreFrame;
    final candidates = <CoreFrame>[];
    void collect(CoreFrame frame) {
      candidates.add(frame);
      for (final child in frame.childFrames) {
        collect(child);
      }
    }

    if (scope == null) {
      collect(self);
    } else {
      candidates.add(self);
      // Upstream's _anyFrameCandidates: the frames of the iframes inside the
      // scope, with their subtrees. A failure leaves only this frame.
      try {
        final frameParts = [scope, Selectors.css('frame,iframe')];
        final count = _unwrapGuard(
            await self.evaluateInjected('() => window.__pwDart.guard('
                '() => window.__pwDart.count(${jsonEncode(frameParts)}))'));
        for (var i = 0; i < (count as num); i++) {
          final handle = await self.evaluateHandleInjected(
              '() => ${_resolverJs([...frameParts, Selectors.nth(i)], false)}');
          final child = await self.page.contentFrame(handle);
          await handle.dispose().catchError((_) {});
          if (child != null) collect(child);
        }
      } catch (_) {}
    }
    final result = <({CoreFrame frame, List<Map<String, dynamic>> parts})>[];
    final seen = <CoreFrame>{};
    for (final start in candidates) {
      final ({CoreFrame frame, List<Map<String, dynamic>> parts}) resolved;
      try {
        resolved = await _resolveFramesFrom(start,
            scope != null && start == self ? [scope, ...rest] : rest, strict);
      } on _NotResolved {
        continue;
      } on ElementError {
        continue;
      }
      if (!seen.add(resolved.frame)) continue;
      final count = await resolved.frame
          .evaluateInjected('() => window.__pwDart.guard('
              '() => window.__pwDart.count(${jsonEncode(resolved.parts)}))')
          .catchError((Object _) => null);
      final value = count is Map ? _unwrapGuard(count) : null;
      if (value is num && value > 0) result.add(resolved);
    }
    return result;
  }

  Future<({CoreFrame frame, List<Map<String, dynamic>> parts})>
      _resolveFramesFrom(CoreFrame start, List<Map<String, dynamic>> parts,
          bool strict) async {
    final groups = ParsedSelector(parts).splitOnFrames();
    var frame = start;
    for (var i = 0; i < groups.length - 1; i++) {
      final group = groups[i];
      frame = _jumpToAriaRefFrameIfNeeded(group, frame);
      final probe = _unwrapGuard(
          await frame.evaluateInjected('() => window.__pwDart.guard(() => {'
              ' const e = ${_resolverJs(group, strict)};'
              ' return e ? { preview: window.__pwDart.previewIfNotFrame(e) }'
              ' : null; })'),
          group);
      if (probe is! Map) {
        throw _NotResolved(
            'waiting for ${_describeParts(groups.take(i + 1).expand((g) => [
                  ...g,
                  Selectors.frame()
                ]).toList()..removeLast())}'
            '.contentFrame()');
      }
      final preview = probe['preview'];
      if (preview != null) {
        // Upstream's frameSelectors.ts: not retried, the selector is wrong.
        throw ElementError('Selector "${ParsedSelector(group).description}" '
            'resolved to $preview, <iframe> was expected');
      }
      final handle = await frame
          .evaluateHandleInjected('() => ${_resolverJs(group, strict)}');
      final child = await frame.page.contentFrame(handle);
      await handle.dispose().catchError((_) {});
      if (child == null) {
        throw _NotResolved(
            '${ParsedSelector(group).description} is not an iframe');
      }
      frame = child;
    }
    frame = _jumpToAriaRefFrameIfNeeded(groups.last, frame);
    return (frame: frame, parts: groups.last);
  }

  /// frameSelectors.ts#_jumpToAriaRefFrameIfNeeded: a ref minted in a child
  /// frame (`f3e2`) names that frame, so its group is resolved there,
  /// wherever the selector started.
  CoreFrame _jumpToAriaRefFrameIfNeeded(
      List<Map<String, dynamic>> group, CoreFrame frame) {
    if (group.isEmpty || group.first['engine'] != 'ariaRef') return frame;
    final match = RegExp(r'^f(\d+)e\d+$').firstMatch('${group.first['body']}');
    if (match == null) return frame;
    final seq = int.parse(match[1]!);
    for (final candidate in frame.manager.frames) {
      if (candidate.seq == seq) return candidate;
    }
    throw InvalidSelectorError(
        'Invalid frame in aria-ref selector "${_selector.description}"');
  }

  /// frames.ts#ariaSnapshotJSON for the `ai` mode: page.ts's
  /// `ariaSnapshotJSONForFrame` from this locator, with the snapshots of the
  /// rendered iframes stitched into their `iframe` nodes.
  ///
  /// [frameRoot] is upstream's call without a selector, which this locator
  /// (`body,frameset`) stands for: the root is waited for instead of failing
  /// when it is not there yet.
  Future<List<Object?>> ariaSnapshotJsonWithFrames(
      {required AriaSnapshotMode mode,
      int? depth,
      bool boxes = false,
      Duration? timeout,
      bool strict = true,
      bool frameRoot = false}) {
    final effectiveTimeout = timeout ?? _defaultTimeout;
    final deadline = effectiveTimeout > Duration.zero
        ? DateTime.now().add(effectiveTimeout)
        : null;
    return _ariaSnapshotJsonForFrame(
        _frame.coreFrame,
        _selector.parts,
        {
          'mode': mode == AriaSnapshotMode.ai ? 'ai' : 'default',
          'depth': depth,
          'boxes': boxes,
        },
        strict: strict,
        frameRoot: frameRoot,
        deadline: deadline,
        timeout: effectiveTimeout);
  }

  /// page.ts#ariaSnapshotJSONForFrame. Retried like upstream's
  /// `retryWithProgressAndTimeouts`, except when the selector matches
  /// nothing: upstream's `NonRecoverableDOMError`.
  Future<List<Object?>> _ariaSnapshotJsonForFrame(CoreFrame frame,
      List<Map<String, dynamic>> parts, Map<String, Object?> options,
      {required bool strict,
      required bool frameRoot,
      required DateTime? deadline,
      required Duration timeout}) async {
    final description = ParsedSelector(parts).description;
    Never noMatch() => throw PlaywrightException(
        'Selector "$description" does not match any element');
    const waits = [0, 1000, 2000, 4000, 8000];
    var attempt = 0;
    Map? snapshot;
    late CoreFrame resolvedFrame;
    while (snapshot == null) {
      final wait = waits[attempt < waits.length ? attempt : waits.length - 1];
      attempt++;
      Duration? left = deadline?.difference(DateTime.now());
      if (wait > 0) {
        final delay = Duration(milliseconds: wait);
        await Future<void>.delayed(left != null && left < delay ? left : delay);
        left = deadline?.difference(DateTime.now());
      }
      if (left != null && left <= Duration.zero) {
        throw PlaywrightTimeoutException(
            'Timeout ${timeout.inMilliseconds}ms exceeded.',
            timeout: timeout);
      }
      if (frame.isDetached) throw PlaywrightException('Frame was detached');
      final ({CoreFrame frame, List<Map<String, dynamic>> parts}) resolved;
      try {
        resolved = await _resolveFramesFrom(frame, parts, strict);
      } on _NotResolved {
        if (!frameRoot) noMatch();
        continue;
      }
      final arg = jsonEncode({...options, 'frameSeq': resolved.frame.seq});
      final Object? result;
      try {
        final pending = resolved.frame.evaluateInjected('''
          () => window.__pwDart.guard(() => {
            const parts = ${jsonEncode(resolved.parts)};
            const elements = window.__pwDart.queryAll(parts);
            if (${strict && !frameRoot} && elements.length > 1)
              window.__pwDart.query(parts, true);
            if (!elements.length)
              return null;
            return window.__pwDart.ariaSnapshotForFrames(elements[0], $arg);
          })
        ''');
        result = await (left != null ? pending.timeout(left) : pending);
      } on dart_async.TimeoutException {
        continue;
      } catch (error) {
        // A page that is gone will not come back; anything else (the
        // document navigating away mid-evaluation) is retried.
        if (error is PlaywrightException &&
            (error.message == 'Target crashed' ||
                error.message ==
                    'Target page, context or browser has been closed')) {
          rethrow;
        }
        continue;
      }
      final value = _unwrapGuard(result, resolved.parts);
      if (value == null) {
        if (!frameRoot) noMatch();
        continue;
      }
      snapshot = value as Map;
      resolvedFrame = resolved.frame;
    }

    final json = List<Object?>.from(snapshot['json'] as List);
    final iframeRefs = List<String>.from(snapshot['iframeRefs'] as List);
    final iframeDepths = (snapshot['iframeDepths'] as Map).cast<String, num>();
    // Only fetch child snapshots for iframes that were actually rendered (not
    // filtered by depth).
    final renderedIframeRefs =
        iframeRefs.where(iframeDepths.containsKey).toList();
    final depth = options['depth'] as int?;
    final childSnapshots = await Future.wait(renderedIframeRefs.map((ref) {
      final childDepth = depth != null && depth != 0
          ? depth - iframeDepths[ref]!.toInt() - 1
          : null;
      // Non-strict, because child frameset documents have multiple
      // "frameset" elements.
      final childParts = Selectors.parse(
              'aria-ref=$ref >> internal:control=enter-frame >> body,frameset')
          .parts;
      return _ariaSnapshotJsonForFrame(
              resolvedFrame, childParts, {...options, 'depth': childDepth},
              strict: false,
              frameRoot: false,
              deadline: deadline,
              timeout: timeout)
          .catchError((Object _) => <Object?>[]);
    }));

    void mergeIframeChildren(Object? node) {
      if (node is! Map) return;
      if (node['role'] == 'iframe' && node['ref'] is String) {
        final index = renderedIframeRefs.indexOf(node['ref'] as String);
        final childSnapshot = index == -1 ? null : childSnapshots[index];
        if (childSnapshot != null && childSnapshot.isNotEmpty) {
          node['children'] = childSnapshot;
        }
        return;
      }
      for (final child in (node['children'] as List?) ?? const []) {
        mergeIframeChildren(child);
      }
    }

    json.forEach(mergeIframeChildren);
    return json;
  }

  @override
  Future<Locator> normalize() =>
      _call('resolveSelector', {'selector': _selector.description}, () async {
        // frames.ts#resolveSelector: the element, found once and not
        // strictly, named by the selector generator, then each frame on the
        // way up named by its frame element in the parent.
        final description = _selector.description;
        Never noMatch() =>
            throw PlaywrightException('No element matching $description');
        final ({CoreFrame frame, List<Map<String, dynamic>> parts}) resolved;
        try {
          resolved = await _resolveFrames(false);
        } on _NotResolved {
          noMatch();
        }
        final generated = _unwrapGuard(await resolved.frame.evaluateInjected('''
              () => window.__pwDart.guard(() => {
                const element = window.__pwDart.query(
                    ${jsonEncode(resolved.parts)}, false);
                return element ? window.__pwDart.generateSelectorSimple(element) : null;
              })
            '''), resolved.parts);
        if (generated == null) noMatch();
        if (generated is! String || generated.isEmpty) {
          throw PlaywrightException(
              'Unable to generate locator for $description');
        }
        final result = [generated];
        var frame = resolved.frame;
        while (frame.parentFrame != null) {
          final parent = frame.parentFrame!;
          final frameElement =
              await FrameImpl(frame, _frame.page()).frameElement();
          if (frameElement != null) {
            // The handle lives in the parent's main world, where the engine
            // is installed once anything was evaluated there.
            await parent.evaluateInjected('() => 0');
            final selector = await frameElement
                .evaluate('(e) => window.__pwDart.generateSelectorSimple(e)');
            await frameElement.dispose();
            if (selector is! String || selector.isEmpty) {
              throw PlaywrightException(
                  'Unable to generate locator for $description');
            }
            result.add(selector);
          }
          frame = parent;
        }
        final resolvedSelector =
            result.reversed.join(' >> internal:control=enter-frame >> ');
        return LocatorImpl(_frame, Selectors.parse(resolvedSelector));
      });

  /// What the call log says this locator is waiting for: upstream's
  /// `waiting for locator(...)`. A handle's own locator has nothing to name
  /// (upstream's handle actions log no such line), and a locator scoped to a
  /// handle names only the part after it, as `elementHandle.waitForSelector`
  /// does upstream.
  bool get _isHandleOnly =>
      _selector.parts.length == 1 &&
      _selector.parts.single['engine'] == 'handle';

  String? get _logDescription {
    final parts = _selector.parts;
    if (parts.isNotEmpty && parts.first['engine'] == 'handle') {
      final rest = parts.sublist(1);
      if (rest.isEmpty) return null;
      final inner = rest.length == 1 && rest.single['engine'] == 'chain'
          ? (rest.single['parts'] as List).cast<Map<String, dynamic>>()
          : rest;
      return _describeParts(inner);
    }
    return toString();
  }

  /// Polls [attempt] until it stops reporting "not ready yet".
  ///
  /// Every reason an attempt gives for not being ready goes to the call log,
  /// which upstream appends to the timeout as `Call log:`. [waitingFor] is
  /// the first line's subject (the locator by default). With
  /// [noAutoWaiting] the first unsuccessful attempt fails the call with the
  /// reason it would have retried for, as upstream's `noAutoWaiting`.
  ///
  /// [reportedTimeout] is the timeout the error names, when [timeout] is only
  /// what is left of a longer one (a pointer action that retries).
  Future<T> _poll<T>(Duration timeout, Future<T> Function() attempt,
          {String? waitingFor,
          bool noAutoWaiting = false,
          Duration? reportedTimeout}) =>
      runWithCallLog(() async {
        final description = waitingFor ?? _logDescription;
        if (description != null) logToCall('waiting for $description');
        final deadline = DateTime.now().add(timeout);
        while (true) {
          // A detached frame will never resolve anything; upstream rejects
          // the wait with this message instead of running out the clock.
          if (_frame.coreFrame.isDetached) {
            throw PlaywrightException('Frame was detached');
          }
          try {
            // Bounded by what is left of the timeout, as upstream's progress
            // races every step against the deadline: an attempt whose
            // evaluation the engine never answers (seen with WebKit on a
            // loaded Linux runner) otherwise holds the action past its
            // timeout until the context closes.
            // The floor keeps the last attempt, the one that may start right
            // at the deadline, from being cut before it can answer at all.
            const floor = Duration(milliseconds: 50);
            final left = deadline.difference(DateTime.now());
            final pending = attempt();
            return await (timeout > Duration.zero
                ? pending.timeout(left > floor ? left : floor,
                    onTimeout: () => throw _NotResolved(
                        'the page did not answer within the timeout'))
                : pending);
          } on StrictModeViolation {
            // A strict violation is a test bug, not a timing problem.
            rethrow;
          } on InvalidSelectorError {
            // Neither is a selector that does not parse: waiting cannot fix
            // it.
            rethrow;
          } on ElementError {
            // Nor an element that is the wrong kind for the call.
            rethrow;
          } on ElementNotAttachedError catch (error) {
            // Nor a handle whose element is gone.
            if (error.message.contains('\nCall log:')) rethrow;
            throw ElementNotAttachedError(
                '${error.message}${formatCurrentCallLog()}');
          } on _NotResolved catch (error) {
            final fatal = error.fatal;
            if (noAutoWaiting && fatal != null) {
              throw ElementError('$fatal${formatCurrentCallLog()}');
            }
            final reason = '${error.reason}';
            if (reason.isNotEmpty) logToCall('  $reason');
          } catch (error) {
            // A page whose renderer died, or that was closed, will not come
            // back: upstream fails the action at once with the same message.
            if (error is PlaywrightException &&
                (error.message == 'Target crashed' ||
                    error.message ==
                        'Target page, context or browser has been closed')) {
              rethrow;
            }
            // Navigation tears the context down mid-poll; retry instead of
            // failing the action.
            logToCall('  $error');
          }
          if (!DateTime.now().isBefore(deadline)) {
            // Upstream's shape: the timeout, then the call log.
            final reported = reportedTimeout ?? timeout;
            throw PlaywrightTimeoutException(
                'Timeout ${reported.inMilliseconds}ms exceeded.'
                '${formatCurrentCallLog()}',
                timeout: reported);
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      });

  /// Resolves the element and runs [body] (a JS function body with `el`
  /// bound), waiting for [states] first.
  Future<dynamic> _run(String body,
      {List<String> states = const [],
      Duration? timeout,
      bool strict = true,
      bool force = false}) {
    final effectiveStates = force ? const <String>[] : states;
    return _poll(timeout ?? _defaultTimeout, () async {
      if (effectiveStates.isNotEmpty) await _actionPreChecks();
      final resolved = await _resolveFrames(strict);
      final result = await resolved.frame.evaluateInjected('''
        () => window.__pwDart.run(${jsonEncode(resolved.parts)}, $strict,
            ${jsonEncode(effectiveStates)}, (el) => { $body })
      ''');
      return _unwrap(result, resolved.parts);
    });
  }

  /// Unwraps the envelope of the injected `run`.
  ///
  /// When the element resolved, the call log gets upstream's `locator
  /// resolved to` line first, then [onResolved] runs (an action logs its
  /// `attempting click action` there), and only then is the outcome of the
  /// state check reported, so the lines come in upstream's order.
  dynamic _unwrap(dynamic result,
      [List<Map<String, dynamic>>? parts, void Function()? onResolved]) {
    final map = result as Map?;
    if (map == null) throw _NotResolved('evaluation returned nothing');
    if (map['preview'] != null) {
      // A handle names its element already: upstream logs no resolution for
      // the actions of an element handle.
      if (!_isHandleOnly) _logResolution(map);
      onResolved?.call();
    }
    if (map['ok'] == true) return map['value'];
    switch (map['error']) {
      case 'invalid':
        throw _invalidSelector(map);
      case 'strict':
        throw _strictViolation(map, parts);
      case 'notfound':
        // Upstream logs nothing while the locator matches nothing: the
        // `waiting for` line already says what is missing.
        throw _NotResolved('', fatal: 'Element(s) not found');
      case 'fatal':
        throw ElementError('${map['message']}');
      case 'detached':
        throw ElementNotAttachedError();
      case 'state':
        final state = '${map['state']}';
        if (state == 'inviewport') {
          throw _NotResolved('element is outside of the viewport',
              fatal: 'Element is outside of the viewport');
        }
        // The hit-target check reports what is in the way, so the log can
        // name the overlay instead of just saying "not actionable".
        if (state.startsWith('receivesEvents:')) {
          final blocker = state.substring('receivesEvents:'.length);
          throw _NotResolved('$blocker intercepts pointer events',
              fatal: '$blocker intercepts pointer events');
        }
        // Upstream's stable check waits two frames inside one attempt; this
        // port's compares the box with the previous attempt's, so the first
        // attempt cannot tell yet and must not fail a `noAutoWaiting` call.
        throw _NotResolved('element is not $state',
            fatal: state == 'stable' ? null : 'Element is not $state');
      default:
        throw _NotResolved('unknown result $map');
    }
  }

  /// Upstream's `locator resolved to ...` line, from what the injected `run`
  /// reported. [visibility] is the `visible `/`hidden ` prefix
  /// `waitForSelector` puts before the preview.
  static void _logResolution(Map map, {String visibility = ''}) {
    final count = map['count'];
    final preview = map['preview'];
    currentCallLog?.logResolution(count is num && count > 1
        ? '  locator resolved to $count elements. Proceeding with the first '
            'one: $preview'
        : '  locator resolved to $visibility$preview');
  }

  /// Unwraps the `{ok}`/`{error}` envelope of `window.__pwDart.guard`, which
  /// the calls that do not go through [_run] use to report a bad selector.
  dynamic _unwrapGuard(dynamic result, [List<Map<String, dynamic>>? parts]) {
    final map = result as Map?;
    if (map == null) return null;
    if (map['error'] == 'invalid') {
      throw _invalidSelector(map);
    }
    if (map['error'] == 'strict') throw _strictViolation(map, parts);
    if (map['error'] == 'detached') throw ElementNotAttachedError();
    return map['value'];
  }

  /// Upstream's shape for a selector the page rejected: the engine's message,
  /// then the call log naming the locator, so the selector the caller wrote
  /// is in the error even when the browser's own message leaves it out.
  InvalidSelectorError _invalidSelector(Map map) =>
      InvalidSelectorError('${map['message'] ?? 'invalid selector'}\n'
          'Call log:\n'
          '  - waiting for $this');

  /// The locator spelling of [parts], as upstream's messages print it.
  static String _describeParts(List<Map<String, dynamic>> parts) =>
      asLocator(Languages.javascript, ParsedSelector(parts).description);

  /// Upstream's strict-mode message, from what the page reported.
  StrictModeViolation _strictViolation(
      Map map, List<Map<String, dynamic>>? parts) {
    final count = map['count'];
    if (count == null) {
      return StrictModeViolation(map['message']?.toString() ??
          'strict mode violation: ${_selector.description}');
    }
    final previews = (map['previews'] as List? ?? const []);
    final selectors = (map['selectors'] as List? ?? const []);
    final buffer = StringBuffer('strict mode violation: '
        '${_describeParts(parts ?? _selector.parts)} resolved to $count '
        'elements:');
    for (var i = 0; i < previews.length; i++) {
      final selector = i < selectors.length ? selectors[i] : null;
      buffer.write('\n    ${i + 1}) ${previews[i]}');
      if (selector is String) {
        buffer.write(' aka ${asLocator(Languages.javascript, selector)}');
      }
    }
    if (count is num && count > previews.length) {
      buffer.write('\n    ...');
    }
    return StrictModeViolation(buffer.toString());
  }

  /// Like [_run], but without retrying: used by the state getters that
  /// upstream answers immediately.
  Future<dynamic> _runOnce(String body,
      {bool strict = true, dynamic whenMissing}) async {
    final resolved = await _resolveFrames(strict);
    final result = await resolved.frame.evaluateInjected('''
      () => window.__pwDart.run(${jsonEncode(resolved.parts)}, $strict, [],
          (el) => { $body })
    ''');
    final map = result as Map?;
    if (map != null && map['ok'] == true) return map['value'];
    if (map != null && map['error'] == 'invalid') {
      throw _invalidSelector(map);
    }
    if (map != null && map['error'] == 'strict') {
      throw _strictViolation(map, resolved.parts);
    }
    if (map != null && map['error'] == 'fatal') {
      throw ElementError('${map['message']}');
    }
    if (map != null && map['error'] == 'fatal') {
      throw ElementError(map['message']?.toString() ?? 'action failed');
    }
    if (map != null && map['error'] == 'detached') {
      throw ElementNotAttachedError();
    }
    return whenMissing;
  }

  /// Waits until the element is actionable, then hands the engine the frame
  /// and the resolver expression it needs to dispatch real input.
  ///
  /// [position] only matters for the `receivesEvents` check, which has to hit
  /// test the exact point the action will aim at.
  ///
  /// [action] names a pointer action (`click`, `hover`...): its attempts go
  /// to the call log in upstream's words (`attempting click action`,
  /// `waiting for element to be visible, enabled and stable`...), with
  /// ` (trial run)` when [trial] is set, and the `beforeStable` test hook
  /// runs on each of them. [preChecks] off skips the locator handlers, as
  /// upstream does for the second half of a drag.
  Future<({CoreFrame frame, String resolver})> _waitForActionable(
      {required List<String> states,
      Duration? timeout,
      bool strict = true,
      bool force = false,
      ({double x, double y})? position,
      String? action,
      bool trial = false,
      bool preChecks = true,
      _Attempts? attempts,
      Duration? reportedTimeout}) {
    final counter = attempts ?? _Attempts();
    final hooks = currentActionTestHooks;
    final noAutoWaiting = hooks?.noAutoWaiting ?? false;
    final beforeStable = action == null ? null : hooks?.beforeStable;
    final effectiveStates = force ? const <String>[] : states;
    final options = position == null
        ? 'undefined'
        : '{ position: { x: ${position.x}, y: ${position.y} } }';
    final suffix = trial ? ' (trial run)' : '';
    final waitingFor = states.contains('enabled')
        ? 'visible, enabled and stable'
        : 'visible and stable';
    void logAttempt() {
      if (counter.announced) {
        counter.announced = false;
      } else {
        logToCall(counter.count++ == 0
            ? 'attempting $action action$suffix'
            : 'retrying $action action$suffix');
      }
      if (!force) logToCall('  waiting for element to be $waitingFor');
    }

    return _poll(timeout ?? _defaultTimeout,
        noAutoWaiting: noAutoWaiting,
        reportedTimeout: reportedTimeout, () async {
      if (action != null) await counter.backoff(action, suffix);
      if (!force && preChecks && !noAutoWaiting) await _actionPreChecks();
      final resolved = await _resolveFrames(strict);
      var parts = resolved.parts;
      if (beforeStable != null) {
        // Upstream resolves the element first and only then waits for it to
        // be stable, on that very element; the hook runs in between. So the
        // element is pinned under a handle id before the hook, and checked
        // through it after: if the hook navigated, the pinned element is gone
        // and the attempt is retried, as upstream's `error:notconnected`.
        final id = await resolved.frame.evaluateInjected('''
          () => {
            const el = window.__pwDart.query(${jsonEncode(parts)}, $strict);
            if (!el) return null;
            const win = el.ownerDocument.defaultView;
            const registry = (win.__pwDartHandles ||= new Map());
            const id = 'h' + (win.__pwDartHandleSeq = (win.__pwDartHandleSeq || 0) + 1);
            registry.set(id, el);
            return id;
          }
        ''');
        if (id is! String)
          throw _NotResolved('', fatal: 'Element(s) not found');
        await beforeStable();
        parts = [Selectors.handle(id)];
      }
      final result = await resolved.frame.evaluateInjected('''
        () => window.__pwDart.run(${jsonEncode(parts)}, $strict,
            ${jsonEncode(effectiveStates)}, $_markTargetJs, undefined, $options)
      ''');
      try {
        _unwrap(result, parts, action == null ? null : logAttempt);
      } on _NotResolved catch (error) {
        // Upstream retries these with its backoff; waiting for the element to
        // be visible, enabled or stable happens within an attempt.
        final reason = '${error.reason}';
        if (action != null &&
            (reason.endsWith(' intercepts pointer events') ||
                reason == 'element is outside of the viewport')) {
          counter.pendingBackoff = true;
        }
        rethrow;
      } on ElementNotAttachedError {
        if (beforeStable == null) rethrow;
        throw _NotResolved('element was detached from the DOM, retrying',
            fatal: 'Element is not attached to the DOM');
      }
      if (action != null) {
        logToCall(force ? '  forcing action' : '  element is $waitingFor');
      }
      return (frame: resolved.frame, resolver: _resolverJs(parts, strict));
    });
  }

  /// Dispatches the input of the pointer action [action], once the element is
  /// actionable: with the keyboard [modifiers] held for the duration, as
  /// upstream's `ensureModifiers`, and skipping the input itself on a
  /// [trial] run (the modifiers are still pressed, which upstream documents:
  /// it lets a trial run reveal what only shows with a key held).
  ///
  /// Returns what [input] returns: null when the input reached the element,
  /// or why it did not (see [CorePage.clickTarget]).
  Future<String?> _performPointerAction(
      String action, Future<String?> Function() input,
      {List<String>? modifiers, bool trial = false}) async {
    final keyboard = _corePage.keyboard;
    final restore =
        modifiers == null ? null : await keyboard.ensureModifiers(modifiers);
    String? missed;
    try {
      if (!trial) {
        logToCall('  performing $action action');
        missed = await input();
      }
    } finally {
      if (restore != null) await keyboard.ensureModifiers(restore);
    }
    if (missed == null)
      logToCall('  ${trial ? 'trial ' : ''}$action action done');
    return missed;
  }

  /// dom.ts#_retryPointerAction: waits for the element to be actionable,
  /// performs the input with the hit target interceptor on, and starts over
  /// when the input landed on another element (a `:hover` rule moved the
  /// target, an overlay appeared with the mouse) or the element went away.
  /// The page got none of a missed input, so retrying is safe.
  Future<void> _retryPointerAction(String action,
      {required List<String> states,
      required Future<String?> Function(
              CoreFrame frame, String resolver, bool hitTarget)
          input,
      Duration? timeout,
      bool strict = true,
      bool force = false,
      ({double x, double y})? position,
      List<String>? modifiers,
      bool trial = false,
      bool waitAfter = false}) async {
    final total = timeout ?? _defaultTimeout;
    final deadline = DateTime.now().add(total);
    final attempts = _Attempts();
    final noAutoWaiting = currentActionTestHooks?.noAutoWaiting ?? false;
    while (true) {
      final left = deadline.difference(DateTime.now());
      final target = await _waitForActionable(
          states: states,
          // Zero is no timeout at all; a deadline already reached is the
          // shortest wait that still makes one attempt.
          timeout: total == Duration.zero
              ? Duration.zero
              : (left > const Duration(milliseconds: 1)
                  ? left
                  : const Duration(milliseconds: 1)),
          strict: strict,
          force: force,
          position: position,
          action: action,
          trial: trial,
          attempts: attempts,
          reportedTimeout: total);
      final missed = await _waitForSignalsCreatedBy(target.frame, waitAfter,
          deadline: total == Duration.zero ? null : deadline,
          total: total, () async {
        final missed = await _performPointerAction(
            action, () => input(target.frame, target.resolver, !force),
            modifiers: modifiers, trial: trial);
        if (missed == null && waitAfter) {
          logToCall('  waiting for scheduled navigations to finish');
          final after = currentActionTestHooks?.afterPointerAction;
          if (after != null) await after();
        }
        return missed;
      });
      if (missed == null) {
        if (waitAfter) logToCall('  navigations have finished');
        return;
      }
      final reason = missed == kHitTargetNotConnected
          ? 'element is not attached to the DOM'
          : '$missed intercepts pointer events';
      if (noAutoWaiting && missed != kHitTargetNotConnected) {
        throw ElementError('$reason${formatCurrentCallLog()}');
      }
      logToCall('  $reason');
      if (total > Duration.zero && !DateTime.now().isBefore(deadline)) {
        throw PlaywrightTimeoutException(
            'Timeout ${total.inMilliseconds}ms exceeded.'
            '${formatCurrentCallLog()}',
            timeout: total);
      }
      // dom.ts#_retryAction waits a little longer after each miss; the next
      // attempt logs it.
      attempts.pendingBackoff = true;
    }
  }

  /// frames.ts#waitForSignalsCreatedBy: runs [action] and, when [waitAfter],
  /// waits for the top-level navigations it started, until [deadline].
  Future<T> _waitForSignalsCreatedBy<T>(
      CoreFrame frame, bool waitAfter, Future<T> Function() action,
      {DateTime? deadline, required Duration total}) async {
    if (!waitAfter) return action();
    final manager = frame.manager;
    // The navigation is heard in the protocol's zone; the call log lives in
    // this one.
    var work = manager.waitForSignalsCreatedBy(true, action,
        log:
            dart_async.Zone.current.bindUnaryCallback<void, String>(logToCall));
    if (deadline != null) {
      final left = deadline.difference(DateTime.now());
      work = work.timeout(left > Duration.zero ? left : Duration.zero);
    }
    try {
      return await work;
    } on PlaywrightException {
      rethrow;
    } on dart_async.TimeoutException {
      throw PlaywrightTimeoutException(
          'Timeout ${total.inMilliseconds}ms exceeded.'
          '${formatCurrentCallLog()}',
          timeout: total);
    }
  }

  /// The action callback handed to the injected `run`: it tells the trace
  /// snapshot streamer which element this action is about.
  ///
  /// The streamer listens for `__playwright_mark_target__` and stamps the
  /// element, so the DOM snapshot carries `__playwright_target__` and the
  /// viewer can draw the box around what was clicked. When nothing is
  /// recording nobody listens and the event costs one dispatch.
  static const String _markTargetJs = '(el) => { '
      'el.dispatchEvent(new CustomEvent("__playwright_mark_target__", '
      '{ bubbles: true, composed: true })); return true; }';

  CorePage get _corePage => _frame.coreFrame.page;

  /// The default timeout of the page, which `setDefaultTimeout` changes.
  Duration get _defaultTimeout => timeoutSettingsForPage(_corePage).timeout();

  /// Upstream's `page.performActionPreChecks`: before every attempt of an
  /// action, the page's locator handlers get their chance to clear an
  /// overlay. See [Page.addLocatorHandler].
  Future<void> _actionPreChecks() => runLocatorHandlersCheckpoint(_corePage);

  /// Reports the call to the context's instrumentation, which is where a trace
  /// gets its rows. `Frame` is upstream's protocol class for every locator
  /// action — `Locator.click` is `Frame.click` with a selector on the wire —
  /// so the viewer labels the row the same way it labels a TypeScript one.
  Future<T> _call<T>(String method, Map<String, dynamic> params,
          Future<T> Function() body) =>
      instrumented(
        page: _corePage,
        type: 'Frame',
        method: method,
        params: params,
        body: () => runWithCallLog(body),
      );

  /// The states upstream requires before a click: visible, not moving, not
  /// disabled, and actually reachable by a pointer at the action point.
  static const _clickStates = [
    'visible',
    'stable',
    'enabled',
    'receivesEvents'
  ];

  /// Hover does not need the element to be enabled, but it does need the
  /// pointer to reach it.
  static const _hoverStates = ['visible', 'stable', 'receivesEvents'];

  // ---------------------------------------------------------------- actions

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
          bool strict = true,
          bool force = false,
          bool noWaitAfter = false}) =>
      _call('click', {
        'selector': _selector.description,
        'button': button,
        'clickCount': clickCount
      }, () async {
        await _retryPointerAction('click',
            states: _clickStates,
            timeout: timeout,
            strict: strict,
            force: force,
            position: position,
            modifiers: modifiers,
            trial: trial,
            waitAfter: !noWaitAfter,
            input: (frame, resolver, hitTarget) => _corePage.clickTarget(
                frame, resolver,
                button: button,
                clickCount: clickCount,
                delay: delay,
                position: position,
                steps: steps,
                hitTarget: hitTarget));
      });

  @override
  Future<void> dblclick(
          {String button = 'left',
          Duration? delay,
          ({double x, double y})? position,
          List<String>? modifiers,
          int? steps,
          bool trial = false,
          Duration? timeout,
          bool strict = true,
          bool force = false}) =>
      _call('dblclick', {'selector': _selector.description, 'button': button},
          () async {
        await _retryPointerAction('dblclick',
            states: _clickStates,
            timeout: timeout,
            strict: strict,
            force: force,
            position: position,
            modifiers: modifiers,
            trial: trial,
            input: (frame, resolver, hitTarget) => _corePage.dblclickTarget(
                frame, resolver,
                button: button,
                delay: delay,
                position: position,
                steps: steps,
                hitTarget: hitTarget));
      });

  @override
  Future<void> hover(
          {({double x, double y})? position,
          List<String>? modifiers,
          bool trial = false,
          Duration? timeout,
          bool strict = true,
          bool force = false}) =>
      _call('hover', {'selector': _selector.description}, () async {
        await _retryPointerAction('hover',
            states: _hoverStates,
            timeout: timeout,
            strict: strict,
            force: force,
            position: position,
            modifiers: modifiers,
            trial: trial,
            input: (frame, resolver, hitTarget) => _corePage.hoverTarget(
                frame, resolver,
                position: position, hitTarget: hitTarget));
      });

  @override
  Future<void> fill(String text,
          {Duration? timeout, bool strict = true, bool force = false}) =>
      _call('fill', {'selector': _selector.description, 'value': text},
          () async {
        // Upstream's ElementHandle._fill: one injected call checks the states
        // and either sets the value itself (date, color, range...) or selects
        // the current contents and answers 'needsinput'; the text then goes
        // in through the keyboard, as one insertText.
        final states =
            force ? const <String>[] : const ['visible', 'enabled', 'editable'];
        final result = await _poll(timeout ?? kDefaultLocatorTimeout, () async {
          final resolved = await _resolveFrames(strict);
          final value = _unwrap(await resolved.frame.evaluateInjected('''
            () => window.__pwDart.run(${jsonEncode(resolved.parts)}, $strict,
                ${jsonEncode(states)},
                (el) => { ($_markTargetJs)(el);
                  return window.__pwDart.fill(el, ${jsonEncode(text)}); })
          '''));
          if (value == 'error:notconnected') {
            throw _NotResolved('element is not attached to the DOM');
          }
          return value;
        });
        if (result != 'needsinput') return;
        if (text.isNotEmpty) {
          await _corePage.keyboard.insertText(text);
        } else {
          await _corePage.keyboard.press('Delete');
        }
      });

  @override
  Future<void> setInputFiles(Object files,
          {Duration? timeout, bool strict = true}) =>
      _call('setInputFiles', {'selector': _selector.description}, () async {
        final items = await convertInputFiles(files);
        final directoryUpload = items.localDirectory != null;
        // The file input does not have to be visible — upstream explicitly
        // supports the common pattern of a hidden input driven by a styled
        // button — so only attachment is required here.
        final resolved = await _poll(timeout ?? _defaultTimeout, () async {
          final frames = await _resolveFrames(strict);
          final handle = await frames.frame.evaluateHandleInjected('''
        () => {
          const el = window.__pwDart.query(${jsonEncode(_selector.parts)}, $strict);
          if (!el) throw new Error('Element not found');
          const input = window.__pwDart.retarget(el, 'follow-label');
          if (!input) throw new Error('Element not found');
          // Upstream's checks, in its order and with its messages.
          if (input.tagName !== 'INPUT')
            return { error: 'Node is not an HTMLInputElement' };
          if ((input.type || '').toLowerCase() !== 'file')
            return { error: 'Not an input[type=file] element' };
          if (${items.count > 1} && !input.multiple && !input.webkitdirectory)
            return { error: 'Non-multiple file input can only accept single file' };
          if ($directoryUpload && !input.webkitdirectory)
            return { error: 'File input does not support directories, pass individual files instead' };
          if (${!directoryUpload} && input.webkitdirectory)
            return { error: '[webkitdirectory] input requires passing a path to a directory' };
          return input;
        }
      ''');
          final error = await handle
              .evaluate('(r) => r instanceof Node ? null : r.error');
          if (error != null) {
            await handle.dispose().catchError((Object _) {});
            throw ElementError('$error');
          }
          return (frame: frames.frame, handle: handle);
        });
        try {
          final paths = items.localPaths ??
              (directoryUpload ? [items.localDirectory!] : null);
          if (paths != null) {
            // Browsers walk a directory asynchronously; upstream waits for the
            // input event so every file is in before returning.
            final waitForInput = directoryUpload
                ? resolved.handle.evaluate('''(node) => new Promise(fulfill =>
                        node.addEventListener('input', () => fulfill(), { once: true }))''').catchError((Object
                        _) =>
                    null)
                : Future<Object?>.value();
            // The engines resolve the paths themselves; the core normalizes
            // them to absolute, native-separator form first.
            await _corePage.setInputFilePaths(
                resolved.frame, resolved.handle, paths);
            await waitForInput;
            return;
          }
          // In-memory files, and the empty list that clears the input, are
          // built in the page as upstream's injected `setInputFiles` does
          // (Chromium's DOM.setFileInputFiles would ignore an empty list).
          final payloads = jsonEncode([
            for (final payload in items.payloads!)
              {
                'name': payload.name,
                'mimeType': payload.mimeType.isEmpty
                    ? 'application/octet-stream'
                    : payload.mimeType,
                'buffer': base64Encode(payload.buffer),
              }
          ]);
          await resolved.handle.evaluate('''(input) => {
            const files = $payloads.map(file => {
              const bytes = Uint8Array.from(atob(file.buffer), c => c.charCodeAt(0));
              return new File([bytes], file.name, { type: file.mimeType });
            });
            const dt = new DataTransfer();
            for (const file of files)
              dt.items.add(file);
            input.files = dt.files;
            input.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
            input.dispatchEvent(new Event('change', { bubbles: true }));
          }''');
        } finally {
          await resolved.handle.dispose().catchError((Object _) {});
        }
      });

  @override
  Future<void> tap({
    ({double x, double y})? position,
    List<String>? modifiers,
    bool trial = false,
    Duration? timeout,
    bool strict = true,
    bool force = false,
  }) =>
      _call('tap', {'selector': _selector.description}, () async {
        // frames.ts#tap: without touch the engines drop the event, so the
        // tap would silently do nothing.
        if (_corePage.browserContext?.options.hasTouch == false) {
          throw PlaywrightException('The page does not support tap. Use '
              'hasTouch context option to enable touch support.');
        }
        await _retryPointerAction('tap',
            states: _clickStates,
            timeout: timeout,
            strict: strict,
            force: force,
            position: position,
            modifiers: modifiers,
            trial: trial,
            input: (frame, resolver, hitTarget) => _corePage.tapTarget(
                frame, resolver,
                position: position, hitTarget: hitTarget));
      });

  @override
  Future<List<int>> screenshot({
    String? path,
    String? type,
    int? quality,
    String scale = 'device',
    Duration? timeout,
    bool strict = true,
    List<Locator> mask = const [],
    String maskColor = '#F0F',
    String animations = 'allow',
    String caret = 'hide',
    String? style,
    bool omitBackground = false,
  }) =>
      _call('screenshot', {'selector': _selector.description, 'type': type},
          () async {
        final options = CoreScreenshotOptions(
          type: determineScreenshotType(type: type, path: path),
          quality: quality,
          scale: scale,
          mask: await coreMaskFor(mask),
          maskColor: maskColor,
          animations: animations,
          caret: caret,
          style: style,
          omitBackground: omitBackground,
        );
        options.validate();
        // screenshotter.ts: one screenshot at a time per page; see
        // runScreenshotTask.
        return runScreenshotTask(_corePage,
            () => _screenshotElement(options, path, timeout, strict));
      });

  Future<List<int>> _screenshotElement(CoreScreenshotOptions options,
      String? path, Duration? timeout, bool strict) async {
    // Upstream prepares the page before scrolling the element into view,
    // because `style` can change the layout the element ends up at.
    options.log?.call('taking element screenshot');
    await _corePage.preparePageForScreenshot(options);
    try {
      final target = await _waitForActionable(
          states: const ['visible', 'stable'],
          timeout: timeout,
          strict: strict);
      final rect =
          await _corePage.documentRectForTarget(target.frame, target.resolver);
      // screenshotter.ts#screenshotElement: only an element larger than
      // the viewport is captured beyond it. Chromium's
      // captureBeyondViewport resizes the view, which the page sees as a
      // `resize` event.
      final viewport = await _corePage.evaluateInjected(_corePage.mainFrame,
          '() => ({ width: innerWidth, height: innerHeight })') as Map;
      final fitsViewport = rect.width <= (viewport['width'] as num) &&
          rect.height <= (viewport['height'] as num);
      final bytes = await _corePage.screenshotWithDecorations(
          options,
          () => _corePage.screenshotRect(rect, options,
              fitsViewport: fitsViewport));
      if (path != null) {
        // `mkdirIfNeeded` do upstream: o caminho pode ter pastas novas.
        await File(path).parent.create(recursive: true);
        await File(path).writeAsBytes(bytes);
      }
      return bytes;
    } finally {
      await _corePage.restorePageAfterScreenshot();
    }
  }

  @override
  Future<void> clear(
          {Duration? timeout, bool strict = true, bool force = false}) =>
      fill('', timeout: timeout, strict: strict, force: force);

  @override
  Future<void> focus({Duration? timeout, bool strict = true}) =>
      _call('focus', {'selector': _selector.description}, () async {
        final target = await _waitForActionable(
            states: const [], timeout: timeout, strict: strict);
        await _corePage.focusTarget(target.frame, target.resolver);
      });

  @override
  Future<void> blur({Duration? timeout, bool strict = true}) =>
      _call('blur', {'selector': _selector.description}, () async {
        await _run('el.blur();', timeout: timeout, strict: strict);
      });

  @override
  Future<void> press(String key,
          {Duration? timeout,
          bool strict = true,
          bool force = false,
          bool noWaitAfter = false}) =>
      _call('press', {'selector': _selector.description, 'key': key}, () async {
        final total = timeout ?? _defaultTimeout;
        final deadline = DateTime.now().add(total);
        final target = await _waitForActionable(
            states: _clickStates,
            timeout: timeout,
            strict: strict,
            force: force);
        // dom.ts#_press waits for the navigations the key started.
        await _waitForSignalsCreatedBy(
            target.frame,
            !noWaitAfter,
            deadline: total == Duration.zero ? null : deadline,
            total: total,
            () => _corePage.pressTarget(target.frame, target.resolver, key));
      });

  @override
  Future<void> pressSequentially(String text,
          {Duration? timeout, bool strict = true, bool force = false}) =>
      _call('type', {'selector': _selector.description, 'text': text},
          () async {
        final target = await _waitForActionable(
            states: _clickStates,
            timeout: timeout,
            strict: strict,
            force: force);
        await _corePage.typeTarget(target.frame, target.resolver, text);
      });

  @override
  Future<void> check(
          {({double x, double y})? position,
          bool trial = false,
          Duration? timeout,
          bool strict = true,
          bool force = false}) =>
      setChecked(true,
          position: position,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

  @override
  Future<void> uncheck(
          {({double x, double y})? position,
          bool trial = false,
          Duration? timeout,
          bool strict = true,
          bool force = false}) =>
      setChecked(false,
          position: position,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

  @override
  Future<void> setChecked(bool checked,
          {({double x, double y})? position,
          bool trial = false,
          Duration? timeout,
          bool strict = true,
          bool force = false}) =>
      _call(
          'setChecked', {'selector': _selector.description, 'checked': checked},
          () async {
        final deadline = DateTime.now().add(timeout ?? _defaultTimeout);
        Duration remaining() {
          final left = deadline.difference(DateTime.now());
          return left.isNegative ? Duration.zero : left;
        }

        // Upstream's ElementHandle._setChecked: read the state, refuse to
        // uncheck a radio, click, and check that the click took.
        final current = await _run(
            'return window.__pwDart.elementState(el, "checked");',
            timeout: remaining(),
            strict: strict) as Map;
        if (current['matches'] == checked) return;
        if (!checked && current['isRadio'] == true) {
          throw ElementError('Cannot uncheck radio button. Radio buttons can '
              'only be unchecked by selecting another radio button in the '
              'same group.');
        }
        await click(
            position: position,
            trial: trial,
            timeout: remaining(),
            strict: strict,
            force: force);
        if (trial) return;
        final after = await _run(
            'return window.__pwDart.elementState(el, "checked").matches;',
            states: _clickStates,
            timeout: remaining(),
            strict: strict,
            force: force);
        if (after != checked) {
          throw ElementError('Clicking the checkbox did not change its state');
        }
      });

  @override
  Future<List<String>> selectOption(dynamic value,
          {Duration? timeout, bool strict = true, bool force = false}) =>
      _call('selectOption', {'selector': _selector.description}, () async {
        final options = await _selectOptionsArgument(value);
        // Upstream's ElementHandle._selectOption: the states and the selection
        // are one injected call, retried while the options are missing or
        // disabled.
        final states = force ? const <String>[] : const ['visible', 'enabled'];
        final result = await _poll(timeout ?? kDefaultLocatorTimeout, () async {
          final resolved = await _resolveFrames(strict);
          final value = _unwrap(await resolved.frame.evaluateInjected('''
            () => window.__pwDart.run(${jsonEncode(resolved.parts)}, $strict,
                ${jsonEncode(states)},
                (el) => window.__pwDart.selectOptions(el, ${jsonEncode(options)}))
          '''));
          switch (value) {
            case 'error:notconnected':
              throw _NotResolved('element is not attached to the DOM');
            case 'error:optionsnotfound':
              throw _NotResolved('did not find some options');
            case 'error:optionnotenabled':
              throw _NotResolved('option being selected is not enabled');
          }
          return value;
        });
        return (result as List).map((e) => e.toString()).toList();
      });

  static int _selectToken = 0;

  /// Upstream's client-side `convertSelectOptionValues`: a string is a value
  /// or a label, a map names `value`/`label`/`index`, null unselects, and an
  /// [ElementHandle] is the option itself.
  Future<List<Map<String, Object?>>> _selectOptionsArgument(
      dynamic value) async {
    if (value == null) return const [];
    final items = value is List ? value : [value];
    final result = <Map<String, Object?>>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item is String) {
        result.add({'valueOrLabel': item});
      } else if (item is ElementHandle) {
        final token = ++_selectToken;
        await item.evaluate('(option) => { option.__pwSelectToken = $token; }');
        result.add({'token': token});
      } else if (item is Map) {
        final entry = <String, Object?>{};
        for (final key in ['value', 'label']) {
          final v = item[key];
          if (v == null) continue;
          if (v is! String) {
            throw ArgumentError('options[$i].$key: expected string, got '
                '${_jsTypeName(v)}');
          }
          entry[key] = v;
        }
        final index = item['index'];
        if (index != null) {
          if (index is! int) {
            throw ArgumentError('options[$i].index: expected integer, got '
                '${_jsTypeName(index)}');
          }
          entry['index'] = index;
        }
        result.add(entry);
      } else {
        throw ArgumentError(
            'options[$i]: expected object, got ${_jsTypeName(item)}');
      }
    }
    return result;
  }

  static String _jsTypeName(Object? value) => switch (value) {
        null => 'null',
        num() => 'number',
        String() => 'string',
        bool() => 'boolean',
        _ => 'object',
      };

  @override
  Future<void> dragTo(Locator target,
          {({double x, double y})? sourcePosition,
          ({double x, double y})? targetPosition,
          int? steps,
          bool trial = false,
          Duration? timeout,
          bool strict = true,
          bool force = false}) =>
      _call('dragAndDrop', {'selector': _selector.description}, () async {
        final deadline = DateTime.now().add(timeout ?? _defaultTimeout);
        Duration remaining() {
          final left = deadline.difference(DateTime.now());
          return left.isNegative ? Duration.zero : left;
        }

        // Upstream's frames.ts#dragAndDrop: "move and down" on the source,
        // then "move and up" on the target, in [steps] moves.
        final mouse = _corePage.mouse;
        final source = await _waitForActionable(
            states: const ['visible', 'stable'],
            timeout: remaining(),
            strict: strict,
            force: force,
            position: sourcePosition,
            action: 'move and down',
            trial: trial);
        await _performPointerAction('move and down', () async {
          final from = await _corePage.clickPointForTarget(
              source.frame, source.resolver,
              position: sourcePosition);
          await mouse.move(from.x, from.y);
          await mouse.down();
          return null;
        }, trial: trial);

        // No locator handlers here: they would move the mouse in the middle
        // of the drag.
        final destination = await (target as LocatorImpl)._waitForActionable(
            states: const ['visible', 'stable'],
            timeout: remaining(),
            strict: strict,
            force: force,
            position: targetPosition,
            action: 'move and up',
            trial: trial,
            preChecks: false);
        await _performPointerAction('move and up', () async {
          final to = await _corePage.clickPointForTarget(
              destination.frame, destination.resolver,
              position: targetPosition);
          await mouse.move(to.x, to.y, steps: steps ?? 1);
          await mouse.up();
          return null;
        }, trial: trial);
      });

  @override
  Future<void> scrollIntoViewIfNeeded(
          {Duration? timeout, bool strict = true}) =>
      _call('scrollIntoViewIfNeeded', {'selector': _selector.description},
          () async {
        // dom.ts#_waitAndScrollIntoViewIfNeeded: the element is waited to be
        // stable, then the engine scrolls it (also a display: contents one,
        // through its children). A node with no layout box (display: none)
        // is retried as any action, with upstream's backoff.
        var attempt = 0;
        await _poll(timeout ?? _defaultTimeout, () async {
          if (attempt == 0) {
            logToCall('attempting scroll into view action');
          } else {
            logToCall('retrying scroll into view action');
            const waits = [0, 20, 100, 100, 500];
            final wait = waits[
                attempt - 1 < waits.length ? attempt - 1 : waits.length - 1];
            if (wait > 0) {
              logToCall('  waiting ${wait}ms');
              await Future<void>.delayed(Duration(milliseconds: wait));
            }
          }
          attempt++;
          logToCall('  waiting for element to be stable');
          final resolved = await _resolveFrames(strict);
          final parts = resolved.parts;
          // `run` resolves the element (and reports not found, strict...) and
          // waits for its box to be the same on two consecutive animation
          // frames, as injectedScript.ts#_checkElementIsStable.
          _unwrap(await resolved.frame.evaluateInjected('''
                () => window.__pwDart.run(${jsonEncode(parts)}, $strict,
                    ['stable'], (el) => null)
              '''), parts);
          final handle = await resolved.frame
              .evaluateHandleInjected('() => ${_resolverJs(parts, strict)}');
          final String outcome;
          try {
            outcome =
                await resolved.frame.page.scrollRectIntoViewIfNeeded(handle);
          } finally {
            await handle.dispose().catchError((Object _) {});
          }
          if (outcome == 'error:notvisible') {
            throw _NotResolved('element is not visible');
          }
          if (outcome == 'error:notconnected') {
            if (_isHandleOnly) throw ElementNotAttachedError();
            throw _NotResolved('element is not attached to the DOM');
          }
        });
      });

  @override
  Future<void> selectText({Duration? timeout, bool strict = true}) =>
      _call('selectText', {'selector': _selector.description}, () async {
        // injectedScript.ts#selectText: a <label> selects its control.
        await _run('''
        if (window.__pwDart.selectText(el) === 'error:notconnected')
          throw new Error('Element is not attached to the DOM');
      ''', states: const ['visible'], timeout: timeout, strict: strict);
      });

  @override
  Future<void> dispatchEvent(String type,
          {Map<String, dynamic>? eventInit,
          Duration? timeout,
          bool strict = true}) =>
      _call(
          'dispatchEvent',
          {'selector': _selector.description, 'type': type},
          // eventInit is serialized like an evaluation argument, so a
          // handle in it (a DataTransfer) arrives as the object.
          () => withArgument(
              eventInit ?? const <String, dynamic>{}, (init) => _run('''
        window.__pwDart.dispatchEvent(el, ${jsonEncode(type)}, $init);
      ''', timeout: timeout, strict: strict)));

  // ----------------------------------------------------------------- state

  @override
  Future<String> textContent({Duration? timeout, bool strict = true}) =>
      _call('textContent', {'selector': _selector.description}, () async {
        final result = await _run('return el.textContent;',
            timeout: timeout, strict: strict);
        return result?.toString() ?? '';
      });

  @override
  Future<String> innerText({Duration? timeout, bool strict = true}) =>
      _call('innerText', {'selector': _selector.description}, () async {
        final result = await _run(
            "if (el.namespaceURI !== 'http://www.w3.org/1999/xhtml') "
            "throw new Error('Node is not an HTMLElement'); "
            'return el.innerText;',
            timeout: timeout,
            strict: strict);
        return result?.toString() ?? '';
      });

  @override
  Future<String> innerHTML({Duration? timeout, bool strict = true}) =>
      _call('innerHTML', {'selector': _selector.description}, () async {
        final result = await _run('return el.innerHTML;',
            timeout: timeout, strict: strict);
        return result?.toString() ?? '';
      });

  @override
  Future<String> inputValue({Duration? timeout, bool strict = true}) =>
      _call('inputValue', {'selector': _selector.description}, () async {
        final result = await _run(
            "const t = window.__pwDart.retarget(el, 'follow-label'); "
            "if (!t || t.nodeType !== 1 || (t.nodeName !== 'INPUT' && "
            "t.nodeName !== 'TEXTAREA' && t.nodeName !== 'SELECT')) "
            "throw new Error('Node is not an <input>, <textarea> or <select> element'); "
            "return t.value;",
            timeout: timeout,
            strict: strict);
        return result?.toString() ?? '';
      });

  @override
  Future<String?> getAttribute(String name,
          {Duration? timeout, bool strict = true}) =>
      _call('getAttribute', {'selector': _selector.description, 'name': name},
          () async {
        final result = await _run(
            'return el.getAttribute(${jsonEncode(name)});',
            timeout: timeout,
            strict: strict);
        return result as String?;
      });

  @override
  Future<int> count() => _call(
      'queryCount',
      {'selector': _selector.description},
      // Retried like upstream's queryCount: a navigation that tears the
      // context down mid-query is not an answer.
      () => _poll(_defaultTimeout, () async {
            if (_isAnyFrame) {
              _checkFrameParts();
              // Upstream's queryCount: only the frames with matches answer,
              // and more than one of them is an error, not a sum.
              final matches = await _resolveAnyFrame(false);
              if (matches.isEmpty) return 0;
              if (matches.length > 1) {
                throw ElementError(
                    'frameLocator() matched elements in multiple frames, '
                    'while querying "$this"');
              }
              final match = matches.single;
              final result = await match.frame.evaluateInjected(
                  '() => window.__pwDart.guard('
                  '() => window.__pwDart.count(${jsonEncode(match.parts)}))');
              return (_unwrapGuard(result) as num).toInt();
            }
            final ({
              CoreFrame frame,
              List<Map<String, dynamic>> parts
            }) resolved;
            try {
              resolved = await _resolveFrames(false);
            } on _NotResolved {
              // An iframe that is not there holds no elements.
              return 0;
            }
            final result = await resolved.frame.evaluateInjected(
                '() => window.__pwDart.guard('
                '() => window.__pwDart.count(${jsonEncode(resolved.parts)}))');
            return (_unwrapGuard(result) as num).toInt();
          }));

  @override
  Future<bool> isVisible({bool strict = true}) =>
      _call('isVisible', {'selector': _selector.description}, () async {
        try {
          final result = await _runOnce(
              'return window.__pwDart.elementState(el, "visible").matches;',
              strict: strict,
              whenMissing: false);
          return result == true;
        } on _NotResolved {
          return false;
        } on PlaywrightException catch (error) {
          // Upstream's isVisible: a bad selector or a strict violation is
          // reported, but a context torn down by a navigation mid-call just
          // means nothing is visible yet.
          if (error is StrictModeViolation ||
              error is InvalidSelectorError ||
              error is ElementError) {
            rethrow;
          }
          return false;
        }
      });

  @override
  Future<bool> isHidden({bool strict = true}) async =>
      !await isVisible(strict: strict);

  @override
  Future<bool> isEnabled({Duration? timeout, bool strict = true}) =>
      _call('isEnabled', {'selector': _selector.description}, () async {
        final result = await _run(
            'return window.__pwDart.elementState(el, "enabled").matches;',
            timeout: timeout,
            strict: strict);
        return result == true;
      });

  @override
  Future<bool> isDisabled({Duration? timeout, bool strict = true}) async =>
      !await isEnabled(timeout: timeout, strict: strict);

  @override
  Future<bool> isEditable({Duration? timeout, bool strict = true}) =>
      _call('isEditable', {'selector': _selector.description}, () async {
        final result = await _run(
            'return window.__pwDart.elementState(el, "editable").matches;',
            timeout: timeout,
            strict: strict);
        return result == true;
      });

  @override
  Future<bool> isChecked({Duration? timeout, bool strict = true}) async {
    final result = await _run(
        'return window.__pwDart.elementState(el, "checked").matches;',
        timeout: timeout,
        strict: strict);
    return result == true;
  }

  @override
  Future<BoundingBox?> boundingBox(
      {Duration? timeout, bool strict = true}) async {
    // Upstream's `_withElement(h => h.boundingBox())`: the box comes from
    // the protocol, in the top-level viewport.
    final target = await _waitForActionable(
        states: const [], timeout: timeout, strict: strict);
    final handle =
        await target.frame.evaluateHandleInjected('() => ${target.resolver}');
    try {
      final rect = await _corePage.getBoundingBox(handle);
      if (rect == null) return null;
      return BoundingBox(rect.x, rect.y, rect.width, rect.height);
    } finally {
      await handle.dispose().catchError((Object _) {});
    }
  }

  @override
  Future<String?> ariaRole({Duration? timeout, bool strict = true}) async {
    final result = await _run('return window.__pwDart.getAriaRole(el);',
        timeout: timeout, strict: strict);
    return result as String?;
  }

  @override
  Future<String> accessibleName({Duration? timeout, bool strict = true}) async {
    final result = await _run(
        'return window.__pwDart.normalizeWhiteSpace(window.__pwDart.accessibleName(el, false));',
        timeout: timeout,
        strict: strict);
    return result?.toString() ?? '';
  }

  @override
  Future<String> ariaSnapshot(
      {Duration? timeout,
      bool strict = true,
      int? depth,
      bool boxes = false,
      AriaSnapshotMode mode = AriaSnapshotMode.defaultMode}) async {
    if (mode == AriaSnapshotMode.ai) {
      return renderAriaSnapshotAsYaml(await ariaSnapshotJsonWithFrames(
          mode: mode,
          depth: depth,
          boxes: boxes,
          timeout: timeout,
          strict: strict));
    }
    final options = jsonEncode({'depth': depth, 'boxes': boxes});
    final result = await _run(
        'return window.__pwDart.ariaSnapshot(el, $options);',
        timeout: timeout,
        strict: strict);
    return result?.toString() ?? '';
  }

  @override
  Future<List<Object>> ariaSnapshotJSON(
      {Duration? timeout,
      bool strict = true,
      int? depth,
      bool boxes = false,
      AriaSnapshotMode mode = AriaSnapshotMode.defaultMode}) async {
    if (mode == AriaSnapshotMode.ai) {
      return List<Object>.from(await ariaSnapshotJsonWithFrames(
          mode: mode,
          depth: depth,
          boxes: boxes,
          timeout: timeout,
          strict: strict));
    }
    final options = jsonEncode({'depth': depth, 'boxes': boxes});
    final result = await _run(
        'return window.__pwDart.ariaSnapshotJSON(el, $options);',
        timeout: timeout,
        strict: strict);
    return List<Object>.from(result as List);
  }

  @override
  Future<AccessibilitySnapshot> accessibilitySnapshot(
      {bool interestingOnly = true,
      Duration? timeout,
      bool strict = true}) async {
    final options = jsonEncode({'includeGenericRole': !interestingOnly});
    final raw = await _run('return window.__pwDart.ariaTree(el, $options);',
        timeout: timeout, strict: strict);
    return AccessibilitySnapshot(
      title: await _frame.title(),
      root: AccessibilityNode.fromInjectedJson(raw, AccessibilityRefCounter()),
    );
  }

  // ------------------------------------------------------------ evaluation

  /// locator.ts#evaluate: the element is resolved as a handle and the
  /// function runs on it, so a promise is awaited and the value comes back
  /// through the evaluation serializer, as [ElementHandle.evaluate]'s.
  @override
  Future<dynamic> evaluate(String expression,
      {Object? arg,
      Duration? timeout,
      bool strict = true,
      EvaluationWorld? world}) async {
    final handle = await elementHandle(timeout: timeout, strict: strict);
    try {
      return await handle.evaluate(expression, arg: arg, world: world);
    } finally {
      await handle.dispose().catchError((Object _) {});
    }
  }

  @override
  Future<dynamic> evaluateAll(String expression,
          {Object? arg, EvaluationWorld? world}) =>
      world == EvaluationWorld.utility
          ? _evaluateAllInUtility(expression, arg)
          : withArgument(arg, (argJs) async {
              final ({
                CoreFrame frame,
                List<Map<String, dynamic>> parts
              }) resolved;
              try {
                resolved = await _resolveFrames(false);
              } on _NotResolved {
                // No frame, no elements: the function still runs, on an empty
                // array.
                return _unwrapGuard(await _frame.coreFrame.evaluateInjected(
                    '() => window.__pwDart.guard(() => ($expression)([], $argJs))'));
              }
              // frames.ts#evalOnSelectorAll: the elements, as one array handle,
              // then the function on it, so a promise is awaited and the value
              // goes through the evaluation serializer.
              final elements = await resolved.frame.evaluateHandleInjected(
                  '() => window.__pwDart.queryAll(${jsonEncode(resolved.parts)})');
              final array = FrameImpl(resolved.frame, _frame.page() as PageImpl)
                  .wrapHandle(elements);
              try {
                return await array.evaluate(expression, arg: arg);
              } finally {
                await array.dispose().catchError((Object _) {});
              }
            });

  /// frameSelectors.ts#queryArrayInWorld: the selector is resolved where
  /// the injected engine resolves it (the main world, which also holds the
  /// `internal:handle` registry of element handles), and the elements are
  /// moved over to the utility world, where the function runs on them.
  Future<dynamic> _evaluateAllInUtility(String expression, Object? arg) async {
    final call = '(args) => ($expression)(args[0], args[1])';
    final ({CoreFrame frame, List<Map<String, dynamic>> parts}) resolved;
    try {
      resolved = await _resolveFrames(false);
    } on _NotResolved {
      return _frame.evaluate(call,
          arg: [<Object?>[], arg ?? undefined], world: EvaluationWorld.utility);
    }
    final frame = FrameImpl(resolved.frame, _frame.page() as PageImpl);
    final array = frame.wrapHandle(await resolved.frame.evaluateHandleInjected(
        '() => window.__pwDart.queryAll(${jsonEncode(resolved.parts)})'));
    final elements = <JSHandle>[];
    try {
      final length = await array.evaluate('(a) => a.length') as int;
      for (var i = 0; i < length; i++) {
        elements.add(await array.getProperty('$i'));
      }
      return await frame.evaluate(call,
          arg: [elements, arg ?? undefined], world: EvaluationWorld.utility);
    } finally {
      for (final handle in [array, ...elements]) {
        await handle.dispose().catchError((Object _) {});
      }
    }
  }

  @override
  Future<JSHandle> evaluateHandle(String expression,
      {Duration? timeout, bool strict = true}) async {
    // Wait for the element first so a handle is only taken once it exists.
    final target = await _waitForActionable(
        states: const [], timeout: timeout, strict: strict);
    final handle = await target.frame
        .evaluateHandleInjected('() => ($expression)(${target.resolver})');
    return _wrapHandle(handle);
  }

  @override
  Future<ElementHandle> elementHandle(
      {Duration? timeout, bool strict = true}) async {
    final target = await _waitForActionable(
        states: const [], timeout: timeout, strict: strict);
    final handle =
        await target.frame.evaluateHandleInjected('() => ${target.resolver}');
    // The element lives in the frame the selector led to, not necessarily
    // this locator's.
    final wrapped = identical(target.frame, _frame.coreFrame)
        ? _wrapHandle(handle)
        : FrameImpl(target.frame, _frame.page() as PageImpl).wrapHandle(handle);
    if (wrapped is! ElementHandle) {
      throw StateError(
          '${_selector.description} did not resolve to an element');
    }
    return wrapped;
  }

  @override
  Future<List<ElementHandle>> elementHandles() async {
    final total = await count();
    return [
      for (var i = 0; i < total; i++) await nth(i).elementHandle(),
    ];
  }

  JSHandle _wrapHandle(CoreJSHandle handle) {
    if (handle is CoreElementHandle) {
      return ElementHandleImpl(handle, frame: _frame);
    }
    return JSHandleImpl(handle);
  }

  // --------------------------------------------------------------- waiting

  /// Upstream's `frame.waitForSelector`/`elementHandle.waitForSelector` on
  /// this locator: [waitFor], then a handle to the element for the
  /// attached/visible states (null for detached/hidden), in one call log.
  Future<ElementHandle?> waitForSelector(
          {WaitForSelectorState state = WaitForSelectorState.visible,
          Duration? timeout,
          bool strict = false}) =>
      runWithCallLog(() async {
        await waitFor(state: state, timeout: timeout, strict: strict);
        if (state == WaitForSelectorState.detached ||
            state == WaitForSelectorState.hidden) {
          return null;
        }
        final beforeAdoptNode = currentActionTestHooks?.beforeAdoptNode;
        if (beforeAdoptNode != null) await beforeAdoptNode();
        return elementHandle(timeout: timeout, strict: strict);
      });

  @override
  Future<void> waitFor(
          {WaitForSelectorState state = WaitForSelectorState.visible,
          Duration? timeout,
          bool strict = true}) =>
      _call('waitForSelector',
          {'selector': _selector.description, 'state': state.name}, () async {
        // Upstream's frames.ts#waitForSelector, call log included: `waiting
        // for locator('div') to be visible`, then `locator resolved to
        // hidden <div>` each time a different element turns up.
        final subject = _logDescription;
        final waitingFor = subject == null
            ? null
            : state == WaitForSelectorState.attached
                ? subject
                : '$subject to be ${state.name}';
        void logResolved(Map map) => _logResolution(map,
            visibility: map['visible'] == true ? 'visible ' : 'hidden ');
        switch (state) {
          case WaitForSelectorState.attached:
          case WaitForSelectorState.visible:
            final wantVisible = state == WaitForSelectorState.visible;
            await _poll(timeout ?? _defaultTimeout, waitingFor: waitingFor,
                () async {
              await _actionPreChecks();
              final resolved = await _resolveFrames(strict);
              final map = Map.of(await resolved.frame.evaluateInjected('''
                () => window.__pwDart.run(${jsonEncode(resolved.parts)},
                    $strict, [],
                    (el) => window.__pwDart.elementState(el, 'visible').matches)
              ''') as Map);
              if (map['preview'] != null) {
                logResolved({...map, 'visible': map['value']});
                map.remove('preview');
              }
              final visible = _unwrap(map, resolved.parts);
              if (wantVisible && visible != true) throw _NotResolved('');
            });
            return;
          case WaitForSelectorState.detached:
          case WaitForSelectorState.hidden:
            final wantDetached = state == WaitForSelectorState.detached;
            await _poll(timeout ?? _defaultTimeout, waitingFor: waitingFor,
                () async {
              final ({
                CoreFrame frame,
                List<Map<String, dynamic>> parts
              }) resolved;
              try {
                resolved = await _resolveFrames(strict);
              } on _NotResolved {
                // The frame the element would live in is not there: nor is
                // the element.
                return null;
              }
              final result =
                  _unwrapGuard(await resolved.frame.evaluateInjected('''
                () => window.__pwDart.guard(() => {
                  const els = window.__pwDart.queryAll(${jsonEncode(resolved.parts)});
                  if (!els.length) return { count: 0 };
                  const visible = els.map(el => window.__pwDart.elementState(el, 'visible').matches);
                  return {
                    count: els.length,
                    preview: window.__pwDart.previewNode(els[0]),
                    visible: visible[0],
                    anyVisible: visible.some(v => v),
                  };
                })
              '''), resolved.parts) as Map;
              if (result['count'] == 0) return null;
              logResolved(result);
              if (wantDetached || result['anyVisible'] == true) {
                throw _NotResolved('');
              }
              return null;
            });
            return;
        }
      });

  // ----------------------------------------------------------------- expect

  /// Set by [frameExpect]: the expect is the frame's own (`frame._expect`
  /// without a selector), checked on `:root`.
  bool _expectWithoutSelector = false;

  /// Upstream's `locator._expect` (client frame.ts#_expect), with the server
  /// side of the call (frames.ts#expect and #_expectInternal) run here.
  ///
  /// [options] are upstream's FrameExpectParams other than `expression`,
  /// `isNot` and `timeout`, with the same names (`expectedText`,
  /// `expectedNumber`, `expectedValue`, `expressionArg`, `useInnerText`).
  /// [title] is the matcher's step title (`Expect "not toBeChecked"`), which
  /// opens the call log as upstream's frameDispatcher does. A zero [timeout]
  /// waits forever, as upstream's.
  ///
  /// An aborted [signal] ends the wait as a timeout would, with
  /// `operation was aborted: <reason>` in the call log; one that is already
  /// aborted fails at once, without touching the page (client
  /// frame.ts#_expect's AbortError).
  Future<ExpectResult> expectImpl(String expression,
      {required bool isNot,
      required Duration timeout,
      String? title,
      AbortSignal? signal,
      Map<String, Object?> options = const {}}) {
    if (signal != null && signal.aborted) {
      return Future.value(ExpectResult(
          matches: isNot,
          errorMessage: 'Error: ${assertionAbortedMessage(signal.reason)}'));
    }
    return instrumented(
      page: _corePage,
      type: 'Frame',
      method: 'expect',
      params: {
        'selector': _selector.description,
        'expression': expression,
        'isNot': isNot,
      },
      body: () => runWithCallLog(() async {
        final callLog = currentCallLog!;
        final firstLine = callLog.lines.length;
        final params = <String, Object?>{
          ...options,
          'expression': expression,
          'isNot': isNot,
        };
        final outcome = await _expectLoop(
            params, isNot, timeout, title ?? 'expect', signal);
        if (outcome.passed) return ExpectResult(matches: !isNot);
        return ExpectResult(
          matches: isNot,
          hasReceived: outcome.hasReceived,
          received: outcome.received,
          ariaSnapshot: outcome.ariaSnapshot,
          log: compressCallLog(callLog.lines.sublist(firstLine)),
          timedOut: outcome.timedOut,
          errorMessage: outcome.customErrorMessage == null
              ? null
              : 'Error: ${outcome.customErrorMessage}',
        );
      }),
    );
  }

  /// Upstream's `progress.race` for an expect: [future], unless the
  /// deadline passes or [signal] is aborted first, which throw
  /// [_ExpectStopped]. What [future] does after that is ignored.
  static Future<T> _expectRace<T>(
      Future<T> future, DateTime? deadline, AbortSignal? signal) {
    if (signal != null && signal.aborted) {
      future.ignore();
      throw _ExpectStopped(aborted: true, reason: signal.reason);
    }
    if (deadline == null && signal == null) return future;
    final racers = <Future<T>>[future];
    if (deadline != null) {
      final left = deadline.difference(DateTime.now());
      racers.add(Future<T>.delayed(left.isNegative ? Duration.zero : left,
          () => throw const _ExpectStopped()));
    }
    if (signal != null) {
      racers.add(signal.whenAborted.then<T>(
          (reason) => throw _ExpectStopped(aborted: true, reason: reason)));
    }
    return Future.any(racers);
  }

  /// frames.ts#expect: the locator handlers checkpoint, a one-shot check
  /// that ignores the timeout (so `timeout: 1` still passes on a page that
  /// already matches), then retries with upstream's backoff until the
  /// deadline. What the last unsuccessful check received is what the
  /// failure reports.
  Future<_ExpectOutcome> _expectLoop(Map<String, Object?> params, bool isNot,
      Duration timeout, String title, AbortSignal? signal) async {
    final last = _ExpectIntermediate();
    final noTimeout = timeout <= Duration.zero;
    // A page-level expect (toHaveTitle, toHaveURL) has no selector: its
    // title names no locator and nothing is waited for.
    logToCall('$title${_expectWithoutSelector ? '' : ' $this'}'
        '${noTimeout ? '' : ' with timeout ${timeout.inMilliseconds}ms'}');
    final deadline = noTimeout ? null : DateTime.now().add(timeout);

    _ExpectOutcome failure(Object error, {bool timedOut = false}) {
      String? custom;
      if (error is InvalidSelectorError) {
        // Upstream's message carries no call log of its own.
        final message = error.message;
        final cut = message.indexOf('\nCall log:');
        custom = cut == -1 ? message : message.substring(0, cut);
      } else if (error is _ExpectFatal) {
        custom = error.message.startsWith('Error: ')
            ? error.message.substring('Error: '.length)
            : error.message;
      } else if (last.isSet) {
        return _ExpectOutcome(false,
            hasReceived: last.hasReceived,
            received: last.received,
            ariaSnapshot: last.ariaSnapshot,
            timedOut: timedOut,
            customErrorMessage: last.errorMessage);
      }
      return _ExpectOutcome(false,
          timedOut: timedOut, customErrorMessage: custom);
    }

    // The deadline passed or the signal was aborted: upstream's progress
    // rejects (logging the abort), and frames.ts#expect reports what the last
    // check saw.
    _ExpectOutcome stopped(_ExpectStopped stop) {
      if (stop.aborted) {
        logToCall('operation was aborted: ${abortReasonText(stop.reason)}');
      }
      return failure(stop, timedOut: !stop.aborted);
    }

    // Upstream's isNonRetriableError: these end the wait at once.
    bool nonRetriable(Object error) =>
        error is InvalidSelectorError ||
        error is _ExpectFatal ||
        _frame.coreFrame.isDetached;

    // Steps 1 and 2: the checkpoint and the one-shot check.
    try {
      if (!_expectWithoutSelector) logToCall('waiting for $this');
      // The checkpoint is bounded by the deadline and the signal; the
      // one-shot check is not, so `timeout: 1` still looks at the page once.
      await _expectRace(_actionPreChecks(), deadline, signal);
      final oneShot = await _expectInternal(params, isNot, last);
      if (oneShot != isNot) return const _ExpectOutcome(true);
    } on _ExpectStopped catch (stop) {
      return stopped(stop);
    } catch (error) {
      if (_isClosedError(error)) {
        logToCall(error is PlaywrightException ? error.message : '$error');
        return failure(error);
      }
      if (nonRetriable(error)) return failure(error);
    }

    // Step 3: frames.ts#retryWithProgressAndBackoff.
    final backoff = [20, 50, 100, 100, 500];
    if (!noTimeout) {
      while (backoff.isNotEmpty && backoff.last > timeout.inMilliseconds / 5) {
        backoff.removeLast();
      }
    }
    final delays = [0, ...backoff];
    var attempt = 0;
    while (true) {
      final delay =
          delays[attempt < delays.length ? attempt : delays.length - 1];
      attempt++;
      try {
        if (deadline != null && !DateTime.now().isBefore(deadline)) {
          throw const _ExpectStopped();
        }
        if (delay > 0) {
          await _expectRace(Future<void>.delayed(Duration(milliseconds: delay)),
              deadline, signal);
        }
        final matches = await _expectRace(() async {
          await _actionPreChecks();
          return _expectInternal(params, isNot, last);
        }(), deadline, signal);
        if (matches != isNot) return const _ExpectOutcome(true);
      } on _ExpectStopped catch (stop) {
        return stopped(stop);
      } catch (error) {
        if (_isClosedError(error)) {
          logToCall(error is PlaywrightException ? error.message : '$error');
          return failure(error);
        }
        if (nonRetriable(error)) return failure(error);
      }
    }
  }

  static bool _isClosedError(Object error) =>
      error is PlaywrightException &&
      (error.message == 'Target crashed' ||
          error.message == 'Target page, context or browser has been closed');

  /// frames.ts#_expectInternal: one check on the page. Returns whether it
  /// matched; when it did not match the way the caller wants, [last] keeps
  /// what was received for the failure message.
  Future<bool> _expectInternal(
      Map<String, Object?> params, bool isNot, _ExpectIntermediate last) async {
    final expression = params['expression'] as String;
    final isArray =
        expression == 'to.have.count' || expression.endsWith('.array');

    Map? result;
    try {
      final resolved = await _resolveFrames(!isArray);
      // `expectedValue` travels as an evaluation argument, so a [DateTime]
      // arrives as a `Date` and `undefined` as `undefined`; a received JS
      // property comes back through the evaluation serializer for the same
      // reason (dispatcher's parseArgument and serializeResult upstream).
      final jsonParams = {...params}..remove('expectedValue');
      final expectedValueJs = params.containsKey('expectedValue')
          ? argumentExpression(serializeArgument(params['expectedValue']))
          : 'undefined';
      result = await resolved.frame.evaluateInjected('() => { '
          'const r = window.__pwDart.expectOnSelector('
          '${jsonEncode(resolved.parts)}, Object.assign('
          '${jsonEncode(jsonParams)}, { expectedValue: $expectedValueJs })); '
          "if (r && r.hasReceived && ${jsonEncode(expression)} === 'to.have.property') "
          'r.received = ($kEvaluationSerializerSource)(r.received); '
          'return r; }') as Map?;
      switch (result?['error']) {
        case 'invalid':
          throw _invalidSelector(result!);
        case 'strict':
          // Upstream's strict check throws in the page, an error in evaluate.
          throw _ExpectFatal(_strictViolation(result!, resolved.parts).message);
        case 'fatal':
          throw _ExpectFatal('${result!['message']}');
        case 'detached':
          throw _NotResolved('element is not attached');
      }
      if (result?['notfound'] == true) result = null;
    } on _NotResolved {
      // The frame the elements would live in is not there: nor are they.
      result = null;
    } on ElementError catch (error) {
      throw _ExpectFatal(error.message);
    } on StrictModeViolation catch (error) {
      throw _ExpectFatal(error.message);
    }

    Object? received;
    var hasReceived = false;
    bool matches;
    var missingReceived = false;
    String? ariaSnapshot;
    if (result != null) {
      hasReceived = result['hasReceived'] == true;
      received = hasReceived ? result['received'] : null;
      if (hasReceived && expression == 'to.have.property') {
        received = parseEvaluationResult(received);
      }
      matches = result['matches'] == true;
      ariaSnapshot = result['ariaSnapshot'] as String?;
      final log = result['log'];
      if (log is String && log.isNotEmpty) logToCall(log);
    } else {
      // When no elements matched the selector, some assertions can still
      // pass.
      if (expression == 'to.have.count') {
        logToCall('  locator resolved to 0 elements');
        hasReceived = true;
        received = 0;
        matches = params['expectedNumber'] == 0;
      } else if (expression.endsWith('.array')) {
        logToCall('  locator resolved to 0 elements');
        hasReceived = true;
        received = const <Object?>[];
        matches = ((params['expectedText'] as List?)?.length ?? 0) == 0;
      } else if (!isNot && expression == 'to.be.hidden') {
        matches = true;
      } else if (isNot && expression == 'to.be.visible') {
        matches = false;
      } else if (!isNot && expression == 'to.be.detached') {
        matches = true;
      } else if (isNot && expression == 'to.be.attached') {
        matches = false;
      } else if (isNot && expression == 'to.be.in.viewport') {
        matches = false;
      } else {
        matches = isNot;
        missingReceived = true;
      }
      // Nothing to snapshot but the page itself.
      // A page that cannot answer (navigating, detached) only goes without
      // the snapshot: the failure itself is what the check found.
      if (matches == isNot && !isArray) {
        try {
          ariaSnapshot = await _frame.coreFrame.evaluateInjected(
                  '() => window.__pwDart.ariaSnapshotForExpectFailure()')
              as String?;
        } catch (_) {}
      }
    }

    // missingReceived avoids `unexpected value "undefined"` when the element
    // was not found.
    if (matches == isNot) {
      last
        ..errorMessage = missingReceived ? 'element(s) not found' : null
        ..hasReceived = hasReceived
        ..received = received
        ..ariaSnapshot = ariaSnapshot
        ..isSet = true;
      if (!missingReceived && received is! List) {
        logToCall('  unexpected value '
            '"${renderExpectValue(received, hasReceived: hasReceived)}"');
      }
    }
    return matches;
  }
}

/// What upstream's `frame._expect` answers a matcher with (client
/// frame.ts#ExpectResult).
class ExpectResult {
  /// Whether the condition held, before `isNot` is applied: a passing
  /// `.not` assertion answers `false`.
  final bool matches;

  /// Whether the page reported a value; upstream's `received` is undefined
  /// otherwise (an element that was never found, for instance).
  final bool hasReceived;

  /// The last value the page reported, as JSON.
  final Object? received;

  /// The call log, already compressed (`9 × ...`) and bulleted.
  final List<String>? log;

  /// Whether the assertion ran out of time, rather than failing at once.
  final bool timedOut;

  /// `Error: ...` when the check could not run (a bad selector, an element
  /// of the wrong kind, nothing found).
  final String? errorMessage;

  /// The aria snapshot of what the failed check looked at (client
  /// frame.ts#ExpectReceived's `ariaSnapshot`): the element, or the page
  /// when the element was hidden or missing. None for the matchers about
  /// every match (`toHaveCount`, the list forms) and `toMatchAriaSnapshot`.
  final String? ariaSnapshot;

  const ExpectResult({
    required this.matches,
    this.hasReceived = false,
    this.received,
    this.ariaSnapshot,
    this.log,
    this.timedOut = false,
    this.errorMessage,
  });
}

/// Upstream's `${received}` in the `unexpected value "..."` log line: the
/// value as JavaScript turns it into a string.
String renderExpectValue(Object? value, {bool hasReceived = true}) {
  if (!hasReceived) return 'undefined';
  if (value == null) return 'null';
  if (value is num) {
    if (value is double &&
        value == value.truncateToDouble() &&
        value.isFinite) {
      return value.toInt().toString();
    }
    return '$value';
  }
  if (value is List) {
    return value.map((v) => v == null ? '' : renderExpectValue(v)).join(',');
  }
  if (value is Map) return '[object Object]';
  return '$value';
}

/// Runs upstream's `locator._expect(expression, options)`: see
/// [LocatorImpl.expectImpl]. For package:playwright_test's matchers.
Future<ExpectResult> locatorExpect(Locator locator, String expression,
        {required bool isNot,
        required Duration timeout,
        String? title,
        AbortSignal? signal,
        Map<String, Object?> options = const {}}) =>
    (locator as LocatorImpl).expectImpl(expression,
        isNot: isNot,
        timeout: timeout,
        title: title,
        signal: signal,
        options: options);

/// Runs upstream's `frame._expect(expression, options)` without a selector,
/// as the page matchers (`toHaveTitle`, `toHaveURL`) do: the check runs on
/// the document's `:root`, and the call log names no locator.
Future<ExpectResult> frameExpect(Frame frame, String expression,
    {required bool isNot,
    required Duration timeout,
    String? title,
    AbortSignal? signal,
    Map<String, Object?> options = const {}}) {
  final root = frame.locator(':root') as LocatorImpl
    .._expectWithoutSelector = true;
  return root.expectImpl(expression,
      isNot: isNot,
      timeout: timeout,
      title: title,
      signal: signal,
      options: options);
}

/// matchers.ts#toHaveURL: a string expectation is resolved against the
/// context's `baseURL` first.
String expectedURLFor(Page page, String expected) => constructURLBasedOnBaseURL(
    (page.mainFrame() as FrameImpl)
        .coreFrame
        .page
        .browserContext
        ?.options
        .baseURL,
    expected);

/// An error in the page that ends an expect at once: upstream's JavaScript
/// error in evaluate, or a NonRecoverableDOMError.
class _ExpectFatal implements Exception {
  final String message;
  _ExpectFatal(this.message);
}

/// frames.ts's `lastIntermediateResult`.
class _ExpectIntermediate {
  bool isSet = false;
  bool hasReceived = false;
  Object? received;
  String? ariaSnapshot;
  String? errorMessage;
}

/// The expect's deadline passed, or its signal was aborted with [reason].
class _ExpectStopped implements Exception {
  final bool aborted;
  final Object? reason;
  const _ExpectStopped({this.aborted = false, this.reason});
}

class _ExpectOutcome {
  final bool passed;
  final bool hasReceived;
  final Object? received;
  final String? ariaSnapshot;
  final bool timedOut;
  final String? customErrorMessage;

  const _ExpectOutcome(this.passed,
      {this.hasReceived = false,
      this.received,
      this.ariaSnapshot,
      this.timedOut = false,
      this.customErrorMessage});
}

/// Signals "not there yet": the poll loop retries until its deadline.
///
/// [reason] is the call log line, in upstream's words; [fatal] is the error
/// upstream's `noAutoWaiting` fails with instead of retrying, when the
/// attempt has one.
/// How many times an action has been attempted, shared by the waits of one
/// pointer action so that the call log says `retrying` after a miss.
/// The attempts of one action, across the calls that make them.
///
/// [backoffs] counts the retries that wait upstream's backoff (dom.ts
/// `_retryAction`: 0, 20, 100, 100, then 500ms), the ones after the element
/// was hit-tested away or left the viewport; [pendingBackoff] says the next
/// attempt is one, and [announced] that its `retrying` line is already out.
class _Attempts {
  int count = 0;
  int backoffs = 0;
  bool pendingBackoff = false;
  bool announced = false;

  static const _waits = [0, 20, 100, 100, 500];

  /// Logs `retrying <action> action` and waits the backoff, when due.
  Future<void> backoff(String action, String suffix) async {
    if (!pendingBackoff) return;
    pendingBackoff = false;
    final wait =
        _waits[backoffs < _waits.length ? backoffs : _waits.length - 1];
    backoffs++;
    logToCall('retrying $action action$suffix');
    count++;
    announced = true;
    if (wait > 0) {
      logToCall('  waiting ${wait}ms');
      await Future<void>.delayed(Duration(milliseconds: wait));
    }
  }
}

class _NotResolved implements Exception {
  final Object reason;
  final String? fatal;
  _NotResolved(this.reason, {this.fatal});
  @override
  String toString() => reason.toString();
}

/// Resolves the `mask:` option of a screenshot into what the core takes.
///
/// A locator whose frame chain does not resolve is dropped, the way upstream
/// drops a mask that matches nothing.
Future<List<CoreScreenshotMask>> coreMaskFor(List<Locator> mask) async {
  final resolved = <CoreScreenshotMask>[];
  for (final locator in mask) {
    if (locator is! LocatorImpl) continue;
    final entry = await locator.resolveForMask();
    if (entry != null) resolved.add(entry);
  }
  return resolved;
}
