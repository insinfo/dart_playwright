// Derived from Playwright (https://github.com/microsoft/playwright),
// Copyright (c) Microsoft Corporation, licensed under the Apache License,
// Version 2.0. Ported to Dart and modified; the modifications are summarized
// in the NOTICE file of this package.
//
// Upstream source: packages/isomorphic/stringUtils.ts and
// packages/playwright-core/src/utils/isomorphic/locatorUtils.ts

import 'dart:convert';

import 'package:playwright_isomorphic/src/js_regexp.dart' as iso;
import 'package:playwright_isomorphic/src/selector_parser.dart' as iso;

/// How a piece of text is matched: a literal string (exact or a
/// case-insensitive substring) or a regular expression.
///
/// Mirrors `escapeForTextSelector`/`escapeForAttributeSelector` in upstream's
/// `packages/isomorphic/stringUtils.ts`: the `exact` flag is upstream's `s`/`i`
/// suffix, and a `RegExp` bypasses it entirely.
class TextMatch {
  final String? value;
  final bool exact;
  final RegExp? regex;

  const TextMatch.text(String this.value, {this.exact = false}) : regex = null;
  const TextMatch.pattern(RegExp this.regex)
      : value = null,
        exact = false;

  /// Builds a matcher from a [Pattern]: a [RegExp] matches as a regex, a
  /// [String] as a literal honouring [exact].
  factory TextMatch.from(Pattern pattern, {bool exact = false}) {
    if (pattern is RegExp) return TextMatch.pattern(pattern);
    return TextMatch.text(pattern.toString(), exact: exact);
  }

  Map<String, dynamic> toJson() {
    final re = regex;
    if (re != null) {
      return {
        'regex': {'source': re.pattern, 'flags': _regexFlags(re)},
      };
    }
    return {'value': value, 'exact': exact};
  }

  @override
  String toString() {
    final re = regex;
    if (re != null) return '/${re.pattern}/${_regexFlags(re)}';
    return '${jsonEncode(value)}${exact ? 's' : 'i'}';
  }

  static String _regexFlags(RegExp re) {
    final buffer = StringBuffer();
    if (!re.isCaseSensitive) buffer.write('i');
    if (re.isMultiLine) buffer.write('m');
    if (re.isDotAll) buffer.write('s');
    if (re.isUnicode) buffer.write('u');
    return buffer.toString();
  }
}

/// Options of the `internal:role` selector engine.
///
/// Mirrors `ByRoleOptions` in upstream's `locatorUtils.ts`.
class RoleOptions {
  final Object? checked; // bool or 'mixed'
  final bool? disabled;
  final bool? expanded;
  final bool? includeHidden;
  final int? level;
  final Pattern? name;
  final Object? pressed; // bool or 'mixed'
  final bool? selected;
  final Pattern? description;
  final bool exact;

  const RoleOptions({
    this.checked,
    this.disabled,
    this.expanded,
    this.includeHidden,
    this.level,
    this.name,
    this.pressed,
    this.selected,
    this.description,
    this.exact = false,
  });
}

/// A selector: an ordered list of engine parts, evaluated left to right, each
/// scoped by the results of the previous one.
///
/// The JSON shape is what `window.__pwDart` in
/// `injected/injected_script_source.dart` consumes.
class ParsedSelector {
  final List<Map<String, dynamic>> parts;

  const ParsedSelector(this.parts);

  /// Appends [more] to this selector, producing a new one.
  ParsedSelector append(List<Map<String, dynamic>> more) =>
      ParsedSelector([...parts, ...more]);

  ParsedSelector appendSelector(ParsedSelector other) => append(other.parts);

  /// True when the selector crosses at least one frame boundary.
  bool get hasFrameParts => parts.any((part) => part['engine'] == 'frame');

  /// Splits the selector on frame boundaries: `[a, frame, b, frame, c]`
  /// becomes `[[a], [b], [c]]`. The first group runs in the starting frame,
  /// each subsequent group inside the frame the previous group resolved to.
  List<List<Map<String, dynamic>>> splitOnFrames() {
    final groups = <List<Map<String, dynamic>>>[[]];
    for (final part in parts) {
      if (part['engine'] == 'frame') {
        groups.add([]);
      } else {
        groups.last.add(part);
      }
    }
    return groups;
  }

  String get description => parts.map(_describePart).join(' >> ');

  @override
  String toString() => description;

  /// One part in upstream's selector string syntax, so the description can
  /// be fed back to `asLocator` (the trace viewer and the error messages do).
  static String _describePart(Map<String, dynamic> part) {
    final described = _describeEngine(part);
    if (part['capture'] != true) return described;
    return part['engine'] == 'css' ? '*css=$described' : '*$described';
  }

  static String _describeEngine(Map<String, dynamic> part) {
    String nested() => jsonEncode(ParsedSelector(_nested(part)).description);
    switch (part['engine']) {
      case 'css':
        return part['body'] as String;
      case 'xpath':
        return 'xpath=${part['body']}';
      case 'text':
        if (part['body'] != null) {
          final engine = part['internal'] == true
              ? 'internal:text'
              : (part['light'] == true ? 'text:light' : 'text');
          return '$engine=${part['body']}';
        }
        return 'internal:text=${_describeText(part['text'])}';
      case 'label':
        return 'internal:label=${_describeText(part['text'])}';
      case 'attr':
        return 'internal:attr=[${part['name']}=${_describeText(part['text'])}]';
      case 'testid':
        return 'internal:testid=[${(part['names'] as List).join(',')}'
            '=${_describeText(part['text'])}]';
      case 'role':
        return _describeRole(part);
      case 'nth':
        return 'nth=${part['index']}';
      case 'visible':
        return 'visible=${part['value']}';
      case 'has':
        return 'internal:has=${nested()}';
      case 'hasNot':
        return 'internal:has-not=${nested()}';
      case 'hasText':
        return 'internal:has-text=${_describeText(part['text'])}';
      case 'hasNotText':
        return 'internal:has-not-text=${_describeText(part['text'])}';
      case 'and':
        return 'internal:and=${nested()}';
      case 'or':
        return 'internal:or=${nested()}';
      case 'chain':
        return 'internal:chain=${nested()}';
      case 'layout':
        final distance = part['distance'];
        return '${part['name']}=${nested()}'
            '${distance != null ? ',$distance' : ''}';
      case 'describe':
        return 'internal:describe=${jsonEncode(part['description'])}';
      case 'frame':
        return 'internal:control=enter-frame';
      case 'anyFrame':
        return 'internal:control=any-frame';
      case 'handle':
        return 'internal:handle';
      case 'ariaRef':
        return 'aria-ref=${part['body']}';
      case 'invalid':
        return '${part['source'] ?? part['message']}';
      default:
        return part['engine'].toString();
    }
  }

  /// Upstream's `getByRoleSelector` order.
  static String _describeRole(Map<String, dynamic> part) {
    final props = <String>[];
    void add(String name, Object? value) {
      if (value != null) props.add('[$name=$value]');
    }

    add('checked', part['checked']);
    add('disabled', part['disabled']);
    add('selected', part['selected']);
    add('expanded', part['expanded']);
    add('include-hidden', part['includeHidden']);
    add('level', part['level']);
    if (part['name'] != null) add('name', _describeText(part['name']));
    if (part['description'] != null) {
      add('description', _describeText(part['description']));
    }
    add('pressed', part['pressed']);
    return 'internal:role=${part['role']}${props.join()}';
  }

  static List<Map<String, dynamic>> _nested(Map<String, dynamic> part) =>
      (part['parts'] as List).cast<Map<String, dynamic>>();

  static String _describeText(dynamic json) {
    if (json is! Map) return '';
    if (json['regex'] != null) {
      final regex = json['regex'] as Map;
      return '/${regex['source']}/${regex['flags']}';
    }
    return '${jsonEncode(json['value'])}${json['exact'] == true ? 's' : 'i'}';
  }
}

/// Builders for the selector parts, mirroring upstream's `locatorUtils.ts`.
class Selectors {
  Selectors._();

  static const String defaultTestIdAttribute = 'data-testid';

  static Map<String, dynamic> css(String body) =>
      {'engine': 'css', 'body': body};

  static Map<String, dynamic> xpath(String body) =>
      {'engine': 'xpath', 'body': body};

  static Map<String, dynamic> nth(int index) =>
      {'engine': 'nth', 'index': index};

  static Map<String, dynamic> visible(bool value) =>
      {'engine': 'visible', 'value': value};

  static Map<String, dynamic> frame() => {'engine': 'frame'};

  /// Upstream's `internal:describe`: names the locator, matches what it is
  /// given.
  static Map<String, dynamic> describe(String description) =>
      {'engine': 'describe', 'description': description};

  /// Upstream's `internal:chain`: [inner] resolved inside each element
  /// matched so far, which is what `locator.locator(otherLocator)` appends.
  static Map<String, dynamic> chain(ParsedSelector inner) =>
      {'engine': 'chain', 'parts': inner.parts};

  /// The element registered under [id] by an element handle; only valid as
  /// the first part. See `ElementHandle` in the public API.
  static Map<String, dynamic> handle(String id) =>
      {'engine': 'handle', 'id': id};

  static Map<String, dynamic> has(ParsedSelector inner) =>
      {'engine': 'has', 'parts': inner.parts};

  static Map<String, dynamic> hasNot(ParsedSelector inner) =>
      {'engine': 'hasNot', 'parts': inner.parts};

  static Map<String, dynamic> and(ParsedSelector other) =>
      {'engine': 'and', 'parts': other.parts};

  static Map<String, dynamic> or(ParsedSelector other) =>
      {'engine': 'or', 'parts': other.parts};

  static Map<String, dynamic> hasText(Pattern text) => {
        'engine': 'hasText',
        'text': TextMatch.from(text).toJson(),
      };

  static Map<String, dynamic> hasNotText(Pattern text) => {
        'engine': 'hasNotText',
        'text': TextMatch.from(text).toJson(),
      };

  /// `getByText`: `internal:text=`.
  static Map<String, dynamic> byText(Pattern text, {bool exact = false}) => {
        'engine': 'text',
        'text': TextMatch.from(text, exact: exact).toJson(),
      };

  /// `getByLabel`: `internal:label=`.
  static Map<String, dynamic> byLabel(Pattern text, {bool exact = false}) => {
        'engine': 'label',
        'text': TextMatch.from(text, exact: exact).toJson(),
      };

  /// `internal:attr=[name=...]`, the engine behind `getByPlaceholder`,
  /// `getByAltText` and `getByTitle`.
  static Map<String, dynamic> byAttribute(String name, Pattern text,
          {bool exact = false}) =>
      {
        'engine': 'attr',
        'name': name,
        'text': TextMatch.from(text, exact: exact).toJson(),
      };

  static Map<String, dynamic> byPlaceholder(Pattern text,
          {bool exact = false}) =>
      byAttribute('placeholder', text, exact: exact);

  static Map<String, dynamic> byAltText(Pattern text, {bool exact = false}) =>
      byAttribute('alt', text, exact: exact);

  static Map<String, dynamic> byTitle(Pattern text, {bool exact = false}) =>
      byAttribute('title', text, exact: exact);

  /// `getByTestId`: matching is always exact, as upstream does.
  static Map<String, dynamic> byTestId(Pattern testId,
          {String attributeName = defaultTestIdAttribute}) =>
      {
        'engine': 'testid',
        'names': attributeName.split(','),
        'text': TextMatch.from(testId, exact: true).toJson(),
      };

  /// `getByRole`: `internal:role=`.
  static Map<String, dynamic> byRole(String role, RoleOptions options) {
    final part = <String, dynamic>{'engine': 'role', 'role': role};
    if (options.checked != null) part['checked'] = options.checked;
    if (options.disabled != null) part['disabled'] = options.disabled;
    if (options.expanded != null) part['expanded'] = options.expanded;
    if (options.includeHidden != null) {
      part['includeHidden'] = options.includeHidden;
    }
    if (options.level != null) part['level'] = options.level;
    if (options.pressed != null) part['pressed'] = options.pressed;
    if (options.selected != null) part['selected'] = options.selected;
    final name = options.name;
    if (name != null) {
      part['name'] = TextMatch.from(name, exact: options.exact).toJson();
    }
    final description = options.description;
    if (description != null) {
      part['description'] =
          TextMatch.from(description, exact: options.exact).toJson();
    }
    return part;
  }

  /// Parses a Playwright selector string into engine parts.
  ///
  /// The string is split by upstream's own parser (`selectorParser.ts`, ported
  /// in `playwright_isomorphic`), so `>>` chaining, quoting, the `*` capture,
  /// implicit engines (`//` is XPath, a quoted string is text, anything else
  /// is CSS) and the nested `internal:has=`/`and=`/`or=`/`chain=` bodies all
  /// follow upstream. Each upstream engine is then mapped onto the structured
  /// parts `window.__pwDart` evaluates. The CSS body itself is evaluated in
  /// the page by the ported `cssParser`, so Playwright's CSS extensions
  /// (`:has-text()`, `:visible`, `:nth-match()`, the layout selectors,
  /// `:light()`) all work.
  ///
  /// A selector that does not parse, or names an engine this port does not
  /// have, is not thrown here: it becomes an `invalid` part, and the first
  /// action on the locator fails with InvalidSelectorError, which is when
  /// upstream reports it too. Custom registered engines are not supported.
  static ParsedSelector parse(String selector) {
    try {
      return ParsedSelector(_fromParsed(iso.parseSelector(selector), selector));
    } on iso.InvalidSelectorError catch (error) {
      return ParsedSelector([_invalid(error.message, selector)]);
    } on _UnsupportedEngine catch (error) {
      return ParsedSelector([_invalid(error.message, selector)]);
    } catch (error) {
      return ParsedSelector([
        _invalid(
            'Malformed selector: $selector (${_errorMessage(error)})', selector)
      ]);
    }
  }

  static String _errorMessage(Object error) =>
      error is ArgumentError ? '${error.message}' : '$error';

  /// A part that fails the first action with [message]. [source] is the
  /// selector string it came from when the whole string failed to parse:
  /// upstream's locator keeps that string, and prints it (`Locator: ##`).
  static Map<String, dynamic> _invalid(String message, [String? source]) => {
        'engine': 'invalid',
        'message': message,
        if (source != null) 'source': source
      };

  /// The attribute engines: `id=foo` is `[id="foo"]`, piercing shadow roots.
  static const _attributeEngines = {
    'id',
    'data-testid',
    'data-test-id',
    'data-test',
  };

  static List<Map<String, dynamic>> _fromParsed(
      iso.ParsedSelector parsed, String source) {
    final parts = <Map<String, dynamic>>[];
    for (var i = 0; i < parsed.parts.length; i++) {
      final part = _fromPart(parsed.parts[i], source);
      if (parsed.capture == i) part['capture'] = true;
      parts.add(part);
    }
    return parts;
  }

  static Map<String, dynamic> _fromPart(
      iso.ParsedSelectorPart part, String source) {
    final name = part.name;
    final body = part.body;
    if (body is iso.NestedSelectorBody) {
      final nested = _fromParsed(body.parsed, source);
      switch (name) {
        case 'internal:has':
          return {'engine': 'has', 'parts': nested};
        case 'internal:has-not':
          return {'engine': 'hasNot', 'parts': nested};
        case 'internal:and':
          return {'engine': 'and', 'parts': nested};
        case 'internal:or':
          return {'engine': 'or', 'parts': nested};
        case 'internal:chain':
          return {'engine': 'chain', 'parts': nested};
        default:
          // left-of, right-of, above, below, near.
          return {
            'engine': 'layout',
            'name': name,
            'parts': nested,
            if (body.distance != null) 'distance': body.distance,
          };
      }
    }
    final text = part.source;
    if (name.endsWith(':light')) {
      final attribute = name.substring(0, name.length - ':light'.length);
      if (_attributeEngines.contains(attribute)) {
        return css(':light([$attribute=${jsonEncode(text)}])');
      }
    }
    if (_attributeEngines.contains(name)) {
      return css('[$name=${jsonEncode(text)}]');
    }
    switch (name) {
      case 'css':
        return css(text);
      case 'xpath':
        return xpath(text);
      case 'text':
        return {'engine': 'text', 'body': text, 'internal': false};
      case 'text:light':
        return {
          'engine': 'text',
          'body': text,
          'internal': false,
          'light': true
        };
      case 'nth':
        if (text == 'first') return nth(0);
        if (text == 'last') return nth(-1);
        final index = int.tryParse(text.trim());
        if (index == null) return _invalid('Malformed selector: nth=$text');
        return nth(index);
      case 'visible':
        return visible(text == 'true');
      case 'role':
        return _roleEngine(text);
      case 'internal:describe':
        final description = jsonDecode(text);
        if (description is! String) {
          return _invalid('Malformed selector: internal:describe=$text');
        }
        return describe(description);
      case 'internal:text':
        return {'engine': 'text', 'body': text, 'internal': true};
      case 'aria-ref':
        // injectedScript.ts#_createAriaRefEngine: a ref from the last `ai`
        // aria snapshot of the frame the query lands in.
        return {'engine': 'ariaRef', 'body': text};
    }
    if (name.startsWith('internal:')) return _parseInternalPart('$name=$text');
    final custom = customEngines[name];
    if (custom != null) {
      return {'engine': 'custom', 'name': name, 'body': text, 'source': custom};
    }
    throw _UnsupportedEngine(
        'Unknown engine "$name" while parsing selector $source');
  }

  /// The engines `selectors.register` added, by name, with the JavaScript
  /// expression that builds each one.
  ///
  /// Process-wide, like upstream's: an engine is a property of the code under
  /// test, not of one page.
  static final Map<String, String> customEngines = <String, String>{};

  /// The names a custom engine may not take.
  static const _builtinEngines = {
    'css',
    'css:light',
    'xpath',
    'xpath:light',
    'text',
    'text:light',
    'id',
    'id:light',
    'data-testid',
    'data-testid:light',
    'data-test-id',
    'data-test-id:light',
    'data-test',
    'data-test:light',
    'nth',
    'visible',
    'internal:control',
    'internal:has',
    'internal:has-not',
    'internal:has-text',
    'internal:has-not-text',
    'internal:and',
    'internal:or',
    'internal:chain',
    'internal:label',
    'internal:text',
    'internal:attr',
    'internal:testid',
    'internal:role',
    'internal:describe',
    'aria-ref',
    'role',
  };

  /// Port of upstream's `Selectors.register` validation, then records the
  /// engine. [source] is a JavaScript expression that evaluates to an object
  /// with `query(root, selector)` and/or `queryAll(root, selector)`.
  static void registerEngine(String name, String source) {
    if (!RegExp(r'^[a-zA-Z_0-9-]+$').hasMatch(name)) {
      throw ArgumentError(
          'Selector engine name may only contain [a-zA-Z0-9_] characters');
    }
    if (_builtinEngines.contains(name)) {
      throw ArgumentError('"$name" is a predefined selector engine');
    }
    if (customEngines.containsKey(name)) {
      throw ArgumentError(
          '"$name" selector engine has been already registered');
    }
    customEngines[name] = source;
  }

  static const _kAriaCheckedRoles = [
    'checkbox',
    'menuitemcheckbox',
    'option',
    'radio',
    'switch',
    'menuitemradio',
    'treeitem'
  ];
  static const _kAriaPressedRoles = ['button'];
  static const _kAriaSelectedRoles = [
    'gridcell',
    'option',
    'row',
    'tab',
    'rowheader',
    'columnheader',
    'treeitem'
  ];
  static const _kAriaExpandedRoles = [
    'application',
    'button',
    'checkbox',
    'combobox',
    'gridcell',
    'link',
    'listbox',
    'menuitem',
    'row',
    'rowheader',
    'tab',
    'treeitem',
    'columnheader',
    'menuitemcheckbox',
    'menuitemradio',
    'switch'
  ];
  static const _kAriaLevelRoles = ['heading', 'listitem', 'row', 'treeitem'];

  /// The public `role=` engine: `role=button[name="Hi"][pressed]`.
  ///
  /// Ports the attribute validation of upstream's `roleSelectorEngine.ts`; a
  /// bad attribute becomes an `invalid` part carrying upstream's message.
  static Map<String, dynamic> _roleEngine(String body) {
    final iso.AttributeSelector parsed;
    try {
      parsed = iso.parseAttributeSelector(body, true);
    } on iso.InvalidSelectorError catch (error) {
      return _invalid(error.message);
    }
    if (parsed.name.isEmpty) return _invalid('Role must not be empty');
    final role = parsed.name;
    final part = <String, dynamic>{'engine': 'role', 'role': role};
    String jsonish(Object? v) => v is String ? jsonEncode(v) : '$v';
    String? checkRole(String attr, List<String> roles) {
      if (roles.contains(role)) return null;
      final sorted = [...roles]..sort();
      return '"$attr" attribute is only supported for roles: '
          '${sorted.map((r) => '"$r"').join(', ')}';
    }

    String? checkValues(iso.AttributeSelectorPart attr, List<Object> values) {
      if (attr.op != '<truthy>' && !values.contains(attr.value)) {
        return '"${attr.name}" must be one of '
            '${values.map(jsonish).join(', ')}';
      }
      return null;
    }

    String? checkOp(iso.AttributeSelectorPart attr) {
      if (attr.op != '<truthy>' && attr.op != '=') {
        return '"${attr.name}" does not support "${attr.op}" matcher';
      }
      return null;
    }

    Map<String, dynamic> matcher(iso.AttributeSelectorPart attr) {
      final value = attr.value;
      if (value is iso.JsRegExp) {
        return {
          'op': attr.op,
          'regex': {'source': value.source, 'flags': value.flags},
        };
      }
      return {
        'op': attr.op,
        'value': '$value',
        'caseSensitive': attr.caseSensitive,
      };
    }

    for (final attr in parsed.attributes) {
      final truthy = attr.op == '<truthy>';
      String? error;
      switch (attr.name) {
        case 'checked':
        case 'pressed':
          error = checkRole(
                  attr.name,
                  attr.name == 'checked'
                      ? _kAriaCheckedRoles
                      : _kAriaPressedRoles) ??
              checkValues(attr, [true, false, 'mixed']) ??
              checkOp(attr);
          part[attr.name] = truthy ? true : attr.value;
          break;
        case 'selected':
        case 'expanded':
          error = checkRole(
                  attr.name,
                  attr.name == 'selected'
                      ? _kAriaSelectedRoles
                      : _kAriaExpandedRoles) ??
              checkValues(attr, [true, false]) ??
              checkOp(attr);
          part[attr.name] = truthy ? true : attr.value;
          break;
        case 'level':
          error = checkRole(attr.name, _kAriaLevelRoles);
          final value = attr.value;
          final level = value is num ? value : num.tryParse('$value');
          if (error == null && (attr.op != '=' || level == null)) {
            error = '"level" attribute must be compared to a number';
          }
          part['level'] = level;
          break;
        case 'disabled':
        case 'include-hidden':
          error = checkValues(attr, [true, false]) ?? checkOp(attr);
          part[attr.name == 'disabled' ? 'disabled' : 'includeHidden'] =
              truthy ? true : attr.value;
          break;
        case 'name':
        case 'description':
          if (truthy) {
            error = '"${attr.name}" attribute must have a value';
          } else if (attr.value is! String && attr.value is! iso.JsRegExp) {
            error = '"${attr.name}" attribute must be a string or a regular '
                'expression';
          }
          part['${attr.name}Attr'] = matcher(attr);
          break;
        default:
          error = 'Unknown attribute "${attr.name}", must be one of '
              '"checked", "description", "disabled", "expanded", '
              '"include-hidden", "level", "name", "pressed", "selected".';
      }
      if (error != null) return _invalid(error);
    }
    return part;
  }

  /// The `internal:*` engines, which is the spelling the in-page selector
  /// generator produces and `asLocator` consumes.
  ///
  /// `internal:text=`, `internal:label=`, `internal:has-text=` and
  /// `internal:has-not-text=` take a text spec; `internal:attr=[name=spec]`
  /// and `internal:testid=[attr=spec]` take a bracketed one; `internal:role=`
  /// takes a role followed by zero or more `[key=spec]` pairs;
  /// `internal:control=enter-frame` is the frame boundary.
  static Map<String, dynamic> _parseInternalPart(String body) {
    final equals = body.indexOf('=');
    final name = equals == -1 ? body : body.substring(0, equals);
    final value = equals == -1 ? '' : body.substring(equals + 1);
    switch (name) {
      case 'internal:control':
        if (value == 'enter-frame') return frame();
        if (value == 'any-frame') return {'engine': 'anyFrame'};
        throw ArgumentError('Unsupported selector: $body');
      case 'internal:chain':
        final inner = jsonDecode(value);
        if (inner is! String)
          throw ArgumentError('Unsupported selector: $body');
        return chain(parse(inner));
      case 'internal:describe':
        final description = jsonDecode(value);
        if (description is! String) {
          throw ArgumentError('Unsupported selector: $body');
        }
        return describe(description);
      case 'internal:text':
        return {'engine': 'text', 'text': _parseTextSpec(value)};
      case 'internal:label':
        return {'engine': 'label', 'text': _parseTextSpec(value)};
      case 'internal:has-text':
        return {'engine': 'hasText', 'text': _parseTextSpec(value)};
      case 'internal:has-not-text':
        return {'engine': 'hasNotText', 'text': _parseTextSpec(value)};
      case 'internal:attr':
        final attribute = _parseBracketed(value, body);
        return {
          'engine': 'attr',
          'name': attribute.key,
          'text': _parseTextSpec(attribute.value),
        };
      case 'internal:testid':
        final attribute = _parseBracketed(value, body);
        return {
          'engine': 'testid',
          'names': attribute.key.split(','),
          'text': _parseTextSpec(attribute.value),
        };
      case 'internal:role':
        return _parseRoleBody(value, body);
      default:
        throw ArgumentError('Unsupported selector engine: $name');
    }
  }

  /// `[name=spec]` into its two halves.
  static MapEntry<String, String> _parseBracketed(String value, String body) {
    if (!value.startsWith('[') || !value.endsWith(']')) {
      throw ArgumentError('Malformed selector: $body');
    }
    final inner = value.substring(1, value.length - 1);
    final equals = inner.indexOf('=');
    if (equals == -1) throw ArgumentError('Malformed selector: $body');
    return MapEntry(inner.substring(0, equals), inner.substring(equals + 1));
  }

  /// `role[key=spec][key=spec]`.
  static Map<String, dynamic> _parseRoleBody(String value, String body) {
    final bracket = value.indexOf('[');
    final role = bracket == -1 ? value : value.substring(0, bracket);
    final part = <String, dynamic>{'engine': 'role', 'role': role};
    if (bracket == -1) return part;
    var rest = value.substring(bracket);
    while (rest.isNotEmpty) {
      if (!rest.startsWith('['))
        throw ArgumentError('Malformed selector: $body');
      final end = _closingBracket(rest, body);
      final attribute = _parseBracketed(rest.substring(0, end + 1), body);
      switch (attribute.key) {
        case 'name':
        case 'description':
          part[attribute.key] = _parseTextSpec(attribute.value);
          break;
        case 'level':
          part['level'] = int.parse(attribute.value);
          break;
        case 'checked':
        case 'pressed':
          part[attribute.key] =
              attribute.value == 'mixed' ? 'mixed' : attribute.value == 'true';
          break;
        case 'include-hidden':
          part['includeHidden'] = attribute.value == 'true';
          break;
        default:
          part[attribute.key] = attribute.value == 'true';
      }
      rest = rest.substring(end + 1);
    }
    return part;
  }

  /// The `]` that closes the `[` at index 0, skipping quoted sections.
  static int _closingBracket(String value, String body) {
    String? quote;
    for (var i = 1; i < value.length; i++) {
      final ch = value[i];
      if (quote != null) {
        if (ch == r'\') {
          i++;
          continue;
        }
        if (ch == quote) quote = null;
        continue;
      }
      if (ch == '"' || ch == "'") {
        quote = ch;
        continue;
      }
      if (ch == ']') return i;
    }
    throw ArgumentError('Malformed selector: $body');
  }

  /// A text spec as the `internal:*` engines spell it: `"foo"s` exact,
  /// `"foo"i` case-insensitive substring, `/re/flags` a regular expression and
  /// a bare word a case-insensitive substring.
  static Map<String, dynamic> _parseTextSpec(String spec) {
    if (spec.startsWith('/') && spec.lastIndexOf('/') > 0) {
      final lastSlash = spec.lastIndexOf('/');
      final flags = spec.substring(lastSlash + 1);
      return TextMatch.pattern(RegExp(spec.substring(1, lastSlash),
              caseSensitive: !flags.contains('i'),
              multiLine: flags.contains('m'),
              dotAll: flags.contains('s'),
              unicode: flags.contains('u')))
          .toJson();
    }
    var exact = false;
    var text = spec;
    if (text.endsWith('s') || text.endsWith('i')) {
      final quoted = text.substring(0, text.length - 1);
      if (quoted.length > 1 &&
          ((quoted.startsWith('"') && quoted.endsWith('"')) ||
              (quoted.startsWith("'") && quoted.endsWith("'")))) {
        exact = text.endsWith('s');
        text = quoted;
      }
    }
    if (text.length > 1 && text.startsWith('"') && text.endsWith('"')) {
      return TextMatch.text(jsonDecode(text) as String, exact: exact).toJson();
    }
    if (text.length > 1 && text.startsWith("'") && text.endsWith("'")) {
      return TextMatch.text(text.substring(1, text.length - 1), exact: exact)
          .toJson();
    }
    return TextMatch.text(text).toJson();
  }
}

/// An engine name upstream knows but this port does not evaluate.
class _UnsupportedEngine implements Exception {
  final String message;
  _UnsupportedEngine(this.message);
}
