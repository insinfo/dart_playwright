// Porte de packages/playwright/src/matchers/toMatchAriaSnapshot.ts do
// upstream, com o lado servidor do `_expect('to.match.aria')`
// (frames.ts#expect e #_expectInternal) para esta expressao.
//
// O upstream analisa o template e casa a arvore dentro da pagina; aqui o
// template e analisado e casado em Dart (package:playwright_core
// aria_template.dart), sobre a arvore que `accessibilitySnapshot` traz, e o
// `received.raw` e o `ariaSnapshot()` do mesmo alvo. O resto segue o
// upstream: o template e "desindentado" (`unshift`), um erro de analise falha
// na hora com `Error: ...`, ha uma verificacao avulsa que ignora o prazo e
// depois tentativas com o recuo de frames.ts#retryWithProgressAndBackoff, e
// a mensagem sai de formatMatcherMessage com o diff entre o template e o que
// a pagina mostrou.
//
// A geracao de baseline do upstream (template vazio com `updateSnapshots`, o
// `expect.toMatchAriaSnapshot.children` da configuracao e os templates em
// arquivo) nao e portada: este matcher so recebe o template como string.
import 'dart:async';

import 'package:playwright/playwright.dart';
import 'package:playwright/src/abort_signal.dart'
    show abortReasonText, assertionAbortedMessage;
import 'package:playwright/src/call_log.dart' show compressCallLog;
import 'package:playwright/src/page.dart' show performLocatorHandlersCheckpoint;

import 'matcher_hint.dart'
    show
        ExpectError,
        MatcherResult,
        formatMatcherMessage,
        matcherTitle,
        printDiffOrStringify,
        printExpected;

/// toMatchAriaSnapshot.ts#toMatchAriaSnapshot, para uma [page] ou, com
/// [locator], para um locator dela. Lanca [ExpectError] quando falha.
Future<void> toMatchAriaSnapshotImpl({
  required Page page,
  Locator? locator,
  required String expected,
  required bool isNot,
  required bool isSoft,
  required Duration timeout,
  AbortSignal? signal,
}) async {
  const matcherName = 'toMatchAriaSnapshot';
  expected = _unshift(expected);

  final result = await _expectAria(
    page: page,
    locator: locator,
    expected: expected,
    isNot: isNot,
    timeout: timeout,
    title: matcherTitle(matcherName, isNot: isNot, isSoft: isSoft),
    signal: signal,
  );
  final errorMessage = result.errorMessage;
  final pass = errorMessage != null ? isNot : result.matches;
  if (pass != isNot) return;

  final raw = result.received;
  String? printedExpected;
  String? printedReceived;
  String? printedDiff;
  if (errorMessage != null) {
    printedExpected =
        'Expected: ${isNot ? 'not ' : ''}${printExpected(expected)}';
  } else if (pass) {
    final received = raw ?? '';
    printedExpected = 'Expected: not ${printExpected(expected)}';
    printedReceived = 'Received: '
        '${_printReceivedStringContainExpectedSubstring(received, received.indexOf(expected), expected.length)}';
  } else if (raw == null) {
    // Nada foi recebido: o `undefined` do upstream.
    printedExpected = 'Expected: ${printExpected(expected)}';
    printedReceived = 'Received: undefined';
  } else {
    printedDiff = printDiffOrStringify(expected, raw, 'Expected', 'Received');
  }
  final message = formatMatcherMessage(
    isNot: isNot,
    matcherName: matcherName,
    expectation: 'expected',
    locator: locator?.toString(),
    timeout: timeout,
    timedOut: result.timedOut,
    printedExpected: printedExpected,
    printedReceived: printedReceived,
    printedDiff: printedDiff,
    errorMessage: errorMessage,
    log: result.log,
  );
  // toMatchAriaSnapshot.ts: sem `ariaSnapshot` no resultado, o diff ja e o
  // snapshot.
  throw ExpectError(message,
      log: result.log,
      matcherResult: MatcherResult(
        name: matcherName,
        expected: expected,
        actual: raw,
        message: message,
        pass: pass,
        log: result.log,
        timeout: result.timedOut ? timeout : null,
      ));
}

/// toMatchAriaSnapshot.ts#unshift: tira a indentacao comum das linhas e as
/// linhas em branco.
String _unshift(String snapshot) {
  final lines = snapshot.split('\n');
  var whitespacePrefixLength = 100;
  for (final line in lines) {
    if (line.trim().isEmpty) continue;
    final match = RegExp(r'^(\s*)').firstMatch(line)!;
    if (match.group(1)!.length < whitespacePrefixLength) {
      whitespacePrefixLength = match.group(1)!.length;
    }
  }
  return lines
      .where((line) => line.trim().isNotEmpty)
      .map((line) => line.length > whitespacePrefixLength
          ? line.substring(whitespacePrefixLength)
          : '')
      .join('\n');
}

String _printSubstring(String value) =>
    value.replaceAllMapped(RegExp(r'["\\]'), (m) => '\\${m.group(0)}');

/// O `String.prototype.slice` do JavaScript.
String _jsSlice(String s, int start, [int? end]) {
  int clamp(int i) {
    if (i < 0) i += s.length;
    if (i < 0) return 0;
    if (i > s.length) return s.length;
    return i;
  }

  final from = clamp(start);
  final to = end == null ? s.length : clamp(end);
  return from < to ? s.substring(from, to) : '';
}

/// matcherHint.ts#printReceivedStringContainExpectedSubstring, sem as cores
/// (a parte invertida so muda a cor).
String _printReceivedStringContainExpectedSubstring(
        String received, int start, int length) =>
    '"${_printSubstring(_jsSlice(received, 0, start))}'
    '${_printSubstring(_jsSlice(received, start, start + length))}'
    '${_printSubstring(_jsSlice(received, start + length))}"';

/// O que o `_expect('to.match.aria')` do upstream devolve ao matcher.
class _AriaExpectResult {
  /// Se o template casou, antes do `isNot`.
  final bool matches;

  /// O `received.raw` da ultima verificacao que nao deu o resultado pedido.
  final String? received;
  final List<String> log;
  final bool timedOut;
  final String? errorMessage;

  _AriaExpectResult(this.matches,
      {this.received,
      this.log = const [],
      this.timedOut = false,
      this.errorMessage});
}

/// O prazo acabou, ou o signal foi abortado com [reason]: o `progress` do
/// upstream rejeitando.
class _Stopped implements Exception {
  final bool aborted;
  final Object? reason;
  const _Stopped({this.aborted = false, this.reason});
}

/// Um erro que encerra a espera na hora (o `isNonRetriableError` e o erro de
/// JavaScript no evaluate do upstream).
class _Fatal implements Exception {
  final String message;
  const _Fatal(this.message);
}

/// frames.ts#expect, com `expression: 'to.match.aria'`.
Future<_AriaExpectResult> _expectAria({
  required Page page,
  required Locator? locator,
  required String expected,
  required bool isNot,
  required Duration timeout,
  required String title,
  AbortSignal? signal,
}) async {
  // client frame.ts#_expect: um signal ja abortado falha antes de tocar a
  // pagina, sem call log.
  if (signal != null && signal.aborted) {
    return _AriaExpectResult(isNot,
        errorMessage: 'Error: ${assertionAbortedMessage(signal.reason)}');
  }
  final log = <String>[];
  final noTimeout = timeout <= Duration.zero;
  // frameDispatcher.ts: o titulo do passo abre o call log.
  log.add('$title${locator == null ? '' : ' $locator'}'
      '${noTimeout ? '' : ' with timeout ${timeout.inMilliseconds}ms'}');

  // O template e analisado antes de tudo; um erro nele falha na hora.
  final AriaTemplateNode template;
  try {
    template = parseAriaTemplate(expected);
  } on AriaTemplateParseException catch (error) {
    return _AriaExpectResult(isNot,
        log: compressCallLog(log), errorMessage: 'Error: ${error.message}');
  }

  final deadline = noTimeout ? null : DateTime.now().add(timeout);
  String? lastReceived;
  var lastIsSet = false;
  String? lastErrorMessage;

  Future<T> race<T>(Future<T> future) {
    if (signal != null && signal.aborted) {
      future.ignore();
      throw _Stopped(aborted: true, reason: signal.reason);
    }
    if (deadline == null && signal == null) return future;
    final left = deadline?.difference(DateTime.now());
    return Future.any([
      future,
      if (left != null)
        Future<T>.delayed(left.isNegative ? Duration.zero : left,
            () => throw const _Stopped()),
      if (signal != null)
        signal.whenAborted
            .then<T>((reason) => throw _Stopped(aborted: true, reason: reason)),
    ]);
  }

  // frames.ts#_expectInternal: uma verificacao.
  Future<bool> check() async {
    final AccessibilitySnapshot tree;
    if (locator != null) {
      final resolved = await locator.evaluateAll(
          '(els) => [els.length, els.length ? window.__pwDart.previewNode(els[0]) : ""]');
      final count = (resolved as List)[0] as num;
      if (count == 0) {
        // Sem elemento nao ha `received`: o upstream nao loga
        // `unexpected value "undefined"` e reporta "element(s) not found".
        lastIsSet = true;
        lastReceived = null;
        lastErrorMessage = 'element(s) not found';
        return isNot;
      }
      try {
        tree = await locator.accessibilitySnapshot();
      } on StrictModeViolation catch (error) {
        // Mais de um elemento: o `callOnSelector` estrito do upstream falha
        // dentro da pagina, um erro que nao se tenta de novo. A mensagem vai
        // sem o call log da chamada interna; o desta assertion vem no fim.
        final cut = error.message.indexOf('\nCall log:');
        throw _Fatal(
            cut == -1 ? error.message : error.message.substring(0, cut));
      }
      log.add('  locator resolved to ${resolved[1]}');
    } else {
      tree = await page.accessibilitySnapshot();
    }
    final matches = ariaTemplateMatches(tree.root, template);
    if (matches == isNot) {
      final raw = locator != null
          ? await locator.ariaSnapshot()
          : await page.ariaSnapshot();
      lastIsSet = true;
      lastReceived = raw;
      lastErrorMessage = null;
      log.add('  unexpected value "$raw"');
    }
    return matches;
  }

  bool isClosed(Object error) =>
      error is PlaywrightException &&
      (error.message == 'Target crashed' ||
          error.message == 'Target page, context or browser has been closed');

  _AriaExpectResult failure({bool timedOut = false, String? errorMessage}) {
    final custom = errorMessage ?? (lastIsSet ? lastErrorMessage : null);
    return _AriaExpectResult(isNot,
        received: lastIsSet ? lastReceived : null,
        log: compressCallLog(log),
        timedOut: timedOut,
        errorMessage: custom == null ? null : 'Error: $custom');
  }

  _AriaExpectResult? onError(Object error) {
    if (error is _Stopped) {
      // progress.ts#abort: o motivo vai para o call log, e a falha e a de um
      // timeout sem o prazo.
      if (error.aborted) {
        log.add('operation was aborted: ${abortReasonText(error.reason)}');
      }
      return failure(timedOut: !error.aborted);
    }
    if (error is _Fatal) {
      return failure(
          errorMessage: error.message.startsWith('Error: ')
              ? error.message.substring('Error: '.length)
              : error.message);
    }
    if (isClosed(error)) {
      log.add((error as PlaywrightException).message);
      return failure();
    }
    // Qualquer outro erro (a pagina navegando no meio da verificacao) e
    // tentado de novo.
    return null;
  }

  // Passos 1 e 2: o checkpoint dos locator handlers e a verificacao avulsa,
  // que nao respeita o prazo (`timeout: 1` ainda olha a pagina uma vez).
  try {
    if (locator != null) log.add('waiting for $locator');
    await race(performLocatorHandlersCheckpoint(page));
    if (await check() != isNot) return _AriaExpectResult(!isNot);
  } catch (error) {
    final result = onError(error);
    if (result != null) return result;
  }

  // Passo 3: frames.ts#retryWithProgressAndBackoff.
  final backoff = [20, 50, 100, 100, 500];
  if (!noTimeout) {
    while (backoff.isNotEmpty && backoff.last > timeout.inMilliseconds / 5) {
      backoff.removeLast();
    }
  }
  final delays = [0, ...backoff];
  var attempt = 0;
  while (true) {
    final delay = delays[attempt < delays.length ? attempt : delays.length - 1];
    attempt++;
    try {
      if (deadline != null && !DateTime.now().isBefore(deadline)) {
        throw const _Stopped();
      }
      if (delay > 0) {
        await race(Future<void>.delayed(Duration(milliseconds: delay)));
      }
      final matches = await race(() async {
        await performLocatorHandlersCheckpoint(page);
        return check();
      }());
      if (matches != isNot) return _AriaExpectResult(!isNot);
    } catch (error) {
      final result = onError(error);
      if (result != null) return result;
    }
  }
}
