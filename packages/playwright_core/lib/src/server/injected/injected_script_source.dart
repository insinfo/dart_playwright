// Derived from Playwright (https://github.com/microsoft/playwright),
// Copyright (c) Microsoft Corporation, licensed under the Apache License,
// Version 2.0. Ported to Dart and modified; the modifications are summarized
// in the NOTICE file of this package.
//
// Upstream source: packages/injected/src/{domUtils,selectorUtils,roleUtils,roleSelectorEngine,layoutSelectorUtils,selectorEvaluator,injectedScript,ariaSnapshot,ariaSnapshotDistiller}.ts,
// packages/playwright-core/src/server/screenshotter.ts and
// packages/isomorphic/{stringUtils,cssTokenizer,cssParser,yaml}.ts

// The in-page selector engine.
//
// This is a hand port of the pieces of upstream Playwright's injected script
// that the Dart port needs: `packages/injected/src/domUtils.ts`,
// `selectorUtils.ts`, `roleUtils.ts`, `roleSelectorEngine.ts`,
// `layoutSelectorUtils.ts`, `selectorEvaluator.ts`, the `internal:*` engines
// of `injectedScript.ts` (and its `aria-ref` engine), the aria tree of
// `ariaSnapshot.ts` with the distiller of `ariaSnapshotDistiller.ts`, plus
// `packages/isomorphic/stringUtils.ts#normalizeWhiteSpace`, the
// `cssTokenizer.ts`/`cssParser.ts` pair and the `yamlEscape*` helpers of
// `packages/isomorphic/yaml.ts`.
//
// The `css` engine runs the ported evaluator, so it supports Playwright's CSS
// extensions (`:has-text()`, `:text()`, `:text-is()`, `:text-matches()`,
// `:visible`, `:has()`, `:is()`/`:where()`, `:not()`, `:scope`,
// `:nth-match()`, `:left-of()`, `:right-of()`, `:above()`, `:below()`,
// `:near()` and `:light()`) and pierces open shadow roots, the same as the
// `text`, `label` and `role` engines.
//
// Differences from upstream, all deliberate:
//
// * The selector *string* syntax (`>>` chaining, engine prefixes) is parsed in
//   Dart (see `selectors.dart`) and arrives as structured JSON; only the CSS
//   body of a `css=` part is parsed here. `selectorParser.ts` is therefore not
//   ported, and neither are the custom user-registered engines.
// * CSS tokens are plain objects with a `type` field instead of upstream's
//   class hierarchy, and `cssTokenSource` replaces `toSource()`. Line/column
//   tracking is dropped: upstream only fed it to a parse-error log that is a
//   no-op.
// * A bad selector (or an extension used with the wrong arguments) is reported
//   through the `{error: 'invalid'}` envelope so the Dart side can raise
//   InvalidSelectorError at once, instead of retrying until the locator times
//   out.
// * `getCSSContent` parses `content:` with a small hand-rolled scanner instead
//   of the CSS tokenizer; it handles quoted strings, `attr()` and the
//   `/ "alt text"` form, which is what the property is used for in practice.
// * The aria tree ports upstream's `default` and `ai` modes (not `codegen` nor
//   `autoexpect`). The iframes of an `ai` snapshot are stitched in by the Dart
//   side, as upstream's server does. Upstream's per-call aria caches are not
//   ported: the tree is built for a test page, not for an editor's live
//   outline.
library;

import 'injected_css_engine_source.dart';
import 'injected_dom_source.dart';
import 'injected_selector_generator_source.dart';

/// JavaScript source installing `window.__pwDart` in an execution context.
///
/// Evaluating it twice in the same context is harmless.
const String kInjectedScriptSource = _prologue +
    kInjectedDomSource +
    kInjectedCssEngineSource +
    kInjectedSelectorGeneratorSource +
    _engineSource;

/// Opens the IIFE and bails out when the engine is already installed.
const String _prologue = r'''
// Playwright for Dart, injected selector engine. The leading comment matters:
// it keeps the source from looking like a bare arrow function to
// wrapEvaluationExpression, which would then wrap an already-invoked IIFE.
(() => {
if (window.__pwDart)
  return;

// Upstream runs its injected script in a utility world, out of reach of the
// page's globals. This port evaluates in the main world, so a page that
// overwrote `Map` (or another builtin the engine relies on) would break every
// query. When that happened, take pristine builtins from a fresh realm.
const __pwBuiltins = (() => {
  const kinds = { Map: 'function', Set: 'function', WeakMap: 'function', WeakSet: 'function', Array: 'function', Object: 'function', RegExp: 'function', Error: 'function', JSON: 'object' };
  const tampered = Object.keys(kinds).some(name => typeof globalThis[name] !== kinds[name]);
  if (!tampered || typeof document === 'undefined')
    return globalThis;
  const iframe = document.createElement('iframe');
  iframe.style.display = 'none';
  (document.body || document.documentElement).appendChild(iframe);
  const pristine = {};
  for (const name of Object.keys(kinds))
    pristine[name] = iframe.contentWindow[name];
  iframe.remove();
  return pristine;
})();
const Map = __pwBuiltins.Map;
const Set = __pwBuiltins.Set;
const WeakMap = __pwBuiltins.WeakMap;
const WeakSet = __pwBuiltins.WeakSet;

''';

/// The selector engines, the selector evaluation loop, the actionability
/// checks and the `window.__pwDart` surface, plus the closing of the IIFE.
const String _engineSource = r'''
// --------------------------------------------------------------- engines

// The `css` engine. As upstream does, it runs the ported evaluator rather than
// the native querySelectorAll: that is what brings Playwright's CSS extensions
// (`:has-text()`, `:visible`, `:nth-match()`, the layout selectors) and makes
// the engine pierce open shadow roots, like `text`, `label` and `role`.
const cssEvaluator = new SelectorEvaluatorImpl();
const parsedCSSCache = new Map();

function parseCSSCached(body) {
  let parsed = parsedCSSCache.get(body);
  if (parsed === undefined) {
    parsed = parseCSS(body, kCustomCSSNames).selector;
    // Only successful parses are cached; a bad selector must keep throwing.
    parsedCSSCache.set(body, parsed);
  }
  return parsed;
}

function queryCSS(root, body) {
  return cssEvaluator.query({ scope: root, pierceShadow: true }, parseCSSCached(body));
}

// A plain CSS query that descends into open shadow roots, for the engines that
// upstream builds on _queryCSS with pierceShadow: true. begin()/end() bracket
// the call the way upstream's InjectedScript does: without it the evaluator's
// cache would never be dropped and a second query would see a stale DOM.
function queryCSSPiercing(root, body) {
  cssEvaluator.begin();
  try {
    return cssEvaluator._queryCSS({ scope: root, pierceShadow: true }, body);
  } finally {
    cssEvaluator.end();
  }
}

function queryXPath(root, body) {
  // Upstream's xpathSelectorEngine: below the document an absolute path is
  // relative to the scope, so `div >> //span` stays inside the div.
  if (body.startsWith('/') && root.nodeType !== 9)
    body = '.' + body;
  const document = root.nodeType === 9 ? root : root.ownerDocument;
  const result = [];
  const it = document.evaluate(body, root, null, XPathResult.ORDERED_NODE_ITERATOR_TYPE);
  for (let node = it.iterateNext(); node; node = it.iterateNext()) {
    if (node.nodeType === 1)
      result.push(node);
  }
  return result;
}

// Ports injectedScript.ts#cssUnquote: the `text=` engine unquotes a quoted
// body by dropping backslashes, not by JSON rules.
function cssUnquote(s) {
  s = s.substring(1, s.length - 1);
  if (!s.includes('\\'))
    return s;
  const r = [];
  let i = 0;
  while (i < s.length) {
    if (s[i] === '\\' && i + 1 < s.length)
      i++;
    r.push(s[i++]);
  }
  return r.join('');
}

// Ports injectedScript.ts#createTextMatcher for a selector *string*: the body
// of `text=` (internal false) or of `internal:text=` (internal true).
function createTextMatcherFromBody(selector, internal) {
  if (selector[0] === '/' && selector.lastIndexOf('/') > 0) {
    const lastSlash = selector.lastIndexOf('/');
    let re;
    try {
      re = new RegExp(selector.substring(1, lastSlash), selector.substring(lastSlash + 1));
    } catch (e) {
      throw invalidSelectorError(e.message);
    }
    return { matcher: elementText => re.test(elementText.full), kind: 'regex' };
  }
  const unquote = internal ? JSON.parse.bind(JSON) : cssUnquote;
  let strict = false;
  if (selector.length > 1 && selector[0] === '"' && selector[selector.length - 1] === '"') {
    selector = unquote(selector);
    strict = true;
  } else if (internal && selector.length > 1 && selector[0] === '"' && selector[selector.length - 2] === '"' && selector[selector.length - 1] === 'i') {
    selector = unquote(selector.substring(0, selector.length - 1));
    strict = false;
  } else if (internal && selector.length > 1 && selector[0] === '"' && selector[selector.length - 2] === '"' && selector[selector.length - 1] === 's') {
    selector = unquote(selector.substring(0, selector.length - 1));
    strict = true;
  } else if (selector.length > 1 && selector[0] === "'" && selector[selector.length - 1] === "'") {
    selector = unquote(selector);
    strict = true;
  }
  selector = normalizeWhiteSpace(selector);
  if (strict) {
    if (internal)
      return { kind: 'strict', matcher: elementText => elementText.normalized === selector };
    const strictTextNodeMatcher = elementText => {
      if (!selector && !elementText.immediate.length)
        return true;
      return elementText.immediate.some(s => normalizeWhiteSpace(s) === selector);
    };
    return { matcher: strictTextNodeMatcher, kind: 'strict' };
  }
  selector = selector.toLowerCase();
  return { kind: 'lax', matcher: elementText => elementText.normalized.toLowerCase().includes(selector) };
}

// `part` is either `{text: spec}` (the getByText family, always internal) or
// `{body, internal}`, the raw body of a `text=`/`internal:text=` selector.
function queryText(cache, root, part) {
  const internal = part.body === undefined ? true : !!part.internal;
  const { matcher, kind } = part.body === undefined
      ? createTextMatcher(part.text)
      : createTextMatcherFromBody(part.body, internal);
  const result = [];
  let lastDidNotMatchSelf = null;
  const appendElement = element => {
    if (kind === 'lax' && lastDidNotMatchSelf && lastDidNotMatchSelf.contains(element))
      return;
    const matches = elementMatchesText(cache, element, matcher);
    if (matches === 'none')
      lastDidNotMatchSelf = element;
    if (matches === 'self' || (matches === 'selfAndChildren' && kind === 'strict' && !internal))
      result.push(element);
  };
  if (root.nodeType === 1)
    appendElement(root);
  // `text:light=` (upstream's non-piercing variant) stays out of shadow roots.
  for (const element of (part.light ? root.querySelectorAll("*") : allElementsPiercing(root)))
    appendElement(element);
  return result;
}

function queryLabel(cache, root, spec) {
  const { matcher } = createTextMatcher(spec);
  return allElementsPiercing(root).filter(element =>
      getElementLabels(cache, element).some(label => matcher(label)));
}

function queryAttr(root, name, spec) {
  const matcher = createAttributeMatcher(spec);
  return queryCSSPiercing(root, '[' + name + ']')
      .filter(e => matcher(e.getAttribute(name)));
}

function queryTestId(root, names, spec) {
  const matcher = createAttributeMatcher(spec);
  const cssQuery = names.map(n => '[' + n + ']').join(',');
  return queryCSSPiercing(root, cssQuery).filter(e => names.some(n => {
    const actual = e.getAttribute(n);
    return actual !== null && matcher(actual);
  }));
}

// Ports selectorUtils.ts#matchesAttributePart for the role engine's name and
// description, whose string values are whitespace-normalized first.
function matchesRoleAttribute(value, attr) {
  if (attr.regex)
    return !!value.match(toRegExp(attr.regex));
  let expected = normalizeWhiteSpace(attr.value);
  let actual = value;
  if (!attr.caseSensitive) {
    expected = expected.toUpperCase();
    actual = actual.toUpperCase();
  }
  switch (attr.op) {
    case '=': return actual === expected;
    case '*=': return actual.includes(expected);
    case '^=': return actual.startsWith(expected);
    case '$=': return actual.endsWith(expected);
    case '|=': return actual === expected || actual.startsWith(expected + '-');
    case '~=': return actual.split(' ').includes(expected);
  }
  return false;
}

function queryRole(root, options) {
  const result = [];
  for (const element of allElementsPiercing(root)) {
    if (getAriaRole(element) !== options.role)
      continue;
    if (options.selected !== undefined && getAriaSelected(element) !== options.selected)
      continue;
    if (options.checked !== undefined && getAriaChecked(element) !== options.checked)
      continue;
    if (options.pressed !== undefined && getAriaPressed(element) !== options.pressed)
      continue;
    if (options.expanded !== undefined && getAriaExpanded(element) !== options.expanded)
      continue;
    if (options.level !== undefined && getAriaLevel(element) !== options.level)
      continue;
    if (options.disabled !== undefined && getAriaDisabled(element) !== options.disabled)
      continue;
    if (!options.includeHidden && isElementHiddenForAria(element))
      continue;
    // The public `role=` engine: `[name="x"]`, `[name*="x"i]`, `[name=/re/]`.
    if (options.nameAttr !== undefined) {
      const accessibleName = normalizeWhiteSpace(getElementAccessibleName(element, !!options.includeHidden));
      if (!matchesRoleAttribute(accessibleName, options.nameAttr))
        continue;
    }
    if (options.descriptionAttr !== undefined) {
      const accessibleDescription = normalizeWhiteSpace(getElementAccessibleDescription(element, !!options.includeHidden));
      if (!matchesRoleAttribute(accessibleDescription, options.descriptionAttr))
        continue;
    }
    if (options.name !== undefined) {
      const accessibleName = normalizeWhiteSpace(getElementAccessibleName(element, !!options.includeHidden));
      const spec = options.name.regex
          ? options.name
          : { value: normalizeWhiteSpace(options.name.value), exact: options.name.exact };
      if (!createAttributeMatcher(spec)(accessibleName))
        continue;
    }
    if (options.description !== undefined) {
      const accessibleDescription = normalizeWhiteSpace(getElementAccessibleDescription(element, !!options.includeHidden));
      const spec = options.description.regex
          ? options.description
          : { value: normalizeWhiteSpace(options.description.value), exact: options.description.exact };
      if (!createAttributeMatcher(spec)(accessibleDescription))
        continue;
    }
    result.push(element);
  }
  return result;
}

// --------------------------------------------------------------- evaluation

function queryEngine(cache, scope, part) {
  switch (part.engine) {
    case 'css': return queryCSS(scope, part.body);
    case 'xpath': return queryXPath(scope, part.body);
    case 'text': return queryText(cache, scope, part);
    case 'label': return queryLabel(cache, scope, part.text);
    case 'attr': return queryAttr(scope, part.name, part.text);
    case 'testid': return queryTestId(scope, part.names, part.text);
    case 'role': return queryRole(scope, part);
    case 'custom': return queryCustom(scope, part);
    case 'ariaRef': return queryAriaRef(part.body);
    default: throw new Error('Unknown selector engine: ' + part.engine);
  }
}

// injectedScript.ts#_createAriaRefEngine: the element the last aria snapshot
// of this document gave the ref, wherever the query starts.
let lastAriaSnapshotForQuery;

function queryAriaRef(ref) {
  const info = lastAriaSnapshotForQuery && lastAriaSnapshotForQuery.info.get(ref);
  return info && info.element.isConnected ? [info.element] : [];
}

// A `selectors.register` engine. The part carries the engine's source, so
// nothing has to be installed ahead of time: the engine is built the first
// time a document meets it and kept for the life of the document.
function queryCustom(scope, part) {
  const engines = globalThis.__pwDartCustomEngines ||
      (globalThis.__pwDartCustomEngines = new Map());
  let entry = engines.get(part.name);
  if (!entry || entry.source !== part.source) {
    entry = { source: part.source, engine: (0, eval)('(' + part.source + ')') };
    engines.set(part.name, entry);
  }
  const engine = entry.engine;
  if (typeof engine.queryAll === 'function')
    return Array.from(engine.queryAll(scope, part.body) || []);
  const single = engine.query(scope, part.body);
  return single ? [single] : [];
}

function queryParts(root, parts) {
  // Ports the capture handling of injectedScript.ts#querySelectorAll: the
  // parts after the `*` capture become an `internal:has` of the captured one.
  const captureIndex = parts.findIndex(p => p.capture);
  if (captureIndex !== -1) {
    if (parts.some(p => p.engine === 'nth'))
      throw invalidSelectorError(`Can't query n-th element in a request with the capture.`);
    const withHas = parts.slice(0, captureIndex + 1);
    withHas[captureIndex] = Object.assign({}, withHas[captureIndex], { capture: false });
    if (captureIndex < parts.length - 1)
      withHas.push({ engine: 'has', parts: parts.slice(captureIndex + 1) });
    return queryParts(root, withHas);
  }
  const cache = new Map();
  let elements = [root];
  for (const part of parts) {
    if (part.engine === 'handle') {
      // An element handle used as a selector root: the Dart side registered
      // the element under `part.id` on its own window. A detached element is
      // a hard failure, as upstream's "Element is not attached to the DOM",
      // not something waiting can fix.
      const registry = window.__pwDartHandles;
      const element = registry ? registry.get(part.id) : undefined;
      if (!element || !element.isConnected) {
        const error = new Error('Element is not attached to the DOM');
        error.__pwDetached = true;
        throw error;
      }
      elements = [element];
    } else if (part.engine === 'invalid') {
      throw invalidSelectorError(part.message);
    } else if (part.engine === 'chain') {
      const next = [];
      for (const scope of elements) {
        for (const element of queryParts(scope, part.parts)) {
          if (!next.includes(element))
            next.push(element);
        }
      }
      elements = next;
    } else if (part.engine === 'layout') {
      const inner = queryParts(root, part.parts);
      const scored = [];
      for (const element of elements) {
        if (element.nodeType !== 1)
          continue;
        const score = layoutSelectorScore(part.name, element, inner, part.distance);
        if (score !== undefined)
          scored.push({ element, score });
      }
      scored.sort((a, b) => a.score - b.score);
      elements = scored.map(s => s.element);
    } else if (part.engine === 'describe') {
      // Upstream's `internal:describe` engine: it only names the locator, and
      // keeps the elements it is given.
      elements = elements.filter(e => e.nodeType === 1);
    } else if (part.engine === 'nth') {
      let index = part.index;
      if (index < 0)
        index += elements.length;
      elements = (index >= 0 && index < elements.length) ? [elements[index]] : [];
    } else if (part.engine === 'visible') {
      elements = elements.filter(e => e.nodeType === 1 && isElementVisible(e) === part.value);
    } else if (part.engine === 'has') {
      elements = elements.filter(e => e.nodeType === 1 && queryParts(e, part.parts).length > 0);
    } else if (part.engine === 'hasNot') {
      elements = elements.filter(e => e.nodeType === 1 && queryParts(e, part.parts).length === 0);
    } else if (part.engine === 'hasText') {
      const { matcher } = createTextMatcher(part.text);
      elements = elements.filter(e => e.nodeType === 1 && matcher(elementText(cache, e)));
    } else if (part.engine === 'hasNotText') {
      const { matcher } = createTextMatcher(part.text);
      elements = elements.filter(e => e.nodeType === 1 && !matcher(elementText(cache, e)));
    } else if (part.engine === 'and') {
      const others = queryParts(root, part.parts);
      elements = elements.filter(e => others.includes(e));
    } else if (part.engine === 'or') {
      const others = queryParts(root, part.parts);
      const merged = [...elements];
      for (const e of others) {
        if (!merged.includes(e))
          merged.push(e);
      }
      elements = sortInDOMOrder(merged);
    } else {
      const next = [];
      for (const scope of elements) {
        for (const element of queryEngine(cache, scope, part)) {
          if (!next.includes(element))
            next.push(element);
        }
      }
      elements = next;
    }
  }
  return elements;
}

// Upstream's selectorEvaluator.ts#sortInDOMOrder. compareDocumentPosition is
// not usable here: it is unordered across shadow roots, and `:is()` and
// `internal:or` mix light and shadow trees.
function sortInDOMOrder(elements) {
  const elementToEntry = new Map();
  const roots = [];
  const result = [];

  function append(element) {
    let entry = elementToEntry.get(element);
    if (entry)
      return entry;
    const parent = parentElementOrShadowHost(element);
    if (parent) {
      const parentEntry = append(parent);
      parentEntry.children.push(element);
    } else {
      roots.push(element);
    }
    entry = { children: [], taken: false };
    elementToEntry.set(element, entry);
    return entry;
  }
  for (const e of elements)
    append(e).taken = true;

  function visit(element) {
    const entry = elementToEntry.get(element);
    if (entry.taken)
      result.push(element);
    if (entry.children.length > 1) {
      const set = new Set(entry.children);
      entry.children = [];
      let child = element.firstElementChild;
      while (child && entry.children.length < set.size) {
        if (set.has(child))
          entry.children.push(child);
        child = child.nextElementSibling;
      }
      child = element.shadowRoot ? element.shadowRoot.firstElementChild : null;
      while (child && entry.children.length < set.size) {
        if (set.has(child))
          entry.children.push(child);
        child = child.nextElementSibling;
      }
    }
    entry.children.forEach(visit);
  }
  roots.forEach(visit);

  return result;
}

function describeSelector(parts) {
  return parts.map(part => {
    switch (part.engine) {
      case 'css': return part.body;
      case 'xpath': return 'xpath=' + part.body;
      case 'text': return 'internal:text=' + describeText(part.text);
      case 'label': return 'internal:label=' + describeText(part.text);
      case 'attr': return 'internal:attr=[' + part.name + '=' + describeText(part.text) + ']';
      case 'testid': return 'internal:testid=[' + part.names.join(',') + '=' + describeText(part.text) + ']';
      case 'custom': return part.name + '=' + part.body;
      case 'ariaRef': return 'aria-ref=' + part.body;
      case 'role': return 'internal:role=' + part.role + (part.name ? '[name=' + describeText(part.name) + ']' : '');
      case 'nth': return 'nth=' + part.index;
      case 'visible': return 'visible=' + part.value;
      case 'has': return 'internal:has=' + JSON.stringify(describeSelector(part.parts));
      case 'hasNot': return 'internal:has-not=' + JSON.stringify(describeSelector(part.parts));
      case 'hasText': return 'internal:has-text=' + describeText(part.text);
      case 'hasNotText': return 'internal:has-not-text=' + describeText(part.text);
      case 'and': return 'internal:and=' + JSON.stringify(describeSelector(part.parts));
      case 'or': return 'internal:or=' + JSON.stringify(describeSelector(part.parts));
      case 'describe': return 'internal:describe=' + JSON.stringify(part.description);
      case 'handle': return 'internal:handle';
      case 'chain': return 'internal:chain=' + JSON.stringify(describeSelector(part.parts));
      default: return part.engine;
    }
  }).join(' >> ');
}

// Ports injectedScript.ts#previewNode: the one-line form of a node that
// error messages and handle previews print.
function previewNode(node) {
  const oneLine = s => s.replace(/\n/g, '↵').replace(/\t/g, '⇆');
  const trim = (s, cap) => { if (s.length <= cap) return s; const chars = [...s]; return chars.length > cap ? chars.slice(0, cap - 1).join('') + '…' : s; };
  if (node.nodeType === 3)
    return oneLine('#text=' + (node.nodeValue || ''));
  if (node.nodeType !== 1)
    return oneLine('<' + node.nodeName.toLowerCase() + ' />');
  const booleanAttributes = new Set(['checked', 'selected', 'disabled', 'readonly', 'multiple']);
  const autoClosing = new Set(['AREA', 'BASE', 'BR', 'COL', 'COMMAND', 'EMBED', 'HR', 'IMG', 'INPUT', 'KEYGEN', 'LINK', 'MENUITEM', 'META', 'PARAM', 'SOURCE', 'TRACK', 'WBR']);
  const attrs = [];
  for (let i = 0; i < node.attributes.length; i++) {
    const { name, value } = node.attributes[i];
    if (name === 'style')
      continue;
    if (!value && booleanAttributes.has(name))
      attrs.push(' ' + name);
    else
      attrs.push(' ' + name + '="' + value + '"');
  }
  attrs.sort((a, b) => a.length - b.length);
  const attrText = trim(attrs.join(''), 500);
  const tag = node.nodeName.toLowerCase();
  if (autoClosing.has(node.nodeName))
    return oneLine('<' + tag + attrText + '/>');
  const children = node.childNodes;
  let onlyText = false;
  if (children.length <= 5) {
    onlyText = true;
    for (let i = 0; i < children.length; i++)
      onlyText = onlyText && children[i].nodeType === 3;
  }
  const text = onlyText ? (node.textContent || '') : (children.length ? '…' : '');
  return oneLine('<' + tag + attrText + '>' + trim(text, 50) + '</' + tag + '>');
}

function describeText(spec) {
  if (!spec)
    return '';
  if (spec.regex)
    return '/' + spec.regex.source + '/' + spec.regex.flags;
  return JSON.stringify(spec.value) + (spec.exact ? 's' : 'i');
}

// ------------------------------------------------------- actionability

// Ports injectedScript.ts#retarget: a click on a label drives its control, and
// a click on the text inside a button drives the button.
function retarget(node, behavior) {
  let element = node.nodeType === 1 ? node : node.parentElement;
  if (!element)
    return null;
  if (behavior === 'none')
    return element;
  if (!element.matches('input, textarea, select') && !element.isContentEditable) {
    if (behavior === 'button-link')
      element = element.closest('button, [role=button], a, [role=link]') || element;
    else
      element = element.closest('button, [role=button], [role=checkbox], [role=radio]') || element;
  }
  if (behavior === 'follow-label') {
    if (!element.matches('a, input, textarea, button, select, [role=link], [role=button], [role=checkbox], [role=radio]') &&
        !element.isContentEditable) {
      const enclosingLabel = element.closest('label');
      if (enclosingLabel && enclosingLabel.control)
        element = enclosingLabel.control;
    }
  }
  return element;
}

function getCheckedWithoutMixed(element) {
  return getChecked(element, false);
}

function getCheckedAllowMixed(element) {
  return getChecked(element, true);
}

// Ports injectedScript.ts#elementState.
function elementState(node, state) {
  const element = retarget(node, ['visible', 'hidden'].includes(state) ? 'none' : 'follow-label');
  if (!element || !element.isConnected) {
    if (state === 'hidden')
      return { matches: true, received: 'hidden' };
    return { matches: false, received: 'error:notconnected' };
  }

  if (state === 'visible' || state === 'hidden') {
    const visible = isElementVisible(element);
    return { matches: state === 'visible' ? visible : !visible, received: visible ? 'visible' : 'hidden' };
  }

  if (state === 'disabled' || state === 'enabled') {
    const disabled = getAriaDisabled(element);
    return { matches: state === 'disabled' ? disabled : !disabled, received: disabled ? 'disabled' : 'enabled' };
  }

  if (state === 'editable') {
    const disabled = getAriaDisabled(element);
    const readonly = getReadonly(element);
    if (readonly === 'error')
      throw fatalError('Element is not an <input>, <textarea>, <select> or [contenteditable] and does not have a role allowing [aria-readonly]');
    return {
      matches: !disabled && !readonly,
      received: disabled ? 'disabled' : (readonly ? 'readOnly' : 'editable'),
    };
  }

  if (state === 'checked' || state === 'unchecked') {
    const need = state === 'checked';
    const checked = getCheckedWithoutMixed(element);
    if (checked === 'error')
      throw fatalError('Not a checkbox or radio button');
    const isRadio = element.nodeName === 'INPUT' && element.type === 'radio';
    return { matches: need === checked, received: checked ? 'checked' : 'unchecked', isRadio };
  }

  if (state === 'indeterminate') {
    const checked = getCheckedAllowMixed(element);
    if (checked === 'error')
      throw fatalError('Not a checkbox or radio button');
    return {
      matches: checked === 'mixed',
      received: checked === true ? 'checked' : (checked === false ? 'unchecked' : 'mixed'),
    };
  }
  throw new Error('Unexpected element state "' + state + '"');
}

// Upstream samples the bounding box across animation frames inside one async
// call. We keep every injected call synchronous (Juggler does not await
// promises for us), so the samples are taken across successive polls of the
// Dart-side actionability loop instead: the element counts as stable once its
// box matches the box seen on the previous poll.
const stableRectCache = new WeakMap();

// injectedScript.ts#_checkElementIsStable: the element is stable when its
// box is the same on two consecutive animation frames. Frames closer than
// 15ms apart are skipped, as upstream does for Firefox, whose rAF can fire
// twice within one frame. Resolves `null` when stable, else the state that
// failed (`stable`, or `attached` for an element that left the DOM). A page
// that paints no frame never answers: the caller's timeout ends the wait.
function waitForStableFrames(node) {
  return new Promise(resolve => {
    let element = retarget(node, 'no-follow-label');
    if (!element || !element.isConnected)
      return resolve('attached');
    const timers = window.__playwright_builtins__ || window;
    let fallback = 0;
    let last = null;
    let lastTime = 0;
    let done = false;
    let sawFrame = false;
    let useTimer = false;
    const finish = value => {
      if (done)
        return;
      done = true;
      // Nothing pending may keep the element alive once answered.
      timers.clearTimeout(fallback);
      element = null;
      resolve(value);
    };
    const next = () => {
      if (useTimer)
        timers.setTimeout(() => step(performance.now(), true), 16);
      else
        requestAnimationFrame(time => step(time, false));
    };
    const step = (time, fromTimer) => {
      if (done || fromTimer !== useTimer)
        return;
      sawFrame = true;
      if (last !== null && time - lastTime < 15)
        return next();
      if (!element.isConnected)
        return finish('attached');
      const b = element.getBoundingClientRect();
      const rect = [b.left, b.top, b.width, b.height].join();
      if (last !== null)
        return finish(rect === last ? null : 'stable');
      last = rect;
      lastTime = time;
      next();
    };
    next();
    // Full Chrome gives no animation frame to an out-of-process iframe that
    // is out of view (upstream runs the headless shell, which does): with no
    // frame after 500ms, the box is sampled on a timer instead.
    fallback = timers.setTimeout(() => {
      if (!sawFrame && !done) {
        useTimer = true;
        next();
      }
    }, 500);
  });
}

function checkElementIsStable(element) {
  const clientRect = element.getBoundingClientRect();
  const rect = {
    x: clientRect.left,
    y: clientRect.top,
    width: clientRect.width,
    height: clientRect.height,
  };
  const previous = stableRectCache.get(element);
  stableRectCache.set(element, rect);
  if (!previous)
    return false;
  return previous.x === rect.x && previous.y === rect.y &&
      previous.width === rect.width && previous.height === rect.height;
}

// Ports injectedScript.ts#expectHitTarget: does a click at the action point
// actually land on this element, or is something on top of it?
//
// The walk starts at the outermost root and descends through shadow roots,
// because elementFromPoint only ever reports the top node of the root it is
// called on. The element that finally answers counts as a hit when it is the
// target itself or one of its descendants.
function hitTargetAt(element, point) {
  const roots = [];
  let parentElement = element;
  while (parentElement) {
    const root = enclosingShadowRootOrDocument(parentElement);
    if (!root)
      break;
    roots.push(root);
    if (root.nodeType === 9 /* Node.DOCUMENT_NODE */)
      break;
    parentElement = root.host;
  }

  let hitElement;
  for (let index = roots.length - 1; index >= 0; index--) {
    const root = roots[index];
    // `display: contents` boxes are skipped by elementsFromPoint but are what
    // elementFromPoint answers, so put them back at the front.
    const elements = root.elementsFromPoint(point.x, point.y);
    const singleElement = root.elementFromPoint(point.x, point.y);
    if (singleElement && elements[0] &&
        parentElementOrShadowHost(singleElement) === elements[0]) {
      const style = document.defaultView.getComputedStyle(singleElement);
      if (style && style.display === 'contents')
        elements.unshift(singleElement);
    }
    if (elements[0] && elements[0].shadowRoot === root &&
        elements[1] === singleElement)
      elements.shift();
    const innerElement = elements[0];
    if (!innerElement)
      break;
    hitElement = innerElement;
    if (index && innerElement !== roots[index - 1].host)
      break;
  }

  // The composed tree first, as the browser hit-tests: an element slotted
  // into a shadow button belongs to that button.
  const hitParents = [];
  let cursor = hitElement;
  while (cursor && cursor !== element) {
    hitParents.push(cursor);
    cursor = cursor.assignedSlot || parentElementOrShadowHost(cursor);
  }
  if (cursor === element)
    return null;

  // A label that forwards to the target is a legitimate hit: clicking it acts
  // on the control, which is what the caller asked for.
  if (hitElement && hitElement.closest) {
    const label = hitElement.closest('label');
    if (label && label.control === element)
      return null;
  }

  // Upstream's description: the element hit, and the topmost element of its
  // chain that is not in the target's (a dialog overlaying it, say).
  const hitTargetDescription = previewNode(hitParents[0] || element.ownerDocument.documentElement);
  let rootHitTargetDescription;
  let ancestor = element;
  while (ancestor) {
    const index = hitParents.indexOf(ancestor);
    if (index !== -1) {
      if (index > 1)
        rootHitTargetDescription = previewNode(hitParents[index - 1]);
      break;
    }
    ancestor = parentElementOrShadowHost(ancestor);
  }
  if (rootHitTargetDescription)
    return hitTargetDescription + ' from ' + rootHitTargetDescription + ' subtree';
  return hitTargetDescription;
}

// Ports injectedScript.ts#setupHitTargetInterceptor: the check made while the
// input happens, not before it. `receivesEvents` looks at the action point
// before the mouse moves; moving the mouse can change the page (a `:hover`
// rule shifts the button, a menu opens over it), and then the click lands on
// something else. The interceptor checks the first trusted event of the
// action and, when it hits the wrong element, cancels it and every event
// after it, so the page never sees a click it was not meant to get. The
// Dart side then retries the action.
const hitTargetInterceptorEvents = {
  hover: new Set(['mousemove']),
  tap: new Set(['pointerdown', 'pointerup', 'touchstart', 'touchend', 'touchcancel']),
  mouse: new Set(['mousedown', 'mouseup', 'pointerdown', 'pointerup', 'click', 'auxclick', 'dblclick', 'contextmenu']),
};
let hitTargetInterceptor;
const hitTargetInterceptions = new Map();
for (const type of new Set([
  ...hitTargetInterceptorEvents.hover,
  ...hitTargetInterceptorEvents.tap,
  ...hitTargetInterceptorEvents.mouse,
])) {
  window.addEventListener(type, event => {
    if (hitTargetInterceptor)
      hitTargetInterceptor(event);
  }, { capture: true, passive: false });
}

function setupHitTargetInterceptor(token, node, action) {
  const element = node && retarget(node, 'button-link');
  if (!element || !element.isConnected)
    return 'error:notconnected';
  const events = hitTargetInterceptorEvents[action];
  let result;
  const listener = event => {
    if (!events.has(event.type))
      return;
    // Playwright only issues trusted events: whatever the page or an
    // extension dispatches itself is none of our business.
    if (!event.isTrusted)
      return;
    const point = (window.TouchEvent && event instanceof window.TouchEvent)
      ? event.touches[0] : event;
    // The first event decides; the ones after it go to the same place.
    if (result === undefined && point)
      result = hitTargetAt(element, { x: point.clientX, y: point.clientY }) || 'done';
    if (result !== undefined && result !== 'done') {
      event.preventDefault();
      event.stopPropagation();
      event.stopImmediatePropagation();
    }
  };
  // Replaces a previous interceptor, in case two actions overlap or one did
  // not get to clean up.
  hitTargetInterceptor = listener;
  hitTargetInterceptions.set(token, () => {
    if (hitTargetInterceptor === listener)
      hitTargetInterceptor = undefined;
    // No event at all counts as a hit: an <iframe> on top, JavaScript
    // disabled, or a disabled control that fires nothing.
    return result || 'done';
  });
  return 'ok';
}

function stopHitTargetInterceptor(token) {
  const stop = hitTargetInterceptions.get(token);
  hitTargetInterceptions.delete(token);
  return stop ? stop() : 'done';
}

// The size of the viewport the element lives in. `innerWidth` can be
// redefined by the page, so the layout viewport of the document wins.
function viewportSize(doc) {
  const win = doc.defaultView;
  // In quirks mode (a document with no doctype, as setContent's usually is)
  // the root element's client size is the content's, not the viewport's;
  // the scrolling element, the body there, has the viewport's.
  const root = doc.scrollingElement || doc.documentElement;
  const vv = win.visualViewport;
  const width = Math.max(root ? root.clientWidth : 0, vv ? vv.width : 0);
  const height = Math.max(root ? root.clientHeight : 0, vv ? vv.height : 0);
  return { width, height };
}

// Brings `point` (in the element's border-box coordinates) into view: the
// element is centred first, then every scrolling ancestor and the window are
// nudged until the point itself is visible. Upstream asks the engine to
// scroll a 1x1 rect at the offset (DOM.scrollIntoViewIfNeeded with a rect).
const scrollAttempts = new WeakMap();
const kScrollAlignments = [null, 'end', 'center', 'start'];

// An element with `display: contents` has no box of its own either: its
// children's boxes stand for it, as the engines' protocol scroll and quads do.
function isDisplayContents(node) {
  return node.nodeType === 1 && node.getClientRects().length === 0 &&
      node.ownerDocument.defaultView.getComputedStyle(node).display === 'contents';
}

// A text node has no boxes of its own API; a range over it does.
function nodeRects(node) {
  if (node.nodeType === 1 && !isDisplayContents(node))
    return Array.from(node.getClientRects());
  const range = (node.ownerDocument || document).createRange();
  range.selectNodeContents(node);
  return Array.from(range.getClientRects());
}

function nodeBox(node) {
  if (node.nodeType === 1 && !isDisplayContents(node))
    return node.getBoundingClientRect();
  const range = (node.ownerDocument || document).createRange();
  range.selectNodeContents(node);
  return range.getBoundingClientRect();
}

// Centres `node` in the window by scrolling the window alone, to a whole
// pixel, when no scrolling ancestor sits in between. The native centring can
// land between pixels, and Firefox then scrolls twice (to the rounded
// position and back by one), where the engines' protocol scroll jumps once.
// A frame's own scrollIntoView also scrolls the windows above it, so only the
// top window takes this path.
function centerInWindow(node, element) {
  const doc = element.ownerDocument;
  if (!doc.defaultView || doc.defaultView.parent !== doc.defaultView)
    return false;
  for (let a = element.parentElement; a; a = a.parentElement) {
    if (a === doc.body || a === doc.documentElement)
      break;
    if (a.scrollHeight <= a.clientHeight && a.scrollWidth <= a.clientWidth)
      continue;
    const style = doc.defaultView.getComputedStyle(a);
    if (/(auto|scroll|overlay|hidden)/.test(style.overflow + style.overflowX + style.overflowY))
      return false;
  }
  const win = doc.defaultView;
  const r = nodeBox(node);
  const viewport = viewportSize(doc);
  win.scrollTo({
    left: Math.round(win.scrollX + r.left + r.width / 2 - viewport.width / 2),
    top: Math.round(win.scrollY + r.top + r.height / 2 - viewport.height / 2),
    behavior: 'instant',
  });
  return true;
}

function scrollPointIntoView(node, offset) {
  const element = node.nodeType === 1 ? node : node.parentElement;
  // A text node cannot scroll itself into view, and its parent can be much
  // larger than it (a long paragraph with the text at its end): the point to
  // bring into view is the text's own centre.
  if (!offset && (node.nodeType !== 1 || isDisplayContents(node))) {
    const box = nodeBox(node);
    offset = { x: box.width / 2, y: box.height / 2 };
  }
  const alignment = kScrollAlignments[(scrollAttempts.get(element) || 0) % kScrollAlignments.length];
  if (alignment === 'center') {
    if (!centerInWindow(node, element))
      element.scrollIntoView({ block: alignment, inline: alignment, behavior: 'instant' });
  } else if (alignment) {
    element.scrollIntoView({ block: alignment, inline: alignment, behavior: 'instant' });
  } else {
    // Only when needed, as DOM.scrollIntoViewIfNeeded: an element already in
    // view stays where it is.
    const r = nodeBox(node);
    const viewport = viewportSize(element.ownerDocument);
    if (r.top < 0 || r.left < 0 || r.bottom > viewport.height || r.right > viewport.width) {
      if (!centerInWindow(node, element))
        element.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
    }
  }
  if (!offset)
    return;
  const pointNow = () => {
    const r = nodeBox(node);
    return { x: r.left + offset.x, y: r.top + offset.y };
  };
  for (let a = element.parentElement; a; a = a.parentElement) {
    if (a === element.ownerDocument.body || a === element.ownerDocument.documentElement)
      break;
    if (a.scrollHeight <= a.clientHeight && a.scrollWidth <= a.clientWidth)
      continue;
    const style = a.ownerDocument.defaultView.getComputedStyle(a);
    if (!/(auto|scroll|overlay)/.test(style.overflow + style.overflowX + style.overflowY))
      continue;
    const ar = a.getBoundingClientRect();
    const left = ar.left + a.clientLeft, top = ar.top + a.clientTop;
    const p = pointNow();
    if (p.x < left || p.x >= left + a.clientWidth || p.y < top || p.y >= top + a.clientHeight)
      a.scrollBy({ left: p.x - (left + a.clientWidth / 2), top: p.y - (top + a.clientHeight / 2), behavior: 'instant' });
  }
  const win = element.ownerDocument.defaultView;
  const viewport = viewportSize(element.ownerDocument);
  const p = pointNow();
  if (p.x < 0 || p.x >= viewport.width || p.y < 0 || p.y >= viewport.height)
    win.scrollBy({ left: p.x - viewport.width / 2, top: p.y - viewport.height / 2, behavior: 'instant' });
}

// Ports dom.ts#_clickablePoint/_offsetPoint: the point an action on this
// element aims at, in its own frame's viewport.
//
// With `position` it is that offset from the padding box (upstream adds the
// border to the border-box origin). Without it, it is the centre of the first
// of the element's boxes that is still visible once clipped to the viewport:
// a link that wraps over two lines is clicked on its first line, not in the
// gap between the two. Returns `{ error }` when there is no such point.
function clickablePoint(element, position) {
  scrollPointIntoView(element, position || null);
  if (position) {
    const rect = nodeBox(element);
    let borderLeft = 0, borderTop = 0;
    if (element.nodeType === 1) {
      const style = element.ownerDocument.defaultView.getComputedStyle(element);
      borderLeft = parseFloat(style.borderLeftWidth) || 0;
      borderTop = parseFloat(style.borderTopWidth) || 0;
    }
    return { x: rect.left + borderLeft + position.x, y: rect.top + borderTop + position.y };
  }
  const rects = nodeRects(element);
  if (!rects.length)
    return { error: 'Element is not visible' };
  const viewport = viewportSize(element.ownerDocument);
  for (const r of rects) {
    const left = Math.max(r.left, 0);
    const top = Math.max(r.top, 0);
    const right = Math.min(r.right, viewport.width);
    const bottom = Math.min(r.bottom, viewport.height);
    if ((right - left) * (bottom - top) > 0.99) {
      // Firefox takes integer coordinates and floors them: the centre of a
      // 1px box at 20.23 would land at 20, outside. As upstream's
      // findIntegerPointInsideQuad, nudge onto an integer inside the box when
      // the floor would fall out (wide boxes keep their exact centre).
      const inside = (c, lo, hi) => Math.floor(c) >= lo ? c : (Math.ceil(lo) < hi ? Math.ceil(lo) : c);
      return { x: inside((left + right) / 2, left, right), y: inside((top + bottom) / 2, top, bottom) };
    }
  }
  return { error: 'Element is outside of the viewport' };
}

// The point the hit-target check tests; null when there is none yet.
function actionPointFor(element, position) {
  const point = clickablePoint(element, position);
  return point.error ? null : point;
}

// Returns the name of the first state the element does not satisfy, or null.
function checkStates(node, states, options) {
  for (const state of states) {
    if (state === 'stable') {
      const element = retarget(node, 'no-follow-label');
      if (!element || !element.isConnected)
        return 'attached';
      if (!checkElementIsStable(element))
        return 'stable';
      continue;
    }
    if (state === 'receivesEvents') {
      // As dom.ts: the point is computed on the node itself, and the hit
      // must land on it or on the button/link it belongs to.
      const target = node;
      const element = retarget(node, 'button-link');
      if (!target || !element || !element.isConnected)
        return 'attached';
      const point = actionPointFor(target, options && options.position);
      if (!point)
        return 'inviewport';
      const blocker = hitTargetAt(element, point);
      if (blocker) {
        // dom.ts#_retryPointerAction: a sticky header can sit right where the
        // default scroll puts the element, so each retry scrolls it to a
        // different edge.
        scrollAttempts.set(target, (scrollAttempts.get(target) || 0) + 1);
        return 'receivesEvents:' + blocker;
      }
      continue;
    }
    const result = elementState(node, state);
    if (result.received === 'error:notconnected')
      return 'attached';
    if (!result.matches)
      return state;
  }
  return null;
}

// ------------------------------------------------------------ fill

// An error the action must report as is, instead of retrying until the
// timeout: upstream's createStacklessError. `run` turns it into
// `{error: 'fatal'}`.
function fatalError(message) {
  const error = new Error(message);
  error.__pwFatal = true;
  return error;
}

// Ports injectedScript.ts#fill.
function fill(node, value) {
  const element = retarget(node, 'follow-label');
  if (!element)
    return 'error:notconnected';
  if (element.nodeName.toLowerCase() === 'input') {
    const input = element;
    const type = input.type.toLowerCase();
    const kInputTypesToSetValue = new Set(['color', 'date', 'time', 'datetime-local', 'month', 'range', 'week']);
    const kInputTypesToTypeInto = new Set(['', 'email', 'number', 'password', 'search', 'tel', 'text', 'url']);
    if (!kInputTypesToTypeInto.has(type) && !kInputTypesToSetValue.has(type))
      throw fatalError('Input of type "' + type + '" cannot be filled');
    if (type === 'number') {
      value = value.trim();
      if (isNaN(Number(value)))
        throw fatalError('Cannot type text into input[type=number]');
    }
    if (type === 'color')
      value = value.toLowerCase();
    if (kInputTypesToSetValue.has(type)) {
      value = value.trim();
      input.focus();
      input.value = value;
      if (input.value !== value)
        throw fatalError('Malformed value');
      element.dispatchEvent(newEvent(element.ownerDocument, 'input', { bubbles: true, composed: true }));
      element.dispatchEvent(newEvent(element.ownerDocument, 'change', { bubbles: true }));
      return 'done';
    }
  } else if (element.nodeName.toLowerCase() === 'textarea') {
    // Nothing to check here.
  } else if (!element.isContentEditable) {
    throw fatalError('Element is not an <input>, <textarea> or [contenteditable] element');
  }
  selectText(element);
  return 'needsinput';
}

// `new Event` must survive a page that redefines `window.Event`: the
// interface object is still reachable from an event the document creates.
function newEvent(doc, type, init) {
  const Ctor = typeof Event === 'function' ? Event : doc.createEvent('Event').constructor;
  return new Ctor(type, init);
}

// Ports injectedScript.ts#selectOptions. An option element handed over as a
// handle arrives as `{ token }`: the Dart side stamped the element with
// `__pwSelectToken` first, since injected calls take no handle arguments.
function selectOptions(node, optionsToSelect) {
  const element = retarget(node, 'follow-label');
  if (!element)
    return 'error:notconnected';
  if (element.nodeName.toLowerCase() !== 'select')
    throw fatalError('Element is not a <select> element');
  const select = element;
  const options = [...select.options];
  const selectedOptions = [];
  let remainingOptionsToSelect = optionsToSelect.slice();
  for (let index = 0; index < options.length; index++) {
    const option = options[index];
    const normalizedOptionLabel = normalizeWhiteSpace(option.label);
    const filter = optionToSelect => {
      if (optionToSelect.token !== undefined)
        return option.__pwSelectToken === optionToSelect.token;
      const matchesLabel = label => label === option.label || normalizeWhiteSpace(label) === normalizedOptionLabel;
      let matches = true;
      if (optionToSelect.valueOrLabel !== undefined)
        matches = matches && (optionToSelect.valueOrLabel === option.value || matchesLabel(optionToSelect.valueOrLabel));
      if (optionToSelect.value !== undefined)
        matches = matches && optionToSelect.value === option.value;
      if (optionToSelect.label !== undefined)
        matches = matches && matchesLabel(optionToSelect.label);
      if (optionToSelect.index !== undefined)
        matches = matches && optionToSelect.index === index;
      return matches;
    };
    if (!remainingOptionsToSelect.some(filter))
      continue;
    if (!elementState(option, 'enabled').matches)
      return 'error:optionnotenabled';
    selectedOptions.push(option);
    if (select.multiple) {
      remainingOptionsToSelect = remainingOptionsToSelect.filter(o => !filter(o));
    } else {
      remainingOptionsToSelect = [];
      break;
    }
  }
  if (remainingOptionsToSelect.length)
    return 'error:optionsnotfound';
  select.value = undefined;
  selectedOptions.forEach(option => option.selected = true);
  select.dispatchEvent(newEvent(select.ownerDocument, 'input', { bubbles: true, composed: true }));
  select.dispatchEvent(newEvent(select.ownerDocument, 'change', { bubbles: true }));
  return selectedOptions.map(option => option.value);
}

// Ports injectedScript.ts#_eventTypes and #dispatchEvent: the event gets
// the interface its type has in the browser (a click is a MouseEvent, a drop
// a DragEvent), so the listener sees clientX, dataTransfer, deltaY...
const kEventTypes = new Map([
  ['auxclick', 'mouse'], ['click', 'mouse'], ['dblclick', 'mouse'], ['mousedown', 'mouse'],
  ['mouseeenter', 'mouse'], ['mouseleave', 'mouse'], ['mousemove', 'mouse'], ['mouseout', 'mouse'],
  ['mouseover', 'mouse'], ['mouseup', 'mouse'], ['mousewheel', 'mouse'],
  ['keydown', 'keyboard'], ['keyup', 'keyboard'], ['keypress', 'keyboard'], ['textInput', 'keyboard'],
  ['touchstart', 'touch'], ['touchmove', 'touch'], ['touchend', 'touch'], ['touchcancel', 'touch'],
  ['pointerover', 'pointer'], ['pointerout', 'pointer'], ['pointerenter', 'pointer'], ['pointerleave', 'pointer'],
  ['pointerdown', 'pointer'], ['pointerup', 'pointer'], ['pointermove', 'pointer'], ['pointercancel', 'pointer'],
  ['gotpointercapture', 'pointer'], ['lostpointercapture', 'pointer'],
  ['focus', 'focus'], ['blur', 'focus'],
  ['drag', 'drag'], ['dragstart', 'drag'], ['dragend', 'drag'], ['dragover', 'drag'],
  ['dragenter', 'drag'], ['dragleave', 'drag'], ['dragexit', 'drag'], ['drop', 'drag'],
  ['wheel', 'wheel'],
  ['deviceorientation', 'deviceorientation'], ['deviceorientationabsolute', 'deviceorientation'],
  ['devicemotion', 'devicemotion'],
]);

function dispatchEventOn(node, type, eventInitObj) {
  let event;
  const eventInit = Object.assign({ bubbles: true, cancelable: true, composed: true }, eventInitObj);
  const doc = node.ownerDocument || document;
  const win = doc.defaultView || window;
  switch (kEventTypes.get(type)) {
    case 'mouse': event = new win.MouseEvent(type, eventInit); break;
    case 'keyboard': event = new win.KeyboardEvent(type, eventInit); break;
    case 'touch': {
      const toTouch = t => t instanceof win.Touch ? t : new win.Touch(Object.assign({}, t, { target: t.target || node }));
      if (eventInit.touches) eventInit.touches = eventInit.touches.map(toTouch);
      if (eventInit.targetTouches) eventInit.targetTouches = eventInit.targetTouches.map(toTouch);
      if (eventInit.changedTouches) eventInit.changedTouches = eventInit.changedTouches.map(toTouch);
      event = new win.TouchEvent(type, eventInit);
      break;
    }
    case 'pointer': event = new win.PointerEvent(type, eventInit); break;
    case 'focus': event = new win.FocusEvent(type, eventInit); break;
    case 'drag': event = new win.DragEvent(type, eventInit); break;
    case 'wheel': event = new win.WheelEvent(type, eventInit); break;
    case 'deviceorientation':
      try {
        event = new win.DeviceOrientationEvent(type, eventInit);
      } catch (e) {
        event = doc.createEvent('DeviceOrientationEvent');
        event.initDeviceOrientationEvent(type, eventInit.bubbles, eventInit.cancelable, eventInit.alpha, eventInit.beta, eventInit.gamma, eventInit.absolute);
      }
      break;
    case 'devicemotion':
      try {
        event = new win.DeviceMotionEvent(type, eventInit);
      } catch (e) {
        event = doc.createEvent('DeviceMotionEvent');
        event.initDeviceMotionEvent(type, eventInit.bubbles, eventInit.cancelable, eventInit.acceleration, eventInit.accelerationIncludingGravity, eventInit.rotationRate, eventInit.interval);
      }
      break;
    default: event = newEvent(doc, type, eventInit); break;
  }
  node.dispatchEvent(event);
}

// Ports injectedScript.ts#selectText.
function selectText(node) {
  const element = retarget(node, 'follow-label');
  if (!element)
    return 'error:notconnected';
  if (element.nodeName.toLowerCase() === 'input') {
    element.select();
    element.focus();
    return 'done';
  }
  if (element.nodeName.toLowerCase() === 'textarea') {
    element.selectionStart = 0;
    element.selectionEnd = element.value.length;
    element.focus();
    return 'done';
  }
  element.focus();
  const range = element.ownerDocument.createRange();
  range.selectNodeContents(element);
  const selection = element.ownerDocument.defaultView.getSelection();
  if (selection) {
    selection.removeAllRanges();
    selection.addRange(range);
  }
  return 'done';
}

// ------------------------------------------------------------ aria snapshot
//
// Hand port of upstream `packages/injected/src/ariaSnapshot.ts` (tree building
// and YAML rendering), `ariaSnapshotDistiller.ts` (`normalizePlugins` and
// `aiPlugins`) and `yamlEscapeKeyIfNeeded`/`yamlEscapeValueIfNeeded` from
// `packages/isomorphic/yaml.ts`.
//
// The `default` mode - the tree that `toMatchAriaSnapshot` compares against -
// and the `ai` mode, with its element refs, `cursor`/`active` markers, iframe
// refs and the `aiPlugins` of the distiller. The `codegen` and `autoexpect`
// modes are not ported.

// https://www.w3.org/TR/wai-aria-1.2/#aria-invalid
const kAriaInvalidRoles = ['application', 'checkbox', 'columnheader', 'combobox', 'gridcell', 'listbox', 'radiogroup', 'rowheader', 'searchbox', 'slider', 'spinbutton', 'switch', 'textbox', 'tree'];

function getAriaInvalid(element) {
  const ariaInvalid = element.getAttribute('aria-invalid');
  if (!ariaInvalid || ariaInvalid.trim() === '' || ariaInvalid.toLocaleLowerCase() === 'false')
    return 'false';
  if (ariaInvalid === 'true' || ariaInvalid === 'grammar' || ariaInvalid === 'spelling')
    return ariaInvalid;
  return 'true';
}

// Data URLs carry megabytes of base64 that help nobody reading a snapshot.
function truncateDataUrl(url) {
  if (!url.startsWith('data:'))
    return url;
  const comma = url.indexOf(',');
  if (comma === -1)
    return url;
  return url.slice(0, comma + 1) + '…';
}

// Upstream keeps the element of each aria node under a symbol, out of the
// node's JSON: the `box` of `renderAriaTreeAsJSON` is measured on it.
const kAriaNodeElementSymbol = Symbol('element');

function ariaNodeElement(ariaNode) {
  return ariaNode[kAriaNodeElementSymbol];
}

function setAriaNodeElement(ariaNode, element) {
  ariaNode[kAriaNodeElementSymbol] = element;
}

// `ariaSnapshot.ts#lastRef`: the last `e<n>` handed out in this document.
let lastAriaRef = 0;

// ariaSnapshot.ts#computeAriaRef: an element keeps its ref for as long as its
// role and name stay the same.
function computeAriaRef(ariaNode, options) {
  if (options.refs === 'none')
    return;
  if (options.refs === 'interactable' && (!ariaNode.box.visible || !ariaNode.receivesPointerEvents))
    return;

  const element = ariaNodeElement(ariaNode);
  let ariaRef = element._ariaRef;
  if (!ariaRef || ariaRef.role !== ariaNode.role || ariaRef.name !== ariaNode.name) {
    ariaRef = { role: ariaNode.role, name: ariaNode.name, ref: (options.refPrefix || '') + 'e' + (++lastAriaRef) };
    element._ariaRef = ariaRef;
  }
  ariaNode.ref = ariaRef.ref;
}

// `nameSourceElements` collects, per node, the elements its accessible name
// was computed from; only the `ai` mode's distiller reads it.
function toAriaNode(element, options, nameSourceElements) {
  const active = element.ownerDocument.activeElement === element && element.ownerDocument.hasFocus();
  if (element.nodeName === 'IFRAME' || element.nodeName === 'FRAME') {
    const ariaNode = {
      role: 'iframe',
      name: '',
      children: [],
      props: {},
      box: computeBox(element),
      receivesPointerEvents: true,
      active,
    };
    setAriaNodeElement(ariaNode, element);
    computeAriaRef(ariaNode, options);
    return ariaNode;
  }

  const defaultRole = options.includeGenericRole ? 'generic' : null;
  const role = getAriaRole(element) || defaultRole;
  if (!role || role === 'presentation' || role === 'none')
    return null;

  const accessibleName = getElementAccessibleNameWithElements(element, false);
  const receivesEvents = receivesPointerEvents(element);
  const box = computeBox(element);
  if (role === 'generic' && box.inline && element.childNodes.length === 1 &&
      element.childNodes[0].nodeType === 3)
    return null;

  const result = {
    role,
    name: normalizeWhiteSpace(accessibleName.text),
    children: [],
    props: {},
    box,
    receivesPointerEvents: receivesEvents,
    active,
  };
  setAriaNodeElement(result, element);
  if (nameSourceElements)
    nameSourceElements.set(result, accessibleName.elements);
  computeAriaRef(result, options);

  if (kAriaCheckedRoles.includes(role))
    result.checked = getAriaChecked(element);
  if (kAriaDisabledRoles.includes(role))
    result.disabled = getAriaDisabled(element);
  if (kAriaExpandedRoles.includes(role))
    result.expanded = getAriaExpanded(element);
  if (kAriaInvalidRoles.includes(role)) {
    const invalid = getAriaInvalid(element);
    result.invalid = invalid === 'false' ? false : invalid === 'true' ? true : invalid;
  }
  if (kAriaLevelRoles.includes(role))
    result.level = getAriaLevel(element);
  if (kAriaPressedRoles.includes(role))
    result.pressed = getAriaPressed(element);
  if (kAriaSelectedRoles.includes(role))
    result.selected = getAriaSelected(element);

  const tagName = elementSafeTagName(element);
  if (tagName === 'INPUT' || tagName === 'TEXTAREA') {
    if (element.type !== 'checkbox' && element.type !== 'radio' && element.type !== 'file') {
      result.children = [element.value];
      // Not upstream's: upstream only has the text child, this port also has a
      // `value` field on `AccessibilityNode` and fills it from the same place.
      // The YAML renderer below ignores it and renders the text child.
      result.value = element.value;
    }
  }

  // Not upstream's: upstream keeps the description out of the aria node because
  // its YAML never renders one. This port's `AccessibilityNode` has carried a
  // `description` since before aria snapshots existed, and the value comes from
  // upstream's own `getElementAccessibleDescription`, the one behind
  // `getByRole(description:)`. The YAML renderer below ignores it.
  const description = getElementAccessibleDescription(element, false);
  if (description)
    result.description = description;

  return result;
}

// ariaSnapshot.ts#toInternalOptions. `includeGenericRole` is also honoured
// outside the `ai` mode: the port's `accessibilitySnapshot` asks for it.
function toAriaInternalOptions(options) {
  const renderBoxes = options.boxes;
  if (options.mode === 'ai') {
    // For AI consumption.
    return {
      visibility: 'ariaOrVisible',
      refs: 'interactable',
      refPrefix: options.refPrefix,
      includeGenericRole: true,
      renderActive: !options.doNotRenderActive,
      renderCursorPointer: true,
      renderBoxes,
    };
  }
  if (options.mode === 'autoexpect') {
    // To auto-generate assertions on visible elements.
    return { visibility: 'ariaAndVisible', refs: 'none', renderBoxes, includeGenericRole: options.includeGenericRole };
  }
  // To match aria snapshot.
  return { visibility: 'aria', refs: 'none', renderBoxes, includeGenericRole: options.includeGenericRole };
}

// Builds upstream's aria tree rooted at `rootElement`. Returns the `fragment`
// root whose children are the real nodes; string children are text.
function generateAriaTree(rootElement, options) {
  return generateAriaSnapshot(rootElement, options).root;
}

// ariaSnapshot.ts#generateAriaTree: the tree plus, in the `ai` mode, the
// element behind each ref (`info`), the ref of each element (`refs`) and the
// refs of the iframes, whose content the caller stitches in.
function generateAriaSnapshot(rootElement, publicOptions) {
  const options = toAriaInternalOptions(publicOptions);
  const visited = new Set();
  // For each node, the elements that contributed to its accessible name.
  const nameSourceElements = new Map();
  const root = { role: 'fragment', name: '', children: [], props: {}, box: computeBox(rootElement), receivesPointerEvents: true };
  setAriaNodeElement(root, rootElement);
  const snapshot = { root, info: new Map(), refs: new Map(), iframeRefs: [] };

  const visit = (ariaNode, node, parentElementVisible) => {
    if (visited.has(node))
      return;
    visited.add(node);

    if (node.nodeType === 3 && node.nodeValue) {
      if (!parentElementVisible)
        return;
      const text = node.nodeValue;
      // <textarea>AAA</textarea> should not report AAA as a child of the textarea.
      if (ariaNode.role !== 'textbox' && text)
        ariaNode.children.push(text);
      return;
    }

    if (node.nodeType !== 1)
      return;

    const element = node;
    const isElementVisibleForAria = !isElementHiddenForAria(element);
    let visible = isElementVisibleForAria;
    if (options.visibility === 'ariaOrVisible')
      visible = isElementVisibleForAria || isElementVisible(element);
    if (options.visibility === 'ariaAndVisible')
      visible = isElementVisibleForAria && isElementVisible(element);

    // Optimization: if we only consider aria visibility, we can skip child
    // elements because they will not be visible for aria as well.
    if (options.visibility === 'aria' && !visible)
      return;

    const ariaChildren = [];
    if (element.hasAttribute('aria-owns')) {
      const ids = element.getAttribute('aria-owns').split(/\s+/);
      for (const id of ids) {
        const ownedElement = rootElement.ownerDocument.getElementById(id);
        if (ownedElement)
          ariaChildren.push(ownedElement);
      }
    }

    const childAriaNode = visible ? toAriaNode(element, options, nameSourceElements) : null;
    if (childAriaNode && (element.getAttribute('aria-hidden') || '').toLowerCase() === 'true')
      childAriaNode.props['aria-hidden'] = 'true';
    let elementInfo;
    if (childAriaNode) {
      if (childAriaNode.ref) {
        elementInfo = { element, nameFromContentRefs: [] };
        snapshot.info.set(childAriaNode.ref, elementInfo);
        snapshot.refs.set(element, childAriaNode.ref);
        if (childAriaNode.role === 'iframe')
          snapshot.iframeRefs.push(childAriaNode.ref);
      }
      ariaNode.children.push(childAriaNode);
    }
    processElement(childAriaNode || ariaNode, element, ariaChildren, visible);

    // Now that the subtree is processed, every descendant that contributed to
    // this node's accessible name has its ref assigned, so we can resolve
    // those refs as the name's origins.
    if (elementInfo) {
      for (const contributor of nameSourceElements.get(childAriaNode) || []) {
        const ref = snapshot.refs.get(contributor);
        if (ref && ref !== childAriaNode.ref)
          elementInfo.nameFromContentRefs.push(ref);
      }
    }
  };

  function processElement(ariaNode, element, ariaChildren, parentElementVisible) {
    // Surround every element with spaces for the sake of concatenated text nodes.
    const style = getElementComputedStyle(element);
    const display = (style && style.display) || 'inline';
    const treatAsBlock = (display !== 'inline' || element.nodeName === 'BR') ? ' ' : '';
    if (treatAsBlock)
      ariaNode.children.push(treatAsBlock);

    ariaNode.children.push(getCSSContent(element, '::before') || '');
    const assignedNodes = element.nodeName === 'SLOT' ? element.assignedNodes() : [];
    if (assignedNodes.length) {
      for (const child of assignedNodes)
        visit(ariaNode, child, parentElementVisible);
    } else {
      for (let child = element.firstChild; child; child = child.nextSibling) {
        if (!child.assignedSlot)
          visit(ariaNode, child, parentElementVisible);
      }
      if (element.shadowRoot) {
        for (let child = element.shadowRoot.firstChild; child; child = child.nextSibling)
          visit(ariaNode, child, parentElementVisible);
      }
    }

    for (const child of ariaChildren)
      visit(ariaNode, child, parentElementVisible);

    ariaNode.children.push(getCSSContent(element, '::after') || '');

    if (treatAsBlock)
      ariaNode.children.push(treatAsBlock);

    if (ariaNode.children.length === 1 && ariaNode.name === ariaNode.children[0])
      ariaNode.children = [];

    if (ariaNode.role === 'link' && element.hasAttribute('href'))
      ariaNode.props['url'] = truncateDataUrl(element.getAttribute('href'));

    if (ariaNode.role === 'textbox' && element.hasAttribute('placeholder') &&
        element.getAttribute('placeholder') !== ariaNode.name)
      ariaNode.props['placeholder'] = element.getAttribute('placeholder');
  }

  visit(root, rootElement, true);
  if (publicOptions.mode === 'ai')
    runAriaDistillerPlugins(snapshot, kAiDistillerPlugins, publicOptions);
  else
    distillAriaNode(root);
  return snapshot;
}

// The `mergeStringChildren` plugin: the tree builder emits raw text tokens -
// text nodes, CSS content, block spacing markers - as string children.
function mergeStringChildren(node) {
  const children = [];
  let buffer = [];
  const flush = () => {
    if (!buffer.length)
      return;
    const text = normalizeWhiteSpace(buffer.join(''));
    if (text)
      children.push(text);
    buffer = [];
  };
  for (const child of node.children) {
    if (typeof child === 'string') {
      buffer.push(child);
    } else {
      flush();
      children.push(child);
    }
  }
  flush();
  node.children = children;
  if (node.children.length === 1 && node.children[0] === node.name)
    node.children = [];
}

// The `unwrapSingleChildGenerics` plugin. This mode assigns no refs, so it only
// ever fires on a childless nameless generic, which can only show up when
// `includeGenericRole` is on.
function isUnwrappableGeneric(node) {
  return node.role === 'generic' && !node.name && node.children.length <= 1 &&
      node.children.every(child => typeof child !== 'string' && !!child.ref);
}

// Upstream's distiller with `normalizePlugins`: one post-order traversal where
// each node is merged first and then possibly unwrapped into its parent.
function distillAriaNode(node) {
  const children = [];
  for (const child of node.children) {
    if (typeof child === 'string') {
      children.push(child);
      continue;
    }
    distillAriaNode(child);
    if (isUnwrappableGeneric(child)) {
      for (const grandChild of child.children)
        children.push(grandChild);
      continue;
    }
    children.push(child);
  }
  node.children = children;
  mergeStringChildren(node);
}

// ariaSnapshotDistiller.ts, the `ai` preset. Distillation makes the snapshot
// less verbose without losing information: after the full tree is built, a
// single traversal applies the chained plugins below, babel-style. Each plugin
// is a visitor: `enter` runs pre-order, `exit` runs post-order after the
// children were traversed - and possibly removed, unwrapped or inlined. Either
// hook can detach the node by returning 'remove' (from `enter`, the subtree is
// then not traversed and no further hooks run for it), or replace the node
// with its children by returning 'unwrap' (from `enter`, the hoisted children
// are re-visited in the node's place; from `exit`, they were already traversed
// and are spliced in as is). Plugins mutate the tree in place;
// `snapshot.info` and `snapshot.refs` are left intact, so refs of removed
// nodes still resolve through the aria-ref selector engine.
//
// The `default` mode keeps `distillAriaNode` above, the same two
// `normalizePlugins` as one hand-written traversal.
function runAriaDistillerPlugins(snapshot, plugins, options) {
  const ctx = { snapshot, depth: -1, maxDepth: options.depth, ancestors: [], pendingContentRefs: new Set() };
  const traverse = (node, depth) => {
    const children = [];
    const visitChild = child => {
      if (typeof child === 'string') {
        children.push(child);
        return;
      }
      ctx.depth = depth + 1;
      for (const plugin of plugins) {
        const result = plugin.enter ? plugin.enter(child, ctx) : undefined;
        if (result === 'remove')
          return;
        if (result === 'unwrap') {
          child.children.forEach(visitChild);
          return;
        }
      }
      traverse(child, depth + 1);
      ctx.depth = depth + 1;
      for (const plugin of plugins) {
        const result = plugin.exit ? plugin.exit(child, ctx) : undefined;
        if (result === 'remove')
          return;
        if (result === 'unwrap') {
          children.push(...child.children);
          return;
        }
      }
      children.push(child);
    };
    ctx.ancestors.push(node);
    node.children.forEach(visitChild);
    ctx.ancestors.pop();
    node.children = children;
  };
  // Hooks run on the root as well, but the root cannot be removed or unwrapped.
  for (const plugin of plugins) {
    if (plugin.enter)
      plugin.enter(snapshot.root, ctx);
  }
  traverse(snapshot.root, -1);
  ctx.depth = -1;
  for (const plugin of plugins) {
    if (plugin.exit)
      plugin.exit(snapshot.root, ctx);
  }
}

// A generic node whose only content is text - it carries no structure of its own.
function isLeafGenericAriaNode(node) {
  return node.role === 'generic' && node.children.every(child => typeof child === 'string');
}

// Removing the click target root would hide an actionable element from the snapshot.
function isClickTargetRoot(node, ctx) {
  return !!node.ref && hasPointerCursor(node) && !ctx.ancestors.some(ancestor => !!ancestor.ref && hasPointerCursor(ancestor));
}

// Only unwrap a generic that encloses at most one element, logical grouping
// still makes sense, even if it is not ref-able. The decision is made on
// `exit`, so nested wrappers collapse bottom-up. A generic emptied by the
// other plugins is dropped, unless it is the click target root, for example
// an icon-only button.
const kUnwrapSingleChildGenericsPlugin = {
  name: 'unwrapSingleChildGenerics',
  exit(node, ctx) {
    if (node.role !== 'generic' || node.name || node.children.length > 1 || !node.children.every(child => typeof child !== 'string' && !!child.ref))
      return;
    if (!node.children.length && isClickTargetRoot(node, ctx))
      return;
    return 'unwrap';
  },
};

// A decorative image - role `img` with no accessible name and no content -
// carries no information. A clickable image outside of any clickable
// container is not decorative though - e.g. a bare svg icon acting as a
// button - and is kept.
const kRemoveNamelessImagesPlugin = {
  name: 'removeNamelessImages',
  exit(node, ctx) {
    if (node.role === 'img' && !node.name && !node.children.length && !isClickTargetRoot(node, ctx))
      return 'remove';
  },
};

// The node's accessible name is derived from content; when every node that
// contributed to it is represented in the output anyway, the name would just
// repeat that content and is dropped. Single-pass bookkeeping over the shared
// `pendingContentRefs` set: entering a node clears its own ref - it is now
// represented - except for leaf generics, which only exist to supply text and
// are dropped by `removeNameRepeatingChild` once a kept name shows it. On
// exit, either every contributor was cleared and the name goes, or the kept
// name now represents its contributors, so they are cleared for the benefit
// of the ancestors.
const kRemoveRedundantNamesPlugin = {
  name: 'removeRedundantNames',
  enter(node, ctx) {
    if (!node.ref)
      return;
    const info = ctx.snapshot.info.get(node.ref);
    for (const ref of (info && info.nameFromContentRefs) || [])
      ctx.pendingContentRefs.add(ref);
    const beyondDepth = !!ctx.maxDepth && ctx.depth > ctx.maxDepth;
    if (!beyondDepth && !isLeafGenericAriaNode(node))
      ctx.pendingContentRefs.delete(node.ref);
  },
  exit(node, ctx) {
    if (!node.ref)
      return;
    const info = ctx.snapshot.info.get(node.ref);
    const nameFromContentRefs = info && info.nameFromContentRefs;
    if (!nameFromContentRefs || !nameFromContentRefs.length)
      return;
    if (nameFromContentRefs.every(ref => !ctx.pendingContentRefs.has(ref))) {
      node.name = '';
    } else {
      for (const ref of nameFromContentRefs)
        ctx.pendingContentRefs.delete(ref);
    }
  },
};

// A generic whose whole content is a piece of text - a single text child, or
// just an accessible name - that repeats the parent's accessible name adds no
// information, so it removes itself. The removed text then only survives
// through the names derived from it, so the node's ref is marked pending
// again, and `removeRedundantNames` keeps those names.
const kRemoveNameRepeatingChildPlugin = {
  name: 'removeNameRepeatingChild',
  exit(node, ctx) {
    const parent = ctx.ancestors[ctx.ancestors.length - 1];
    if (!parent || !parent.name || node.role !== 'generic' || node.active || Object.keys(node.props).length)
      return;
    const singleTextChild = node.children.length === 1 && typeof node.children[0] === 'string' ? node.children[0] : undefined;
    const text = node.name ? (node.children.length ? undefined : node.name) : singleTextChild;
    if (text && text === parent.name) {
      if (node.ref)
        ctx.pendingContentRefs.add(node.ref);
      return 'remove';
    }
  },
};

// A generic whose only child is a nameless leaf generic inlines that child's
// text: `generic: - generic: "text"` becomes `generic: "text"`. Runs
// post-order, so chains collapse bottom-up.
const kInlineTextIntoGenericPlugin = {
  name: 'inlineTextIntoGeneric',
  exit(node) {
    if (node.role !== 'generic' || Object.keys(node.props).length || node.children.length !== 1)
      return;
    const child = node.children[0];
    if (typeof child === 'string')
      return;
    if (child.role !== 'generic' || child.name || child.active || Object.keys(child.props).length)
      return;
    if (child.children.length === 1 && typeof child.children[0] === 'string')
      node.children = [child.children[0]];
  },
};

// The ai preset compresses the snapshot on top of normalization. On exit,
// text is first inlined into the node, so that `removeNameRepeatingChild`
// faces the real parent when it compares.
const kAiDistillerPlugins = [
  { name: 'mergeStringChildren', exit: mergeStringChildren },
  kRemoveNamelessImagesPlugin,
  kRemoveRedundantNamesPlugin,
  kInlineTextIntoGenericPlugin,
  kRemoveNameRepeatingChildPlugin,
  kUnwrapSingleChildGenericsPlugin,
];

function yamlStringNeedsQuotes(str) {
  if (str.length === 0)
    return true;
  // Strings with leading or trailing whitespace need quotes.
  if (/^\s|\s$/.test(str))
    return true;
  // Strings containing control characters need quotes.
  if (/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]/.test(str))
    return true;
  // Strings starting with '-' need quotes.
  if (/^-/.test(str))
    return true;
  // Strings containing ':' or '\n' followed by a space or at the end need quotes.
  if (/[\n:](\s|$)/.test(str))
    return true;
  // Strings containing '#' preceded by a space need quotes (comment indicator).
  if (/\s#/.test(str))
    return true;
  // Strings that contain line breaks need quotes.
  if (/[\n\r]/.test(str))
    return true;
  // Strings starting with indicator characters or quotes need quotes.
  if (/^[&*\],?!>|@"'#%]/.test(str))
    return true;
  // Strings containing special characters that could cause ambiguity.
  if (/[{}`]/.test(str))
    return true;
  // YAML array starts with [.
  if (/^\[/.test(str))
    return true;
  // Non-string types recognized by YAML.
  if (!isNaN(Number(str)) || ['y', 'n', 'yes', 'no', 'true', 'false', 'on', 'off', 'null'].includes(str.toLowerCase()))
    return true;
  return false;
}

function yamlEscapeKeyIfNeeded(str) {
  if (!yamlStringNeedsQuotes(str))
    return str;
  return "'" + str.replace(/'/g, "''") + "'";
}

function yamlEscapeValueIfNeeded(str) {
  if (!yamlStringNeedsQuotes(str))
    return str;
  return '"' + str.replace(/[\\"\x00-\x1f\x7f-\x9f]/g, c => {
    switch (c) {
      case '\\': return '\\\\';
      case '"': return '\\"';
      case '\b': return '\\b';
      case '\f': return '\\f';
      case '\n': return '\\n';
      case '\r': return '\\r';
      case '\t': return '\\t';
      default:
        return '\\x' + c.charCodeAt(0).toString(16).padStart(2, '0');
    }
  }) + '"';
}

function hasPointerCursor(ariaNode) {
  return !!ariaNode.box && ariaNode.box.cursor === 'pointer';
}

// Port of `ariaSnapshot.ts#renderAriaTreeAsJSON`: the tree as upstream's
// `AriaSnapshotJSON`, the shape both `ariaSnapshotJSON()` and the YAML come
// from. `depth` stops below the nodes at that depth (a single text child is
// still rendered), `boxes` adds each element's rounded client rect.
function renderAriaTreeAsJSON(root, options) {
  options = options || {};
  const visit = (ariaNode, depth, renderCursorPointer) => {
    // Upstream's `iframeDepths`: how deep each rendered iframe is, so the
    // caller knows how much depth is left for the frame's own snapshot.
    if (ariaNode.role === 'iframe' && ariaNode.ref && options.iframeDepths)
      options.iframeDepths[ariaNode.ref] = depth;
    const node = { role: ariaNode.role };
    if (ariaNode.name)
      node.name = ariaNode.name;
    if (ariaNode.checked === 'mixed' || ariaNode.checked === true)
      node.checked = ariaNode.checked;
    if (ariaNode.disabled)
      node.disabled = true;
    if (ariaNode.expanded)
      node.expanded = true;
    if (ariaNode.active && options.renderActive)
      node.active = true;
    if (ariaNode.invalid)
      node.invalid = ariaNode.invalid;
    if (ariaNode.level)
      node.level = ariaNode.level;
    if (ariaNode.pressed === 'mixed' || ariaNode.pressed === true)
      node.pressed = ariaNode.pressed;
    if (ariaNode.selected === true)
      node.selected = true;
    if (ariaNode.ref) {
      node.ref = ariaNode.ref;
      if (renderCursorPointer && hasPointerCursor(ariaNode))
        node.cursor = 'pointer';
    }
    if (options.boxes) {
      const element = ariaNodeElement(ariaNode);
      if (element) {
        const r = element.getBoundingClientRect();
        node.box = { x: Math.round(r.x), y: Math.round(r.y), width: Math.round(r.width), height: Math.round(r.height) };
      }
    }
    if (ariaNode.props.url !== undefined)
      node.url = ariaNode.props.url;
    if (ariaNode.props.placeholder !== undefined)
      node.placeholder = ariaNode.props.placeholder;
    if (ariaNode.props['aria-hidden'] !== undefined)
      node.ariaHidden = true;

    const singleTextChild = ariaNode.children.length === 1 && typeof ariaNode.children[0] === 'string' ? ariaNode.children[0] : undefined;
    const isAtDepthLimit = !!options.depth && depth === options.depth;
    if (singleTextChild !== undefined) {
      node.text = singleTextChild;
    } else if (!isAtDepthLimit && ariaNode.children.length) {
      const inCursorPointer = !!ariaNode.ref && renderCursorPointer && hasPointerCursor(ariaNode);
      node.children = ariaNode.children.map(child => {
        if (typeof child === 'string')
          return child;
        return visit(child, depth + 1, renderCursorPointer && !inCursorPointer);
      });
    }
    return node;
  };

  const json = [];
  // Do not render the root fragment, just its children.
  const nodesToRender = root.role === 'fragment' ? root.children : [root];
  for (const nodeToRender of nodesToRender) {
    if (typeof nodeToRender === 'string')
      json.push({ role: 'text', text: nodeToRender });
    else
      json.push(visit(nodeToRender, 0, !!options.renderCursorPointer));
  }
  return json;
}

// Port of `ariaSnapshotRenderer.ts#renderAriaSnapshotAsYaml`, without the
// `convertStringsToRegex` option of upstream's `codegen` mode.
function renderAriaSnapshotAsYaml(snapshot) {
  const lines = [];
  const indent = depth => '  '.repeat(depth);

  const visitText = (text, depth) => {
    const escaped = yamlEscapeValueIfNeeded(text);
    if (escaped)
      lines.push(indent(depth) + '- text: ' + escaped);
  };

  const createKey = node => {
    let key = node.role;
    // Yaml has a limit of 1024 characters per key, and we leave some space for
    // role and attributes.
    if (node.name && node.name.length <= 900) {
      const name = node.name;
      if (name) {
        const stringifiedName = name.startsWith('/') && name.endsWith('/') ? name : JSON.stringify(name);
        key += ' ' + stringifiedName;
      }
    }
    if (node.checked === 'mixed')
      key += ' [checked=mixed]';
    if (node.checked === true)
      key += ' [checked]';
    if (node.disabled)
      key += ' [disabled]';
    if (node.expanded)
      key += ' [expanded]';
    if (node.active)
      key += ' [active]';
    if (node.invalid === 'grammar' || node.invalid === 'spelling')
      key += ' [invalid=' + node.invalid + ']';
    if (node.invalid === true)
      key += ' [invalid]';
    if (node.level)
      key += ' [level=' + node.level + ']';
    if (node.pressed === 'mixed')
      key += ' [pressed=mixed]';
    if (node.pressed === true)
      key += ' [pressed]';
    if (node.selected === true)
      key += ' [selected]';
    if (node.ariaHidden)
      key += ' [aria-hidden]';
    if (node.ref) {
      key += ' [ref=' + node.ref + ']';
      if (node.cursor === 'pointer')
        key += ' [cursor=pointer]';
    }
    if (node.box)
      key += ' [box=' + node.box.x + ',' + node.box.y + ',' + node.box.width + ',' + node.box.height + ']';
    return key;
  };

  const visit = (node, depth) => {
    if (node.role === 'text') {
      visitText(node.text || '', depth);
      return;
    }

    const escapedKey = indent(depth) + '- ' + yamlEscapeKeyIfNeeded(createKey(node));
    const props = [];
    if (node.url !== undefined)
      props.push(['url', node.url]);
    if (node.placeholder !== undefined)
      props.push(['placeholder', node.placeholder]);

    if (node.text === undefined && !props.length && !(node.children && node.children.length)) {
      // Leaf node without children.
      lines.push(escapedKey);
    } else if (node.text !== undefined && !props.length) {
      // Leaf node with just some text inside.
      lines.push(escapedKey + ': ' + yamlEscapeValueIfNeeded(node.text));
    } else {
      // Node with (optional) props and some children.
      lines.push(escapedKey + ':');
      for (const [name, value] of props)
        lines.push(indent(depth + 1) + '- /' + name + ': ' + yamlEscapeValueIfNeeded(value));
      if (node.text !== undefined) {
        visitText(node.text, depth + 1);
      } else {
        for (const child of node.children || []) {
          if (typeof child === 'string')
            visitText(child, depth + 1);
          else
            visit(child, depth + 1);
        }
      }
    }
  };

  for (const node of snapshot)
    visit(node, 0);
  return lines.join('\n');
}

// The aria tree as upstream's snapshot YAML: `renderAriaTreeAsJSON` followed
// by `renderAriaSnapshotAsYaml`, as in `injectedScript.ts#ariaSnapshot`.
function renderAriaTree(root, options) {
  return renderAriaSnapshotAsYaml(renderAriaTreeAsJSON(root, options));
}

// The element upstream snapshots a whole frame from: `body`, or the `frameset`
// that stands in for it on the old pages where `document.body` is one.
function ariaSnapshotRoot() {
  return document.body || document.querySelector('frameset') || document.documentElement;
}

// ------------------------------------------------------------- screenshots

// Port of `screenshotter.ts#inPagePrepareForScreenshots`, evaluated in every
// frame before a capture and undone after it. The cleanup handle is parked on
// `window` under upstream's own name, because the capture and the cleanup are
// two separate evaluations and nothing else survives between them.
function prepareForScreenshots(screenshotStyle, hideCaret, disableAnimations, syncAnimations) {
  // In WebKit, sync the animations.
  if (syncAnimations) {
    const style = document.createElement('style');
    style.textContent = 'body {}';
    document.head.appendChild(style);
    document.documentElement.getBoundingClientRect();
    style.remove();
  }

  if (!screenshotStyle && !hideCaret && !disableAnimations)
    return;

  const collectRoots = (root, roots = []) => {
    roots.push(root);
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT);
    do {
      const node = walker.currentNode;
      const shadowRoot = node instanceof Element ? node.shadowRoot : null;
      if (shadowRoot)
        collectRoots(shadowRoot, roots);
    } while (walker.nextNode());
    return roots;
  };

  const roots = collectRoots(document);
  const cleanupCallbacks = [];

  if (screenshotStyle) {
    for (const root of roots) {
      const styleTag = document.createElement('style');
      styleTag.textContent = screenshotStyle;
      if (root === document)
        document.documentElement.append(styleTag);
      else
        root.append(styleTag);
      cleanupCallbacks.push(() => styleTag.remove());
    }
  }

  if (hideCaret) {
    const elements = new Map();
    for (const root of roots) {
      root.querySelectorAll('input,textarea,[contenteditable]').forEach(element => {
        elements.set(element, {
          value: element.style.getPropertyValue('caret-color'),
          priority: element.style.getPropertyPriority('caret-color')
        });
        element.style.setProperty('caret-color', 'transparent', 'important');
      });
    }
    cleanupCallbacks.push(() => {
      for (const [element, value] of elements)
        element.style.setProperty('caret-color', value.value, value.priority);
    });
  }

  if (disableAnimations) {
    const infiniteAnimationsToResume = new Set();
    const handleAnimations = root => {
      for (const animation of root.getAnimations()) {
        if (!animation.effect || animation.playbackRate === 0 || infiniteAnimationsToResume.has(animation))
          continue;
        const endTime = animation.effect.getComputedTiming().endTime;
        if (Number.isFinite(endTime)) {
          try {
            animation.finish();
          } catch (e) {
            // animation.finish() should not throw for finite animations, but
            // we'd like to be on the safe side.
          }
        } else {
          try {
            animation.cancel();
            infiniteAnimationsToResume.add(animation);
          } catch (e) {
            // animation.cancel() should not throw for infinite animations, but
            // we'd like to be on the safe side.
          }
        }
      }
    };
    for (const root of roots) {
      const handleRootAnimations = handleAnimations.bind(null, root);
      handleRootAnimations();
      root.addEventListener('transitionrun', handleRootAnimations);
      root.addEventListener('animationstart', handleRootAnimations);
      cleanupCallbacks.push(() => {
        root.removeEventListener('transitionrun', handleRootAnimations);
        root.removeEventListener('animationstart', handleRootAnimations);
      });
    }
    cleanupCallbacks.push(() => {
      for (const animation of infiniteAnimationsToResume) {
        try {
          animation.play();
        } catch (e) {
          // animation.play() should never throw, but we'd like to be on the
          // safe side.
        }
      }
    });
  }

  window.__pwCleanupScreenshot = () => {
    for (const cleanupCallback of cleanupCallbacks)
      cleanupCallback();
    delete window.__pwCleanupScreenshot;
  };
}

// Paints an opaque box over every element the mask selectors resolve to.
//
// Upstream reuses the recorder's `Highlight`: a `popover` glass pane with a
// closed shadow root, which also drives the inspector's tooltips. That whole
// class is not ported, so the boxes go into a plain fixed-position container
// instead. Two consequences, both accepted: a page stylesheet with a universal
// selector can reach these nodes, and nothing re-positions a box if the layout
// moves between masking and capture — the capture is the very next protocol
// call, so there is nothing in between to move it.
const kMaskContainerTag = 'x-pw-dart-mask';

function maskElements(partsList, color) {
  unmaskElements();
  const container = document.createElement(kMaskContainerTag);
  container.style.position = 'fixed';
  container.style.left = '0';
  container.style.top = '0';
  container.style.right = '0';
  container.style.bottom = '0';
  container.style.pointerEvents = 'none';
  container.style.zIndex = '2147483647';
  let count = 0;
  for (const parts of partsList) {
    // `strict: false` upstream: a mask selector is allowed to hit many nodes.
    for (const element of queryParts(document, parts)) {
      const box = element.getBoundingClientRect();
      const boxElement = document.createElement('div');
      boxElement.style.position = 'absolute';
      boxElement.style.left = box.x + 'px';
      boxElement.style.top = box.y + 'px';
      boxElement.style.width = box.width + 'px';
      boxElement.style.height = box.height + 'px';
      boxElement.style.backgroundColor = color;
      container.appendChild(boxElement);
      count++;
    }
  }
  document.documentElement.appendChild(container);
  return count;
}

function unmaskElements() {
  for (const container of document.querySelectorAll(kMaskContainerTag))
    container.remove();
}

// ------------------------------------------------------------ expect

// Ports injectedScript.ts#ExpectedTextMatcher. `expected` is upstream's
// ExpectedTextValue: { string, regexSource, regexFlags, matchSubstring,
// normalizeWhiteSpace, ignoreCase }.
function ExpectedTextMatcher(expected) {
  this._normalizeWhiteSpace = expected.normalizeWhiteSpace;
  this._ignoreCase = expected.ignoreCase;
  this._string = expected.matchSubstring ? undefined : this.normalize(expected.string);
  this._substring = expected.matchSubstring ? this.normalize(expected.string) : undefined;
  if (expected.regexSource) {
    const flags = new Set((expected.regexFlags || '').split(''));
    if (expected.ignoreCase === false)
      flags.delete('i');
    if (expected.ignoreCase === true)
      flags.add('i');
    this._regex = new RegExp(expected.regexSource, [...flags].join(''));
  }
}

ExpectedTextMatcher.prototype.matches = function(text) {
  if (!this._regex)
    text = this.normalize(text);
  if (this._string !== undefined)
    return text === this._string;
  if (this._substring !== undefined)
    return text.includes(this._substring);
  if (this._regex)
    return !!this._regex.test(text);
  return false;
};

ExpectedTextMatcher.prototype.matchesClassList = function(classList, partial) {
  if (partial) {
    if (this._regex)
      throw fatalError('Partial matching does not support regular expressions. Please provide a string value.');
    return this._string.split(/\s+/g).filter(Boolean).every(className => classList.contains(className));
  }
  return this.matches(classList.toString());
};

ExpectedTextMatcher.prototype.normalize = function(s) {
  if (!s)
    return s;
  if (this._normalizeWhiteSpace)
    s = normalizeWhiteSpace(s);
  if (this._ignoreCase)
    s = s.toLocaleLowerCase();
  return s;
};

// Ports injectedScript.ts#deepEquals.
function expectDeepEquals(a, b) {
  if (a === b)
    return true;
  if (a && b && typeof a === 'object' && typeof b === 'object') {
    if (a.constructor !== b.constructor)
      return false;
    if (Array.isArray(a)) {
      if (a.length !== b.length)
        return false;
      for (let i = 0; i < a.length; ++i) {
        if (!expectDeepEquals(a[i], b[i]))
          return false;
      }
      return true;
    }
    if (a instanceof RegExp)
      return a.source === b.source && a.flags === b.flags;
    if (a.valueOf !== Object.prototype.valueOf)
      return a.valueOf() === b.valueOf();
    if (a.toString !== Object.prototype.toString)
      return a.toString() === b.toString();
    const keys = Object.keys(a);
    if (keys.length !== Object.keys(b).length)
      return false;
    for (let i = 0; i < keys.length; ++i) {
      if (!b.hasOwnProperty(keys[i]))
        return false;
    }
    for (const key of keys) {
      if (!expectDeepEquals(a[key], b[key]))
        return false;
    }
    return true;
  }
  return false;
}

// Ports injectedScript.ts#_activelyFocused.
function isActivelyFocused(node) {
  const activeElement = node.getRootNode().activeElement;
  return activeElement === node && !!node.ownerDocument && node.ownerDocument.hasFocus();
}

// Ports injectedScript.ts#expectSingleElement. `to.be.in.viewport` is in
// expectOnSelector, which can answer with a promise; `to.match.aria` is not
// here: the Dart side answers it itself.
function expectSingleElement(element, options) {
  const expression = options.expression;

  if (expression === 'to.have.title') {
    const received = document.title;
    return { received, matches: new ExpectedTextMatcher(options.expectedText[0]).matches(received) };
  }
  if (expression === 'to.have.url') {
    const received = document.location.href;
    return { received, matches: new ExpectedTextMatcher(options.expectedText[0]).matches(received) };
  }

  {
    let result;
    if (expression === 'to.have.attribute') {
      const hasAttribute = element.hasAttribute(options.expressionArg);
      result = {
        matches: hasAttribute,
        received: hasAttribute ? 'attribute present' : 'attribute not present',
      };
    } else if (expression === 'to.be.checked') {
      const { checked, indeterminate } = options.expectedValue || {};
      if (indeterminate) {
        if (checked !== undefined && checked !== null)
          throw fatalError('Can\'t assert indeterminate and checked at the same time');
        result = elementState(element, 'indeterminate');
      } else {
        result = elementState(element, checked === false ? 'unchecked' : 'checked');
      }
    } else if (expression === 'to.be.disabled') {
      result = elementState(element, 'disabled');
    } else if (expression === 'to.be.editable') {
      result = elementState(element, 'editable');
    } else if (expression === 'to.be.readonly') {
      result = elementState(element, 'editable');
      result.matches = !result.matches;
    } else if (expression === 'to.be.empty') {
      if (element.nodeName === 'INPUT' || element.nodeName === 'TEXTAREA') {
        const value = element.value;
        result = { matches: !value, received: value ? 'notEmpty' : 'empty' };
      } else {
        const text = element.textContent ? element.textContent.trim() : element.textContent;
        result = { matches: !text, received: text ? 'notEmpty' : 'empty' };
      }
    } else if (expression === 'to.be.enabled') {
      result = elementState(element, 'enabled');
    } else if (expression === 'to.be.focused') {
      const focused = isActivelyFocused(element);
      result = {
        matches: focused,
        received: focused ? 'focused' : 'inactive',
      };
    } else if (expression === 'to.be.hidden') {
      result = elementState(element, 'hidden');
    } else if (expression === 'to.be.visible') {
      result = elementState(element, 'visible');
    } else if (expression === 'to.be.attached') {
      result = { matches: true, received: 'attached' };
    } else if (expression === 'to.be.detached') {
      result = { matches: false, received: 'attached' };
    }

    if (result) {
      if (result.received === 'error:notconnected')
        throw fatalError('Element is not connected');
      return { matches: result.matches, received: result.received };
    }
  }

  if (expression === 'to.have.property') {
    let target = element;
    const properties = options.expressionArg.split('.');
    for (let i = 0; i < properties.length - 1; i++) {
      if (typeof target !== 'object' || !(properties[i] in target))
        return { received: undefined, matches: false };
      target = target[properties[i]];
    }
    const received = target[properties[properties.length - 1]];
    const matches = expectDeepEquals(received, options.expectedValue);
    return { received, matches };
  }

  if (expression === 'to.have.values') {
    element = retarget(element, 'follow-label');
    if (element.nodeName !== 'SELECT' || !element.multiple)
      throw fatalError('Not a select element with a multiple attribute');
    const received = [...element.selectedOptions].map(o => o.value);
    if (received.length !== options.expectedText.length)
      return { received, matches: false };
    return { received, matches: received.map((r, i) => new ExpectedTextMatcher(options.expectedText[i]).matches(r)).every(Boolean) };
  }

  {
    let received;
    if (expression === 'to.have.attribute.value') {
      const value = element.getAttribute(options.expressionArg);
      if (value === null)
        return { received: null, matches: false };
      received = value;
    } else if (['to.have.class', 'to.contain.class'].includes(expression)) {
      if (!options.expectedText)
        throw fatalError('Expected text is not provided for ' + expression);
      return {
        received: element.classList.toString(),
        matches: new ExpectedTextMatcher(options.expectedText[0]).matchesClassList(element.classList, expression === 'to.contain.class'),
      };
    } else if (expression === 'to.have.css') {
      received = window.getComputedStyle(element, options.pseudo ? '::' + options.pseudo : undefined).getPropertyValue(options.expressionArg);
    } else if (expression === 'to.have.id') {
      received = element.id;
    } else if (expression === 'to.have.text') {
      received = options.useInnerText ? element.innerText : elementText(new Map(), element).full;
    } else if (expression === 'to.have.accessible.name') {
      received = getElementAccessibleName(element, false);
    } else if (expression === 'to.have.accessible.description') {
      received = getElementAccessibleDescription(element, false);
    } else if (expression === 'to.have.accessible.error.message') {
      received = getElementAccessibleErrorMessage(element);
    } else if (expression === 'to.have.role') {
      received = getAriaRole(element) || '';
    } else if (expression === 'to.have.value') {
      element = retarget(element, 'follow-label');
      if (element.nodeName !== 'INPUT' && element.nodeName !== 'TEXTAREA' && element.nodeName !== 'SELECT')
        throw fatalError('Not an input element');
      received = element.value;
    }

    if (received !== undefined && options.expectedText) {
      const matcher = new ExpectedTextMatcher(options.expectedText[0]);
      return { received, matches: matcher.matches(received) };
    }
  }

  throw fatalError('Unknown expect matcher: ' + expression);
}

// Ports injectedScript.ts#_matchSequentially.
function expectMatchSequentially(expectedText, received, matchFn) {
  const matchers = expectedText.map(e => new ExpectedTextMatcher(e));
  let mIndex = 0;
  let rIndex = 0;
  while (mIndex < matchers.length && rIndex < received.length) {
    if (matchFn(matchers[mIndex], received[rIndex]))
      ++mIndex;
    ++rIndex;
  }
  return mIndex === matchers.length;
}

// Ports injectedScript.ts#expectArray.
function expectArray(elements, options) {
  const expression = options.expression;
  if (expression === 'to.have.count') {
    const received = elements.length;
    return { received, matches: received === options.expectedNumber };
  }
  if (!options.expectedText)
    throw fatalError('Expected text is not provided for ' + expression);
  if (['to.have.class.array', 'to.contain.class.array'].includes(expression)) {
    const receivedClassLists = elements.map(e => e.classList);
    const received = receivedClassLists.map(String);
    if (receivedClassLists.length !== options.expectedText.length)
      return { received, matches: false };
    const matches = expectMatchSequentially(options.expectedText, receivedClassLists,
        (matcher, r) => matcher.matchesClassList(r, expression === 'to.contain.class.array'));
    return { received, matches };
  }
  if (!['to.contain.text.array', 'to.have.text.array'].includes(expression))
    throw fatalError('Unknown expect matcher: ' + expression);
  const received = elements.map(e => options.useInnerText ? e.innerText : elementText(new Map(), e).full);
  const lengthShouldMatch = expression !== 'to.contain.text.array';
  const matchesLength = received.length === options.expectedText.length || !lengthShouldMatch;
  if (!matchesLength)
    return { received, matches: false };
  const matches = expectMatchSequentially(options.expectedText, received, (matcher, r) => matcher.matches(r));
  return { received, matches };
}

// injectedScript.ts#ariaSnapshotForExpectFailure: the aria snapshot a failed
// expect reports (`matcherResult.ariaSnapshot`), rooted at `element`.
function ariaSnapshotForExpectFailure(element, options) {
  return renderAriaTree(generateAriaTree(element, options), options);
}

// injectedScript.ts#_ariaSnapshotForExpect: none for the matchers about every
// match and for `toMatchAriaSnapshot`; the element's own subtree for the
// containment matcher (`to.have.text`); only the element's line (depth 1)
// for the property matchers; the whole body when the element is hidden or
// the matcher is about the page.
function ariaSnapshotForExpect(element, options) {
  const expression = options.expression;
  if (expression === 'to.have.count' || expression.endsWith('.array') || expression === 'to.match.aria')
    return undefined;
  if (isElementVisible(element) && expression !== 'to.have.title' && expression !== 'to.have.url') {
    const isContainment = expression === 'to.have.text';
    return ariaSnapshotForExpectFailure(element, { mode: 'default', depth: isContainment ? undefined : 1 });
  }
  if (!document.body)
    return undefined;
  return ariaSnapshotForExpectFailure(document.body, { mode: 'default' });
}

// The body of frames.ts#_expectInternal's callOnSelector: resolves `parts`
// (strictly, unless the expression is about every match), logs what it
// resolved to and runs injectedScript.ts#expect. Errors come back as the
// `{error}` envelope of `run`; no match comes back as `{notfound: true}`.
function expectOnSelector(parts, options, root) {
  const isArray = options.expression === 'to.have.count' || options.expression.endsWith('.array');
  let elements;
  try {
    elements = queryParts(root || document, parts);
    if (!isArray && elements.length > 1)
      window.__pwDart.query(parts, true, root);
  } catch (e) {
    if (isInvalidSelectorError(e))
      return { error: 'invalid', message: e.message };
    if (e && e.__pwDetached)
      return { error: 'detached', message: e.message };
    return Object.assign({ error: 'strict', message: e.message }, e.__pwStrict || {});
  }
  if (!elements.length)
    return { notfound: true };
  try {
    const log = isArray
      ? '  locator resolved to ' + elements.length + ' element' + (elements.length === 1 ? '' : 's')
      : '  locator resolved to ' + previewNode(elements[0]);
    const fatal = e => ({ error: 'fatal', message: (e && e.message !== undefined) ? e.message : String(e) });
    const finish = result => {
      // injectedScript.ts#expect: the snapshot only goes with a failed check.
      const ariaSnapshot = result.matches !== options.isNot ? undefined : ariaSnapshotForExpect(elements[0], options);
      return { log, matches: result.matches, hasReceived: result.received !== undefined, received: result.received, ariaSnapshot };
    };
    // injectedScript.ts#expectSingleElement's viewport intersection: the
    // ratio comes from an IntersectionObserver, so the answer is a promise.
    if (!isArray && options.expression === 'to.be.in.viewport') {
      return viewportRatio(elements[0]).then(ratio => finish({
        received: 'viewport ratio ' + ratio,
        matches: ratio > 0 && ratio > (options.expectedNumber ?? 0) - 1e-9,
      })).catch(fatal);
    }
    const result = isArray ? expectArray(elements, options) : expectSingleElement(elements[0], options);
    return finish(result);
  } catch (e) {
    return { error: 'fatal', message: (e && e.message !== undefined) ? e.message : String(e) };
  }
}

// Ports injectedScript.ts#viewportRatio.
function viewportRatio(element) {
  return new Promise(resolve => {
    const observer = new IntersectionObserver(entries => {
      resolve(entries[0].intersectionRatio);
      observer.disconnect();
    });
    observer.observe(element);
    // Firefox doesn't call IntersectionObserver callback unless
    // there are rafs.
    requestAnimationFrame(() => {});
  });
}

window.__pwDart = {
  setupHitTargetInterceptor,
  stopHitTargetInterceptor,
  normalizeWhiteSpace,
  isElementVisible,
  getAriaRole,
  getAriaDisabled,
  getAriaChecked,
  getReadonly,
  accessibleName: (element, includeHidden) => getElementAccessibleName(element, !!includeHidden),

  // The aria tree, rooted at `root` or at the frame's body, as plain JSON:
  // text children are strings, everything else is an aria node.
  ariaTree(root, options) {
    return generateAriaTree(root || ariaSnapshotRoot(), options || {});
  },

  // The same tree rendered as upstream's aria snapshot YAML. `options` takes
  // upstream's `depth` and `boxes`.
  ariaSnapshot(root, options) {
    options = options || {};
    return renderAriaTree(generateAriaTree(root || ariaSnapshotRoot(), options), options);
  },

  // injectedScript.ts#ariaSnapshotJSON: the tree as upstream's
  // `AriaSnapshotJSON`, with the same `depth` and `boxes` options.
  ariaSnapshotJSON(root, options) {
    options = options || {};
    return renderAriaTreeAsJSON(generateAriaTree(root || ariaSnapshotRoot(), options), options);
  },

  // injectedScript.ts#ariaSnapshotJSON in full: `options` takes upstream's
  // `mode` ('ai' or 'default'), `doNotRenderActive`, `depth` and `boxes`, plus
  // the `frameSeq` upstream's injected script was created with, which
  // prefixes the refs of a child frame (`f1e2`). Returns the JSON with the
  // refs and depths of the rendered iframes, which the caller stitches the
  // child frames' snapshots into, and keeps the snapshot for `aria-ref=`.
  ariaSnapshotForFrames(root, options) {
    if (!root || root.nodeType !== 1)
      throw new Error('Can only capture aria snapshot of Element nodes.');
    options = { ...(options || {}) };
    options.refPrefix = options.frameSeq && options.mode === 'ai' ? 'f' + options.frameSeq : '';
    const snapshot = generateAriaSnapshot(root, options);
    const internal = toAriaInternalOptions(options);
    const iframeDepths = {};
    const json = renderAriaTreeAsJSON(snapshot.root, {
      depth: options.depth,
      boxes: internal.renderBoxes,
      renderActive: internal.renderActive,
      renderCursorPointer: internal.renderCursorPointer,
      iframeDepths,
    });
    lastAriaSnapshotForQuery = snapshot;
    return { json, iframeRefs: snapshot.iframeRefs, iframeDepths };
  },

  queryAll(parts, root) {
    return queryParts(root || document, parts);
  },

  // Resolves a selector to a single element, honouring Playwright's strict mode.
  // Returns null when nothing matches; throws when strict and several match.
  query(parts, strict, root) {
    const elements = queryParts(root || document, parts);
    if (!elements.length)
      return null;
    if (strict && elements.length > 1) {
      const error = new Error('strict mode violation: ' + describeSelector(parts) +
          ' resolved to ' + elements.length + ' elements');
      // The Dart side rebuilds the message with the locator spelling.
      // injectedScript.ts#_generateSelectors: each match also gets the
      // selector that names it alone, printed as `aka <locator>`.
      const shown = elements.slice(0, 10);
      error.__pwStrict = {
        count: elements.length,
        previews: shown.map(previewNode),
        selectors: shown.map(e => { try { return generateSelectorSimple(e); } catch (_) { return null; } }),
      };
      throw error;
    }
    return elements[0];
  },

  previewNode,

  // The `<iframe> was expected` check of frameSelectors.ts: null when
  // `element` owns a frame, its preview otherwise.
  previewIfNotFrame(element) {
    if (element && (element.nodeName === 'IFRAME' || element.nodeName === 'FRAME'))
      return null;
    return previewNode(element);
  },

  count(parts, root) {
    return queryParts(root || document, parts).length;
  },

  // The selector generator the recorder records with. `generateSelector`
  // returns the selector string plus the elements it currently matches, which
  // only an in-page caller (the recorder) can use; `generateSelectorSimple`
  // returns just the string and is what the driver calls to name an iframe.
  generateSelector,
  generateSelectorSimple,

  // What the injected recorder needs on top of the generator. Upstream reaches
  // these through `injectedScript.utils`; here the recorder is a separate
  // script and only sees `window.__pwDart`.
  isInsideScope,
  elementText: element => elementText(new Map(), element),

  /// Runs `body`, turning a bad selector into `{error: 'invalid'}` instead of
  /// a raw JS exception, so the Dart side can report it as
  /// InvalidSelectorError rather than retrying until the locator times out.
  guard(body) {
    try {
      return { ok: true, value: body() };
    } catch (e) {
      if (isInvalidSelectorError(e))
        return { error: 'invalid', message: e.message };
      if (e && e.__pwStrict)
        return Object.assign({ error: 'strict', message: e.message }, e.__pwStrict);
      if (e && e.__pwDetached)
        return { error: 'detached', message: e.message };
      throw e;
    }
  },

  retarget,
  elementState,
  // frames.ts#expect's check on the page: see expectOnSelector.
  expectOnSelector,

  // The page-wide snapshot frames.ts#_expectInternal reports when nothing
  // matched the selector.
  ariaSnapshotForExpectFailure() {
    if (document.body)
      return ariaSnapshotForExpectFailure(document.body, { mode: 'default' });
  },
  checkStates,
  clickablePoint,
  fill,
  selectText,
  selectOptions,
  dispatchEvent: dispatchEventOn,
  fatalError,
  hitTargetAt,

  /// Resolves the selector, checks actionability and runs `body(el)`.
  ///
  /// Returns `{error}` instead of throwing so the Dart-side retry loop can
  /// tell "not there yet" apart from a real failure.
  //
  // A resolved element also reports its `preview` and how many elements the
  // selector matched (`count`), for the "locator resolved to" lines of the
  // call log.
  run(parts, strict, states, body, root, options) {
    let elements;
    try {
      elements = queryParts(root || document, parts);
      if (strict && elements.length > 1)
        this.query(parts, strict, root);
    } catch (e) {
      if (isInvalidSelectorError(e))
        return { error: 'invalid', message: e.message };
      if (e && e.__pwDetached)
        return { error: 'detached', message: e.message };
      return Object.assign({ error: 'strict', message: e.message }, e.__pwStrict || {});
    }
    const element = elements[0];
    if (!element)
      return { error: 'notfound' };
    const resolved = { count: elements.length, preview: previewNode(element) };
    // An exception past this point is about the element itself (wrong kind
    // of node, a page function that threw): upstream fails the call at once
    // instead of retrying, and so does the Dart side on `fatal`.
    const fatal = e => Object.assign({ error: 'fatal', message: (e && e.message !== undefined) ? e.message : String(e) }, resolved);
    const finish = rest => {
      try {
        if (rest && rest.length) {
          const missing = checkStates(element, rest, options);
          if (missing)
            return Object.assign({ error: 'state', state: missing }, resolved);
        }
        return Object.assign({ ok: true, value: body(element) }, resolved);
      } catch (e) {
        return fatal(e);
      }
    };
    const stableAt = states ? states.indexOf('stable') : -1;
    if (stableAt < 0)
      return finish(states);
    // The states before `stable` are checked now; stability takes two
    // animation frames, and the ones after it (the hit target) are checked
    // once the element stopped moving.
    try {
      const missing = checkStates(element, states.slice(0, stableAt), options);
      if (missing)
        return Object.assign({ error: 'state', state: missing }, resolved);
    } catch (e) {
      return fatal(e);
    }
    return waitForStableFrames(element).then(missing => {
      if (missing)
        return Object.assign({ error: 'state', state: missing }, resolved);
      return finish(states.slice(stableAt + 1));
    });
  },

  describe: describeSelector,

  prepareForScreenshots,
  cleanupScreenshot() {
    if (window.__pwCleanupScreenshot)
      window.__pwCleanupScreenshot();
  },
  maskElements,
  unmaskElements,
};
})();
''';
