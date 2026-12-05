import 'dart:async';

import 'package:playwright/playwright.dart';
import 'package:playwright/src/abort_signal.dart' show assertionAbortedMessage;
import 'package:playwright/src/locator.dart'
    show expectedURLFor, frameExpect, locatorExpect;
import 'package:test/test.dart' show Matcher, StringDescription, wrapMatcher;

import 'matcher_hint.dart' as hint;
import 'snapshot.dart';
import 'soft_failures.dart';
import 'to_match_aria_snapshot.dart';

/// How long an assertion retries before giving up.
const kDefaultAssertionTimeout = Duration(seconds: 5);

/// Thrown when an assertion never came true within its timeout.
///
/// Carries what was expected and what was last seen, because "expected
/// visible" on its own does not tell you whether the element was hidden,
/// detached, or never there.
class AssertionFailure implements Exception {
  final String description;
  final String expected;
  final String actual;

  AssertionFailure({
    required this.description,
    required this.expected,
    required this.actual,
  });

  @override
  String toString() => 'Expected $description to $expected.\n'
      'Last seen: $actual';
}

/// Roda uma assertion, deixando a falha passar ou guardando-a.
///
/// No modo soft a falha nao interrompe o teste: ela e guardada e o teste
/// termina falhando com todas de uma vez.
Future<void> _report(bool soft, Future<void> Function() run) async {
  if (!soft) return run();
  try {
    await run();
  } on AssertionFailure catch (failure) {
    recordSoftFailure(failure);
  }
}

/// Retrying assertions about a [Locator].
///
/// Reached through [expectLocator].
class LocatorAssertions {
  final Locator _locator;
  final Duration _timeout;
  final bool _isNot;
  final bool _isSoft;

  LocatorAssertions(this._locator,
      {Duration timeout = kDefaultAssertionTimeout,
      bool isNot = false,
      bool isSoft = false})
      : _timeout = timeout,
        _isNot = isNot,
        _isSoft = isSoft;

  /// The negated form: `expectLocator(l).not.toBeVisible()`.
  LocatorAssertions get not => LocatorAssertions(_locator,
      timeout: _timeout, isNot: !_isNot, isSoft: _isSoft);

  /// A forma que nao interrompe o teste: `expectLocator(l).soft.toBeVisible()`.
  ///
  /// A falha e guardada e o teste segue; no fim ele falha com todas as falhas
  /// soft juntas. E o `expect.soft` do upstream — em Dart nao da para pendurar
  /// um membro no `expect` de `package:test`, entao ele vira um getter aqui.
  LocatorAssertions get soft => LocatorAssertions(_locator,
      timeout: _timeout, isNot: _isNot, isSoft: true);

  // ------------------------------------------- matchers de matchers.ts

  /// O `locator._expect` do upstream, com o titulo do passo deste matcher.
  /// [signal] e o `signal` do matcher: abortado, a assertion falha como num
  /// timeout.
  hint.ExpectQuery _query(String matcherName, String expression,
          [Map<String, Object?> options = const {}, AbortSignal? signal]) =>
      (isNot, timeout) => locatorExpect(_locator, expression,
          isNot: isNot,
          timeout: timeout,
          title: hint.matcherTitle(matcherName, isNot: isNot, isSoft: _isSoft),
          signal: signal,
          options: options);

  /// toBeTruthy.ts, para os matchers de estado.
  Future<void> _toBeTruthy(String matcherName, String expected, String arg,
          String expression, Duration? timeout,
          [Map<String, Object?> options = const {}, AbortSignal? signal]) =>
      _report(
          _isSoft,
          () => hint.toBeTruthy(
                isNot: _isNot,
                matcherName: matcherName,
                locator: '$_locator',
                expected: expected,
                arg: arg,
                timeout: timeout ?? _timeout,
                query: _query(matcherName, expression, options, signal),
              ));

  /// toMatchText.ts, para os matchers de um texto.
  Future<void> _toMatchText(String matcherName, String expression,
          Object expected, Duration? timeout,
          {bool? ignoreCase,
          bool? normalizeWhiteSpace,
          bool? matchSubstring,
          AbortSignal? signal,
          Map<String, Object?> options = const {}}) =>
      _report(
          _isSoft,
          () => expected is! Pattern
              ? throw hint.ExpectError(hint.invalidExpectedMessage(
                  isNot: _isNot,
                  matcherName: matcherName,
                  locator: '$_locator',
                  expected: expected))
              : hint.toMatchText(
                  isNot: _isNot,
                  matcherName: matcherName,
                  locator: '$_locator',
                  expected: expected,
                  matchSubstring: matchSubstring ?? false,
                  timeout: timeout ?? _timeout,
                  query: _query(
                      matcherName,
                      expression,
                      {
                        ...options,
                        'expectedText': hint.serializeExpectedTextValues(
                            [expected],
                            ignoreCase: ignoreCase,
                            normalizeWhiteSpace: normalizeWhiteSpace,
                            matchSubstring: matchSubstring),
                      },
                      signal),
                ));

  /// The element is attached and visible; with `visible: false`, the same
  /// as [toBeHidden].
  Future<void> toBeVisible(
      {bool? visible, Duration? timeout, AbortSignal? signal}) {
    final isVisible = visible ?? true;
    return _toBeTruthy(
        'toBeVisible',
        isVisible ? 'visible' : 'hidden',
        isVisible ? '' : '{ visible: false }',
        isVisible ? 'to.be.visible' : 'to.be.hidden',
        timeout,
        const {},
        signal);
  }

  /// The element is absent or not visible.
  Future<void> toBeHidden({Duration? timeout, AbortSignal? signal}) =>
      _toBeTruthy('toBeHidden', 'hidden', '', 'to.be.hidden', timeout, const {},
          signal);

  /// The element exists in the DOM; with `attached: false`, that it does
  /// not.
  Future<void> toBeAttached(
      {bool? attached, Duration? timeout, AbortSignal? signal}) {
    final isAttached = attached ?? true;
    return _toBeTruthy(
        'toBeAttached',
        isAttached ? 'attached' : 'detached',
        isAttached ? '' : '{ attached: false }',
        isAttached ? 'to.be.attached' : 'to.be.detached',
        timeout,
        const {},
        signal);
  }

  /// The element is enabled; with `enabled: false`, disabled.
  Future<void> toBeEnabled(
      {bool? enabled, Duration? timeout, AbortSignal? signal}) {
    final isEnabled = enabled ?? true;
    return _toBeTruthy(
        'toBeEnabled',
        isEnabled ? 'enabled' : 'disabled',
        isEnabled ? '' : '{ enabled: false }',
        isEnabled ? 'to.be.enabled' : 'to.be.disabled',
        timeout,
        const {},
        signal);
  }

  /// The element is disabled.
  Future<void> toBeDisabled({Duration? timeout, AbortSignal? signal}) =>
      _toBeTruthy('toBeDisabled', 'disabled', '', 'to.be.disabled', timeout,
          const {}, signal);

  /// The element is editable; with `editable: false`, read-only.
  Future<void> toBeEditable(
      {bool? editable, Duration? timeout, AbortSignal? signal}) {
    final isEditable = editable ?? true;
    return _toBeTruthy(
        'toBeEditable',
        isEditable ? 'editable' : 'readOnly',
        isEditable ? '' : '{ editable: false }',
        isEditable ? 'to.be.editable' : 'to.be.readonly',
        timeout,
        const {},
        signal);
  }

  /// The checkbox or radio is checked; `checked: false` asks for unchecked
  /// and `indeterminate: true` for the mixed state.
  Future<void> toBeChecked(
      {bool? checked,
      bool? indeterminate,
      Duration? timeout,
      AbortSignal? signal}) {
    final String expected;
    final String arg;
    if (indeterminate == true) {
      expected = 'indeterminate';
      arg = '{ indeterminate: true }';
    } else {
      expected = checked == false ? 'unchecked' : 'checked';
      arg = checked == false ? '{ checked: false }' : '';
    }
    return _toBeTruthy(
        'toBeChecked',
        expected,
        arg,
        'to.be.checked',
        timeout,
        {
          'expectedValue': {
            if (checked != null) 'checked': checked,
            if (indeterminate != null) 'indeterminate': indeterminate,
          },
        },
        signal);
  }

  /// The element is the focused element of its document, while the document
  /// has focus.
  Future<void> toBeFocused({Duration? timeout, AbortSignal? signal}) =>
      _toBeTruthy('toBeFocused', 'focused', '', 'to.be.focused', timeout,
          const {}, signal);

  /// The input has no value, or the element has no text.
  Future<void> toBeEmpty({Duration? timeout, AbortSignal? signal}) =>
      _toBeTruthy(
          'toBeEmpty', 'empty', '', 'to.be.empty', timeout, const {}, signal);

  /// toEqual.ts, para os matchers de um valor estruturado.
  Future<void> _toEqual(String matcherName, String expression, Object? expected,
          Duration? timeout,
          [Map<String, Object?> options = const {}, AbortSignal? signal]) =>
      _report(
          _isSoft,
          () => hint.toEqual(
                isNot: _isNot,
                matcherName: matcherName,
                locator: '$_locator',
                expected: expected,
                timeout: timeout ?? _timeout,
                query: _query(matcherName, expression, options, signal),
              ));

  /// The element's text equals [expected]: a [String] (compared after
  /// whitespace normalization), a [RegExp] (matched against the raw text),
  /// or a list of them, one per element the locator resolves to.
  ///
  /// [useInnerText] reads `innerText` instead of `textContent`; [ignoreCase]
  /// overrides the case sensitivity of every expectation, as upstream's.
  Future<void> toHaveText(Object expected,
      {Duration? timeout,
      bool? useInnerText,
      bool? ignoreCase,
      AbortSignal? signal}) {
    if (expected is List) {
      final items = expected.cast<Pattern>();
      return _toEqual(
          'toHaveText',
          'to.have.text.array',
          items,
          timeout,
          {
            'expectedText': hint.serializeExpectedTextValues(items,
                normalizeWhiteSpace: true, ignoreCase: ignoreCase),
            'useInnerText': useInnerText,
          },
          signal);
    }
    return _toMatchText('toHaveText', 'to.have.text', expected, timeout,
        normalizeWhiteSpace: true,
        ignoreCase: ignoreCase,
        signal: signal,
        options: {'useInnerText': useInnerText});
  }

  /// The element's text contains [expected]: a [String] (after whitespace
  /// normalization), a [RegExp], or a list of them that the elements the
  /// locator resolves to contain in order.
  Future<void> toContainText(Object expected,
      {Duration? timeout,
      bool? useInnerText,
      bool? ignoreCase,
      AbortSignal? signal}) {
    if (expected is List) {
      final items = expected.cast<Pattern>();
      return _toEqual(
          'toContainText',
          'to.contain.text.array',
          items,
          timeout,
          {
            'expectedText': hint.serializeExpectedTextValues(items,
                matchSubstring: true,
                normalizeWhiteSpace: true,
                ignoreCase: ignoreCase),
            'useInnerText': useInnerText,
          },
          signal);
    }
    return _toMatchText('toContainText', 'to.have.text', expected, timeout,
        matchSubstring: true,
        normalizeWhiteSpace: true,
        ignoreCase: ignoreCase,
        signal: signal,
        options: {'useInnerText': useInnerText});
  }

  /// The value of the input (or of the control of a `<label>`) matches
  /// [expected].
  Future<void> toHaveValue(Pattern expected,
          {Duration? timeout, AbortSignal? signal}) =>
      _toMatchText('toHaveValue', 'to.have.value', expected, timeout,
          signal: signal);

  /// The element has the attribute [name]; with a [value], one that matches
  /// it. A null [value] is upstream's `toHaveAttribute(name)`.
  Future<void> toHaveAttribute(String name, Pattern? value,
      {Duration? timeout, bool? ignoreCase, AbortSignal? signal}) {
    if (value == null) {
      return _toBeTruthy('toHaveAttribute', 'have attribute', '',
          'to.have.attribute', timeout, {'expressionArg': name}, signal);
    }
    return _toMatchText(
        'toHaveAttribute', 'to.have.attribute.value', value, timeout,
        ignoreCase: ignoreCase,
        signal: signal,
        options: {'expressionArg': name});
  }

  /// The element's full class attribute matches [expected] (a [String] or a
  /// [RegExp]), or, given a list, the class attribute of each element the
  /// locator resolves to matches its item.
  Future<void> toHaveClass(Object expected,
      {Duration? timeout, AbortSignal? signal}) {
    if (expected is List) {
      final items = expected.cast<Pattern>();
      return _toEqual('toHaveClass', 'to.have.class.array', items, timeout,
          {'expectedText': hint.serializeExpectedTextValues(items)}, signal);
    }
    return _toMatchText('toHaveClass', 'to.have.class', expected, timeout,
        signal: signal);
  }

  /// The element has every class named in [expected] (a [String] of
  /// space-separated classes), or, given a list, each element the locator
  /// resolves to has the classes of its item. Regular expressions are
  /// rejected, as upstream does.
  Future<void> toContainClass(Object expected,
      {Duration? timeout, AbortSignal? signal}) {
    if (expected is List) {
      if (expected.any((e) => e is RegExp)) {
        throw ArgumentError(
            '"expected" argument in toContainClass cannot contain RegExp '
            'values');
      }
      final items = expected.cast<Pattern>();
      return _toEqual(
          'toContainClass',
          'to.contain.class.array',
          items,
          timeout,
          {'expectedText': hint.serializeExpectedTextValues(items)},
          signal);
    }
    if (expected is RegExp) {
      throw ArgumentError(
          '"expected" argument in toContainClass cannot be a RegExp value');
    }
    return _toMatchText('toContainClass', 'to.contain.class', expected, timeout,
        signal: signal);
  }

  /// The locator resolves to exactly [count] elements.
  Future<void> toHaveCount(int count,
          {Duration? timeout, AbortSignal? signal}) =>
      _toEqual('toHaveCount', 'to.have.count', count, timeout,
          {'expectedNumber': count}, signal);

  /// The element's accessibility tree matches the aria snapshot [template].
  ///
  /// ```dart
  /// await expectLocator(page.locator('nav')).toMatchAriaSnapshot('''
  ///   - navigation "Menu":
  ///     - link "Home"
  ///     - link "About"
  /// ''');
  /// ```
  ///
  /// The template is upstream's aria snapshot YAML, and matching follows
  /// upstream: children are *contained* in document order unless the template
  /// says `- /children: equal` or `deep-equal`, a bare role matches any name,
  /// and a name written as `/pattern/` is a regular expression. On failure the
  /// error carries the page's actual snapshot, which is what you paste back
  /// into the template.
  ///
  /// Upstream's `[active]` is rejected rather than ignored: this port does not
  /// compute the focused node, and quietly dropping the attribute would make
  /// the assertion pass on any node.
  ///
  /// [timeout] overrides the one this assertion was created with.
  Future<void> toMatchAriaSnapshot(String template,
          {Duration? timeout, AbortSignal? signal}) =>
      _report(
          _isSoft,
          () => toMatchAriaSnapshotImpl(
                page: _locator.page,
                locator: _locator,
                expected: template,
                isNot: _isNot,
                isSoft: _isSoft,
                timeout: timeout ?? _timeout,
                signal: signal,
              ));

  // ------------------------------------------------------ novos matchers

  /// O valor computado da propriedade CSS [name] (do pseudo-elemento
  /// [pseudo], `before` ou `after`, quando dado).
  ///
  /// E o valor *computado*, como no upstream: quem escreveu `color: red`
  /// compara com `rgb(255, 0, 0)`.
  Future<void> toHaveCSS(String name, Pattern expected,
          {Duration? timeout, String? pseudo, AbortSignal? signal}) =>
      _toMatchText('toHaveCSS', 'to.have.css', expected, timeout,
          signal: signal, options: {'expressionArg': name, 'pseudo': pseudo});

  /// O atributo `id` do elemento.
  Future<void> toHaveId(Pattern expected,
          {Duration? timeout, AbortSignal? signal}) =>
      _toMatchText('toHaveId', 'to.have.id', expected, timeout, signal: signal);

  /// A propriedade JavaScript [name] do elemento vale [expected].
  ///
  /// [name] aceita caminho com pontos (`dataset.estado`), como no upstream. A
  /// comparacao e o `deepEquals` do script injetado do upstream; [expected]
  /// vai ao navegador como um argumento de `evaluate` (um [DateTime] vira
  /// `Date`, o `undefined` de package:playwright vira `undefined`).
  Future<void> toHaveJSProperty(String name, Object? expected,
          {Duration? timeout, AbortSignal? signal}) =>
      _toEqual('toHaveJSProperty', 'to.have.property', expected, timeout,
          {'expressionArg': name, 'expectedValue': expected}, signal);

  /// Os valores selecionados de um `<select multiple>` (ou do controle de um
  /// `<label>`), na ordem do documento, um padrao por valor.
  ///
  /// Como no upstream, qualquer outro elemento falha a assertion na hora com
  /// `Not a select element with a multiple attribute`.
  Future<void> toHaveValues(List<Pattern> expected,
          {Duration? timeout, AbortSignal? signal}) =>
      _report(
          _isSoft,
          () => hint.toEqual(
                isNot: _isNot,
                matcherName: 'toHaveValues',
                locator: '$_locator',
                expected: expected,
                timeout: timeout ?? _timeout,
                query: _query(
                    'toHaveValues',
                    'to.have.values',
                    {
                      'expectedText':
                          hint.serializeExpectedTextValues(expected),
                    },
                    signal),
              ));

  /// O elemento aparece dentro da janela, pelo `IntersectionObserver`, como
  /// no upstream.
  ///
  /// [ratio] e a fracao minima da area do elemento que precisa estar visivel;
  /// sem ele basta qualquer pedaco.
  Future<void> toBeInViewport(
          {double? ratio, Duration? timeout, AbortSignal? signal}) =>
      _toBeTruthy('toBeInViewport', 'in viewport', '', 'to.be.in.viewport',
          timeout, {'expectedNumber': ratio}, signal);

  /// O nome acessivel do elemento (roleUtils.ts), com espacos normalizados.
  Future<void> toHaveAccessibleName(Pattern expected,
          {bool? ignoreCase, Duration? timeout, AbortSignal? signal}) =>
      _toMatchText(
          'toHaveAccessibleName', 'to.have.accessible.name', expected, timeout,
          ignoreCase: ignoreCase, normalizeWhiteSpace: true, signal: signal);

  /// A descricao acessivel do elemento (roleUtils.ts): `aria-describedby`,
  /// depois `aria-description`, depois `title`, com espacos normalizados.
  Future<void> toHaveAccessibleDescription(Pattern expected,
          {bool? ignoreCase, Duration? timeout, AbortSignal? signal}) =>
      _toMatchText('toHaveAccessibleDescription',
          'to.have.accessible.description', expected, timeout,
          ignoreCase: ignoreCase, normalizeWhiteSpace: true, signal: signal);

  /// A mensagem de erro acessivel do elemento (roleUtils.ts): o texto dos
  /// alvos de `aria-errormessage`, so enquanto o elemento esta invalido
  /// (`aria-invalid` ou o proprio `validity`).
  Future<void> toHaveAccessibleErrorMessage(Pattern expected,
          {bool? ignoreCase, Duration? timeout, AbortSignal? signal}) =>
      _toMatchText('toHaveAccessibleErrorMessage',
          'to.have.accessible.error.message', expected, timeout,
          ignoreCase: ignoreCase, normalizeWhiteSpace: true, signal: signal);

  /// The element looks like the reference image at [snapshotPath].
  ///
  /// Takes screenshots until two in a row are the same ([animations]
  /// `disabled` and the caret hidden by default, as upstream),
  /// then compares the stable one with the PNG at [snapshotPath] using the
  /// same comparator and thresholds as [SnapshotAssertions.toMatchSnapshot].
  /// A missing snapshot is written per [updateSnapshots]; on a mismatch the
  /// actual, expected, previous and diff images go to [outputDir].
  Future<void> toHaveScreenshot(String snapshotPath,
          {String animations = 'disabled',
          String caret = 'hide',
          String scale = 'css',
          List<Locator> mask = const [],
          String maskColor = '#FF00FF',
          bool omitBackground = false,
          List<String> stylePath = const [],
          double? threshold,
          int? maxDiffPixels,
          double? maxDiffPixelRatio,
          String outputDir = 'test-results',
          UpdateSnapshots? updateSnapshots,
          Duration? timeout}) =>
      toHaveScreenshotImpl(
        page: _locator.page,
        locator: _locator,
        snapshotPath: snapshotPath,
        isNot: _isNot,
        isSoft: _isSoft,
        timeout: timeout ?? _timeout,
        animations: animations,
        caret: caret,
        scale: scale,
        mask: mask,
        maskColor: maskColor,
        omitBackground: omitBackground,
        stylePath: stylePath,
        threshold: threshold,
        maxDiffPixels: maxDiffPixels,
        maxDiffPixelRatio: maxDiffPixelRatio,
        outputDir: outputDir,
        updateSnapshots: updateSnapshots,
      );

  /// O papel ARIA computado do elemento.
  ///
  /// So aceita String, como no upstream: um papel ARIA sai de uma lista
  /// fechada, e uma expressao regular ali quase sempre e um `toHaveAttribute`
  /// escrito no lugar errado.
  Future<void> toHaveRole(String expected,
          {Duration? timeout, AbortSignal? signal}) =>
      _toMatchText('toHaveRole', 'to.have.role', expected, timeout,
          signal: signal);
}

/// Retrying assertions about a [Page].
class PageAssertions {
  final Page _page;
  final Duration _timeout;
  final bool _isNot;

  final bool _isSoft;

  PageAssertions(this._page,
      {Duration timeout = kDefaultAssertionTimeout,
      bool isNot = false,
      bool isSoft = false})
      : _timeout = timeout,
        _isNot = isNot,
        _isSoft = isSoft;

  PageAssertions get not =>
      PageAssertions(_page, timeout: _timeout, isNot: !_isNot, isSoft: _isSoft);

  /// A forma que registra a falha e deixa o teste continuar.
  PageAssertions get soft =>
      PageAssertions(_page, timeout: _timeout, isNot: _isNot, isSoft: true);

  /// O `frame._expect` do upstream no frame principal, sem seletor, com o
  /// titulo do passo deste matcher.
  hint.ExpectQuery _query(String matcherName, String expression,
          [Map<String, Object?> options = const {}, AbortSignal? signal]) =>
      (isNot, timeout) => frameExpect(_page.mainFrame(), expression,
          isNot: isNot,
          timeout: timeout,
          title: hint.matcherTitle(matcherName, isNot: isNot, isSoft: _isSoft),
          signal: signal,
          options: options);

  /// toMatchText.ts com o receptor `page`.
  Future<void> _toMatchText(String matcherName, String expression,
          Object expected, Duration? timeout,
          {bool? ignoreCase, bool? normalizeWhiteSpace, AbortSignal? signal}) =>
      _report(_isSoft, () async {
        if (expected is! Pattern) {
          throw hint.ExpectError(hint.invalidExpectedMessage(
              isNot: _isNot, matcherName: matcherName, expected: expected));
        }
        return hint.toMatchText(
          isNot: _isNot,
          matcherName: matcherName,
          receiver: 'page',
          expected: expected,
          timeout: timeout ?? _timeout,
          query: _query(
              matcherName,
              expression,
              {
                'expectedText': hint.serializeExpectedTextValues([expected],
                    ignoreCase: ignoreCase,
                    normalizeWhiteSpace: normalizeWhiteSpace),
              },
              signal),
        );
      });

  /// The page title matches [expected], after whitespace normalization.
  Future<void> toHaveTitle(Pattern expected,
          {Duration? timeout, AbortSignal? signal}) =>
      _toMatchText('toHaveTitle', 'to.have.title', expected, timeout,
          normalizeWhiteSpace: true, signal: signal);

  /// The page URL matches [expected]: a glob [String] (resolved against the
  /// context's `baseURL`), a [RegExp], or a `bool Function(Uri)` predicate.
  /// [ignoreCase] compares without case.
  Future<void> toHaveURL(Object expected,
      {Duration? timeout, bool? ignoreCase, AbortSignal? signal}) {
    if (expected is bool Function(Uri)) {
      return _report(
          _isSoft,
          () => _toHaveURLWithPredicate(
              expected, timeout ?? _timeout, ignoreCase, signal));
    }
    return _toMatchText(
        'toHaveURL',
        'to.have.url',
        expected is String ? expectedURLFor(_page, expected) : expected,
        timeout,
        ignoreCase: ignoreCase,
        signal: signal);
  }

  /// toHaveURL.ts#toHaveURLWithPredicate: the predicates run in Dart, on
  /// the URLs `waitForURL` sees.
  Future<void> _toHaveURLWithPredicate(bool Function(Uri) expected,
      Duration timeout, bool? ignoreCase, AbortSignal? signal) async {
    String? lastCheckedURLString;
    try {
      if (signal != null && signal.aborted) throw _Aborted(signal.reason);
      final waiting = _page.mainFrame().waitForURL((Uri url) {
        // The page's own spelling of the URL: Uri.toString() percent-encodes
        // what `URL.href` keeps (a `data:` URL's `<`, for one).
        lastCheckedURLString = _page.url();
        final checked =
            ignoreCase == true ? Uri.parse(url.toString().toLowerCase()) : url;
        return !_isNot == expected(checked);
      }, timeout: timeout);
      await (signal == null
          ? waiting
          : Future.any([
              waiting,
              signal.whenAborted.then<void>((reason) => throw _Aborted(reason)),
            ]));
    } on _Aborted catch (aborted) {
      // toHaveURL.ts: o `waitForURL` abortado vira a mensagem do upstream,
      // sem o recebido.
      throw hint.ExpectError(hint.formatMatcherMessage(
        isNot: _isNot,
        matcherName: 'toHaveURL',
        expectation: 'expected',
        timeout: timeout,
        printedExpected:
            'Expected: predicate to ${!_isNot ? 'succeed' : 'fail'}',
        errorMessage: 'Error: ${assertionAbortedMessage(aborted.reason)}',
      ));
    } catch (_) {
      throw hint.ExpectError(hint.formatMatcherMessage(
        isNot: _isNot,
        matcherName: 'toHaveURL',
        expectation: 'expected',
        timeout: timeout,
        timedOut: true,
        printedExpected:
            'Expected: predicate to ${!_isNot ? 'succeed' : 'fail'}',
        printedReceived:
            'Received: ${hint.printReceived(lastCheckedURLString ?? '')}',
      ));
    }
  }

  /// The page looks like the reference image at [snapshotPath].
  ///
  /// Takes screenshots until two in a row are the same ([animations]
  /// `disabled` and the caret hidden by default, as upstream),
  /// then compares the stable one with the PNG at [snapshotPath] using the
  /// same comparator and thresholds as [SnapshotAssertions.toMatchSnapshot].
  /// A missing snapshot is written per [updateSnapshots]; on a mismatch the
  /// actual, expected, previous and diff images go to [outputDir].
  ///
  /// [fullPage] and [clip] are the page screenshot's.
  Future<void> toHaveScreenshot(String snapshotPath,
          {bool fullPage = false,
          ({double x, double y, double width, double height})? clip,
          String animations = 'disabled',
          String caret = 'hide',
          String scale = 'css',
          List<Locator> mask = const [],
          String maskColor = '#FF00FF',
          bool omitBackground = false,
          List<String> stylePath = const [],
          double? threshold,
          int? maxDiffPixels,
          double? maxDiffPixelRatio,
          String outputDir = 'test-results',
          UpdateSnapshots? updateSnapshots,
          Duration? timeout}) =>
      toHaveScreenshotImpl(
        page: _page,
        locator: null,
        snapshotPath: snapshotPath,
        isNot: _isNot,
        isSoft: _isSoft,
        timeout: timeout ?? _timeout,
        fullPage: fullPage,
        clip: clip,
        animations: animations,
        caret: caret,
        scale: scale,
        mask: mask,
        maskColor: maskColor,
        omitBackground: omitBackground,
        stylePath: stylePath,
        threshold: threshold,
        maxDiffPixels: maxDiffPixels,
        maxDiffPixelRatio: maxDiffPixelRatio,
        outputDir: outputDir,
        updateSnapshots: updateSnapshots,
      );

  /// The page body's accessibility tree matches the aria snapshot [template].
  ///
  /// See [LocatorAssertions.toMatchAriaSnapshot] for the format and the
  /// matching rules. [timeout] overrides the one this assertion was created
  /// with.
  Future<void> toMatchAriaSnapshot(String template,
          {Duration? timeout, AbortSignal? signal}) =>
      _report(
          _isSoft,
          () => toMatchAriaSnapshotImpl(
                page: _page,
                expected: template,
                isNot: _isNot,
                isSoft: _isSoft,
                timeout: timeout ?? _timeout,
                signal: signal,
              ));
}

/// Assertions about an [APIResponse]. These do not retry: a response is
/// already settled by the time you hold one.
class APIResponseAssertions {
  final APIResponse _response;
  final bool _isNot;
  final bool _isSoft;

  APIResponseAssertions(this._response,
      {bool isNot = false, bool isSoft = false})
      : _isNot = isNot,
        _isSoft = isSoft;

  APIResponseAssertions get not =>
      APIResponseAssertions(_response, isNot: !_isNot, isSoft: _isSoft);

  /// A forma que registra a falha e deixa o teste continuar.
  APIResponseAssertions get soft =>
      APIResponseAssertions(_response, isNot: _isNot, isSoft: true);

  /// The status is in the 200-299 range.
  ///
  /// The failure is upstream's (matchers.ts#toBeOK): the request's fetch log
  /// (`→ GET <url>`, `← 404 Not Found` and the headers) and, for a textual
  /// content type, the first 1000 characters of the body.
  Future<void> toBeOK() => _report(_isSoft, () async {
        final ok = _response.ok();
        if (ok != _isNot) return;
        final contentType = _response.headers()['content-type'];
        final isTextEncoding =
            contentType != null && _isTextualMimeType(contentType);
        final response = _response;
        final log = response is APIResponseImpl ? response.fetchLog : null;
        String? text;
        if (isTextEncoding) {
          try {
            text = _response.text();
          } catch (_) {
            text = null;
          }
        }
        final body = text == null || text.isEmpty
            ? ''
            : text.substring(0, text.length < 1000 ? text.length : 1000);
        throw hint.ExpectError(
            hint.formatMatcherMessage(
                  isNot: _isNot,
                  matcherName: 'toBeOK',
                  receiver: 'response',
                  expectation: '',
                  log: log,
                ) +
                (isTextEncoding ? '\nResponse text:\n$body' : ''),
            log: log);
      });

  /// mimeType.ts#isTextualMimeType.
  static bool _isTextualMimeType(String mimeType) => RegExp(
          r'^(text\/.*?|application\/(json|(x-)?javascript|xml.*?|ecmascript|graphql|x-www-form-urlencoded)|image\/svg(\+xml)?|application\/.*?(\+json|\+xml))(;\s*charset=.*)?$')
      .hasMatch(mimeType);
}

/// Assertions about a locator: `await expectLocator(l).toBeVisible()`.
LocatorAssertions expectLocator(Locator locator,
        {Duration timeout = kDefaultAssertionTimeout}) =>
    LocatorAssertions(locator, timeout: timeout);

/// Assertions about a page: `await expectPage(p).toHaveTitle('Home')`.
PageAssertions expectPage(Page page,
        {Duration timeout = kDefaultAssertionTimeout}) =>
    PageAssertions(page, timeout: timeout);

/// Assertions about an API response.
APIResponseAssertions expectResponse(APIResponse response) =>
    APIResponseAssertions(response);

/// Os intervalos entre tentativas de [expectPoll], em milissegundos.
///
/// Sao os do upstream: rapido no comeco, porque a maioria das condicoes fica
/// pronta quase de imediato, e o ultimo valor se repete ate o prazo acabar.
const kDefaultPollIntervals = [
  Duration(milliseconds: 100),
  Duration(milliseconds: 250),
  Duration(milliseconds: 500),
  Duration(seconds: 1),
];

/// Repete [actual] ate que [matcher] aceite o valor, ou ate o prazo acabar.
///
/// E o `expect.poll` do upstream. Serve para o que nao e um locator e mesmo
/// assim leva tempo para ficar pronto — uma API que ainda esta processando, um
/// arquivo que o app vai escrever, um contador que sobe:
///
/// ```dart
/// await expectPoll(
///   () async => (await t.context.request.get('/api/jobs/7')).status(),
///   equals(200),
/// );
/// ```
///
/// [matcher] e um `Matcher` de `package:test`, ou um valor simples (que vira
/// `equals`). Com [soft] a falha e guardada e o teste segue, falhando no fim.
Future<void> expectPoll<T>(
  FutureOr<T> Function() actual,
  Object? matcher, {
  Duration timeout = kDefaultAssertionTimeout,
  List<Duration> intervals = kDefaultPollIntervals,
  String? reason,
  bool soft = false,
}) {
  final Matcher wrapped = wrapMatcher(matcher);
  return _report(soft, () async {
    final deadline = DateTime.now().add(timeout);
    var attempt = 0;
    var last = '(never evaluated)';
    while (true) {
      try {
        final value = await actual();
        if (wrapped.matches(value, <Object?, Object?>{})) return;
        last = StringDescription().addDescriptionOf(value).toString();
      } catch (error) {
        // Uma funcao que ainda explode e uma condicao que ainda nao valeu: o
        // motivo entra na mensagem final e a proxima tentativa acontece.
        last = 'error: $error';
      }
      if (!DateTime.now().isBefore(deadline)) {
        throw AssertionFailure(
          description: reason ?? 'polled value',
          expected: StringDescription().addDescriptionOf(wrapped).toString(),
          actual: last,
        );
      }
      final interval = intervals.isEmpty
          ? const Duration(milliseconds: 100)
          : intervals[
              attempt < intervals.length ? attempt : intervals.length - 1];
      attempt++;
      await Future<void>.delayed(interval);
    }
  });
}

/// O `AbortError` do `waitForURL` do upstream: o signal do matcher foi
/// abortado com [reason].
class _Aborted implements Exception {
  final Object? reason;
  const _Aborted(this.reason);
}
