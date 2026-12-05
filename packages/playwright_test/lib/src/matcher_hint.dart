// Porte de packages/playwright/src/matchers/matcherHint.ts, toBeTruthy.ts,
// toMatchText.ts e toEqual.ts do upstream, com a parte de
// jest-matcher-utils e jest-diff que eles usam (printExpected,
// printReceived, printDiffOrStringify), sem as cores: o upstream as tira com
// `stripAnsi` antes de comparar, e aqui elas nunca entram.
//
// As mensagens saem no formato do upstream:
//
//   expect(locator).toBeChecked() failed
//
//   Locator:  locator('input')
//   Expected: checked
//   Received: unchecked
//   Timeout:  1000ms
//
//   Call log:
//     - Expect "toBeChecked" locator('input') with timeout 1000ms
//     ...
import 'package:playwright/playwright.dart' show undefined;
import 'package:playwright/src/locator.dart'
    show ExpectResult, renderExpectValue;

import 'assertions.dart' show AssertionFailure;

/// Uma assertion que nao valeu, com a mensagem do upstream (o `ExpectError`
/// de matcherHint.ts).
class ExpectError extends AssertionFailure {
  /// A mensagem inteira, como o upstream a imprime.
  final String message;

  /// O call log da verificacao, quando houve uma no navegador.
  final List<String>? log;

  /// O `matcherResult` do upstream: o nome do matcher, o esperado, o
  /// recebido, o prazo e o aria snapshot do que a verificacao olhou.
  final MatcherResult matcherResult;

  ExpectError(this.message, {this.log, MatcherResult? matcherResult})
      : matcherResult = matcherResult ??
            MatcherResult(name: '', message: message, pass: false, log: log),
        super(description: 'expect', expected: '', actual: '');

  @override
  String toString() => message;
}

/// matcherHint.ts#MatcherResultProperty: o `error.matcherResult` de uma
/// assertion que falhou.
class MatcherResult {
  /// O nome do matcher (`toHaveText`).
  final String name;

  /// O que o matcher esperava.
  final Object? expected;

  /// O ultimo valor recebido; `undefined` quando a pagina nao mandou nenhum
  /// (o elemento nunca apareceu, por exemplo).
  final Object? actual;

  /// A mensagem inteira, a mesma do erro.
  final String message;

  /// Se a condicao valeu: `true` numa assertion `.not` que falhou.
  final bool pass;

  /// O call log, comprimido e com os marcadores.
  final List<String>? log;

  /// O prazo, so quando ele estourou.
  final Duration? timeout;

  /// O aria snapshot do elemento (ou da pagina, quando ele estava escondido
  /// ou nao existia), para o relatorio mostrar o que a assertion viu. Nao ha
  /// para os matchers de varios elementos nem para `toMatchAriaSnapshot`.
  final String? ariaSnapshot;

  /// O arquivo do diff, nos matchers de snapshot (toMatchSnapshot.ts).
  final String? diff;

  /// Os arquivos anexados a falha, nos matchers de snapshot, como o
  /// `MatcherAttachment` do upstream: `name`, `contentType` e `path`.
  final List<Map<String, String>>? attachments;

  const MatcherResult({
    required this.name,
    this.expected,
    this.actual = undefined,
    required this.message,
    required this.pass,
    this.log,
    this.timeout,
    this.ariaSnapshot,
    this.diff,
    this.attachments,
  });

  /// Os campos como o objeto do upstream: os que la seriam `undefined` ficam
  /// de fora, e o prazo vai em milissegundos.
  Map<String, Object?> toMap() => {
        'name': name,
        if (!identical(expected, undefined)) 'expected': expected,
        if (!identical(actual, undefined)) 'actual': actual,
        'message': message,
        'pass': pass,
        if (log != null) 'log': log,
        if (timeout != null) 'timeout': timeout!.inMilliseconds,
        if (ariaSnapshot != null) 'ariaSnapshot': ariaSnapshot,
        if (diff != null) 'diff': diff,
        if (attachments != null) 'attachments': attachments,
      };

  /// O resultado de uma verificacao no navegador ([result]), como os
  /// matchers do upstream o montam.
  factory MatcherResult.fromExpect(String name, Object? expected,
          ExpectResult result, String message, Duration timeout) =>
      MatcherResult(
        name: name,
        expected: expected,
        actual: result.hasReceived ? result.received : undefined,
        message: message,
        pass: result.matches,
        log: result.log,
        timeout: result.timedOut ? timeout : null,
        ariaSnapshot: result.ariaSnapshot,
      );
}

/// O `query` dos matchers do upstream: roda o `_expect` com o `isNot` e o
/// prazo do matcher.
typedef ExpectQuery = Future<ExpectResult> Function(
    bool isNot, Duration timeout);

bool _truthy(String? s) => s != null && s.isNotEmpty;

/// matcherHint.ts#formatMatcherMessage.
String formatMatcherMessage({
  bool isNot = false,
  String? promise,
  String? receiver,
  required String matcherName,
  required String expectation,
  String? locator,
  String? printedExpected,
  String? printedReceived,
  String? printedDiff,
  bool timedOut = false,
  Duration? timeout,
  String? errorMessage,
  List<String>? log,
}) {
  final effectiveReceiver = receiver ?? (locator != null ? 'locator' : 'page');
  final buffer = StringBuffer('expect($effectiveReceiver)'
      '${_truthy(promise) ? '.$promise' : ''}${isNot ? '.not' : ''}.'
      '$matcherName($expectation) failed\n\n');

  // Sometimes diff is actually expected + received. Turn it into two lines to
  // simplify alignment logic.
  final diffLines = printedDiff?.split('\n');
  if (diffLines != null && diffLines.length == 2) {
    printedExpected = diffLines[0];
    printedReceived = diffLines[1];
    printedDiff = null;
  }

  final align = !_truthy(errorMessage) &&
      (printedExpected?.startsWith('Expected:') ?? false) &&
      (!_truthy(printedReceived) || printedReceived!.startsWith('Received:'));
  if (locator != null) buffer.write('Locator: ${align ? ' ' : ''}$locator\n');
  if (_truthy(printedExpected)) buffer.write('$printedExpected\n');
  if (_truthy(printedReceived)) buffer.write('$printedReceived\n');
  if (timedOut && timeout != null && timeout > Duration.zero) {
    buffer.write('Timeout: ${align ? ' ' : ''}${timeout.inMilliseconds}ms\n');
  }
  if (_truthy(printedDiff)) buffer.write('$printedDiff\n');
  if (_truthy(errorMessage)) {
    buffer.write(errorMessage);
    if (!errorMessage!.endsWith('\n')) buffer.write('\n');
  }
  buffer.write(callLogText(log));
  return buffer.toString();
}

/// matcherHint.ts#callLogText.
String callLogText(List<String>? log) {
  if (log == null || !log.any((line) => line.isNotEmpty)) return '';
  return '\nCall log:\n${log.join('\n')}\n';
}

/// O titulo do passo de um matcher (expect.ts#callMatcherAsStep), que abre o
/// call log: `Expect "not toBeChecked"`.
String matcherTitle(String matcherName,
    {bool isNot = false, bool isSoft = false}) {
  final title = '${isSoft ? 'soft ' : ''}${isNot ? 'not ' : ''}$matcherName';
  return 'Expect "${title.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
}

/// toBeTruthy.ts: os matchers de estado (`toBeChecked`, `toBeVisible`...).
Future<void> toBeTruthy({
  required bool isNot,
  required String matcherName,
  required String locator,
  required String expected,
  required String arg,
  required Duration timeout,
  required ExpectQuery query,
}) async {
  final result = await query(isNot, timeout);
  final pass = result.matches;
  if (pass == !isNot) return;

  final String printedExpected;
  final String printedReceived;
  final hasError = _truthy(result.errorMessage);
  if (pass) {
    printedExpected = 'Expected: not $expected';
    printedReceived = hasError ? '' : 'Received: $expected';
  } else {
    printedExpected = 'Expected: $expected';
    printedReceived = hasError
        ? ''
        : 'Received: '
            '${renderExpectValue(result.received, hasReceived: result.hasReceived)}';
  }
  final message = formatMatcherMessage(
    isNot: isNot,
    matcherName: matcherName,
    expectation: arg,
    locator: locator,
    timeout: timeout,
    timedOut: result.timedOut,
    printedExpected: printedExpected,
    printedReceived: printedReceived,
    errorMessage: result.errorMessage,
    log: result.log,
  );
  throw ExpectError(message,
      log: result.log,
      matcherResult: MatcherResult.fromExpect(
          matcherName, expected, result, message, timeout));
}

/// toMatchText.ts: os matchers de um texto (`toHaveValue`,
/// `toHaveAccessibleName`...).
Future<void> toMatchText({
  required bool isNot,
  required String matcherName,
  String? locator,
  String? receiver,
  required Pattern expected,
  bool matchSubstring = false,
  required Duration timeout,
  required ExpectQuery query,
}) async {
  final result = await query(isNot, timeout);
  final pass = result.matches;
  if (pass == !isNot) return;

  final isString = expected is! RegExp;
  final expectedSuffix =
      isString ? (matchSubstring ? ' substring' : '') : ' pattern';
  final receivedSuffix =
      isString ? (matchSubstring ? ' string' : '') : ' string';
  final receivedValue = result.received;
  final receivedString =
      receivedValue is String && receivedValue.isNotEmpty ? receivedValue : '';
  final hasError = _truthy(result.errorMessage);
  String? printedExpected;
  String? printedReceived;
  String? printedDiff;
  if (pass) {
    printedExpected = 'Expected$expectedSuffix: not ${printExpected(expected)}';
    if (!hasError) {
      final String formattedReceived;
      if (isString) {
        final text = expected.toString();
        formattedReceived = _printReceivedStringContainExpectedSubstring(
            receivedString, receivedString.indexOf(text), text.length);
      } else {
        final match = expected.firstMatch(receivedString);
        formattedReceived = match == null
            ? printReceived(receivedString)
            : _printReceivedStringContainExpectedSubstring(
                receivedString, match.start, match.end - match.start);
      }
      printedReceived = 'Received$receivedSuffix: $formattedReceived';
    }
  } else {
    if (hasError) {
      printedExpected = 'Expected$expectedSuffix: ${printExpected(expected)}';
    } else {
      printedDiff = printDiffOrStringify(expected, receivedString,
          'Expected$expectedSuffix', 'Received$receivedSuffix');
    }
  }
  final message = formatMatcherMessage(
    isNot: isNot,
    matcherName: matcherName,
    expectation: 'expected',
    locator: locator,
    receiver: receiver,
    timeout: timeout,
    timedOut: result.timedOut,
    printedExpected: printedExpected,
    printedReceived: printedReceived,
    printedDiff: printedDiff,
    errorMessage: result.errorMessage,
    log: result.log,
  );
  throw ExpectError(message,
      log: result.log,
      matcherResult: MatcherResult.fromExpect(
          matcherName, expected, result, message, timeout));
}

/// toEqual.ts: os matchers de um valor estruturado (`toHaveValues`, os
/// `toHaveText` de lista...).
Future<void> toEqual({
  required bool isNot,
  required String matcherName,
  required String locator,
  required Object? expected,
  required Duration timeout,
  required ExpectQuery query,
}) async {
  final result = await query(isNot, timeout);
  final pass = result.matches;
  if (pass == !isNot) return;

  final receivedValue = result.hasReceived ? result.received : _undefined;
  final hasError = _truthy(result.errorMessage);
  String? printedExpected;
  String? printedReceived;
  String? printedDiff;
  if (pass) {
    printedExpected = 'Expected: not ${printExpected(expected)}';
    printedReceived =
        hasError ? '' : 'Received: ${printReceived(receivedValue)}';
  } else if (hasError) {
    printedExpected = 'Expected: ${printExpected(expected)}';
  } else if (expected is List && receivedValue is List) {
    final normalizedExpected = [
      for (var index = 0; index < expected.length; index++)
        _normalizeExpectedItem(expected[index],
            index < receivedValue.length ? receivedValue[index] : _undefined),
    ];
    printedDiff = printDiffOrStringify(
        normalizedExpected, receivedValue, 'Expected', 'Received');
  } else {
    printedDiff =
        printDiffOrStringify(expected, receivedValue, 'Expected', 'Received');
  }
  final message = formatMatcherMessage(
    isNot: isNot,
    matcherName: matcherName,
    expectation: 'expected',
    locator: locator,
    timeout: timeout,
    timedOut: result.timedOut,
    printedExpected: printedExpected,
    printedReceived: printedReceived,
    printedDiff: printedDiff,
    errorMessage: result.errorMessage,
    log: result.log,
  );
  throw ExpectError(message,
      log: result.log,
      matcherResult: MatcherResult.fromExpect(
          matcherName, expected, result, message, timeout));
}

/// toEqual.ts: a regular expression that matches its received item prints
/// as that item, so the diff only shows the items that differ.
Object? _normalizeExpectedItem(Object? expected, Object? received) {
  if (expected is RegExp) {
    final text = identical(received, _undefined) ? 'undefined' : '$received';
    return expected.hasMatch(text) ? received : expected;
  }
  return expected;
}

/// utils' serializeExpectedTextValues: the `expectedText` of an `_expect`.
List<Map<String, Object?>> serializeExpectedTextValues(List<Pattern> items,
    {bool? matchSubstring, bool? ignoreCase, bool? normalizeWhiteSpace}) {
  return [
    for (final item in items)
      {
        if (item is! RegExp) 'string': item.toString(),
        if (item is RegExp) 'regexSource': item.pattern,
        if (item is RegExp) 'regexFlags': regExpFlags(item),
        if (matchSubstring != null) 'matchSubstring': matchSubstring,
        if (ignoreCase != null) 'ignoreCase': ignoreCase,
        if (normalizeWhiteSpace != null)
          'normalizeWhiteSpace': normalizeWhiteSpace,
      }
  ];
}

/// The JavaScript flags of a Dart [RegExp].
String regExpFlags(RegExp regExp) => [
      if (!regExp.isCaseSensitive) 'i',
      if (regExp.isMultiLine) 'm',
      if (regExp.isDotAll) 's',
      if (regExp.isUnicode) 'u',
    ].join();

// ------------------------------------------------- jest-matcher-utils

/// The `undefined` of JavaScript, which `null` cannot stand for here:
/// pretty-format prints the two differently. It is package:playwright's, so
/// an expectation written with it (`toHaveJSProperty('foo', undefined)`)
/// prints the same way.
const Object _undefined = undefined;

/// jest-matcher-utils#printExpected, without the color.
String printExpected(Object? value) => _replaceTrailingSpaces(stringify(value));

/// jest-matcher-utils#printReceived, without the color.
String printReceived(Object? value) => _replaceTrailingSpaces(stringify(value));

String _replaceTrailingSpaces(String text) => text.replaceAllMapped(
    RegExp(r'\s+$', multiLine: true), (m) => '·' * m.group(0)!.length);

String _printSubstring(String value) =>
    value.replaceAllMapped(RegExp(r'["\\]'), (m) => '\\${m.group(0)}');

/// matcherHint.ts#printReceivedStringContainExpectedSubstring, without the
/// color: the inverted part is only color, so what is left is the received
/// string with JavaScript's `slice` semantics.
String _printReceivedStringContainExpectedSubstring(
        String received, int start, int length) =>
    '"${_printSubstring(_jsSlice(received, 0, start))}'
    '${_printSubstring(_jsSlice(received, start, start + length))}'
    '${_printSubstring(_jsSlice(received, start + length))}"';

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

/// jest-matcher-utils#stringify: pretty-format with `min: true`.
String stringify(Object? value, {int maxDepth = 10, int maxWidth = 10}) {
  final result =
      _prettyFormat(value, min: true, maxDepth: maxDepth, maxWidth: maxWidth);
  if (result.length >= 10000 && maxDepth > 1) {
    return stringify(value, maxDepth: maxDepth ~/ 2, maxWidth: maxWidth);
  }
  if (result.length >= 10000 && maxWidth > 1) {
    return stringify(value, maxDepth: maxDepth, maxWidth: maxWidth ~/ 2);
  }
  return result;
}

/// pretty-format, for the JSON values a matcher prints and regular
/// expressions.
String _prettyFormat(Object? value,
    {required bool min,
    int maxDepth = 1 << 30,
    int maxWidth = 1 << 30,
    String indent = '',
    int depth = 0}) {
  if (identical(value, _undefined)) return 'undefined';
  if (value == null) return 'null';
  if (value is bool) return '$value';
  if (value is num) {
    if (value is double && value == 0 && value.isNegative) return '-0';
    if (value is double &&
        value.isFinite &&
        value == value.truncateToDouble()) {
      return value.toInt().toString();
    }
    if (value is double && value.isNaN) return 'NaN';
    if (value is double && value.isInfinite) {
      return value.isNegative ? '-Infinity' : 'Infinity';
    }
    return '$value';
  }
  if (value is String) return '"${_printSubstring(value)}"';
  if (value is RegExp) return '/${value.pattern}/${regExpFlags(value)}';
  if (value is DateTime) return _dateToISOString(value);
  if (value is List) {
    if (depth >= maxDepth) return '[Array]';
    final prefix = min ? '' : 'Array ';
    if (value.isEmpty) return '$prefix[]';
    final shown = value.length > maxWidth ? value.sublist(0, maxWidth) : value;
    final innerIndent = '$indent  ';
    final items = [
      for (final item in shown)
        _prettyFormat(item,
            min: min,
            maxDepth: maxDepth,
            maxWidth: maxWidth,
            indent: innerIndent,
            depth: depth + 1),
      if (value.length > maxWidth) '…',
    ];
    if (min) return '$prefix[${items.join(', ')}]';
    return '$prefix[\n${items.map((item) => '$innerIndent$item,').join('\n')}'
        '\n$indent]';
  }
  if (value is Map) {
    if (depth >= maxDepth) return '[Object]';
    final prefix = min ? '' : 'Object ';
    if (value.isEmpty) return '$prefix{}';
    final keys = value.keys.map((k) => '$k').toList()..sort();
    final innerIndent = '$indent  ';
    final entries = [
      for (final key in keys)
        '"${_printSubstring(key)}": ${_prettyFormat(value[key], min: min, maxDepth: maxDepth, maxWidth: maxWidth, indent: innerIndent, depth: depth + 1)}',
    ];
    if (min) return '$prefix{${entries.join(', ')}}';
    return '$prefix{\n${entries.map((e) => '$innerIndent$e,').join('\n')}'
        '\n$indent}';
  }
  return '$value';
}

/// jest-matcher-utils#getLabelPrinter.
String Function(String) _labelPrinter(List<String> labels) {
  final maxLength = labels.fold<int>(
      0, (max, label) => label.length > max ? label.length : max);
  return (label) => '$label: ${' ' * (maxLength - label.length)}';
}

/// jest-matcher-utils#printDiffOrStringify, without the color.
String printDiffOrStringify(Object? expected, Object? received,
    String expectedLabel, String receivedLabel) {
  if (expected is String &&
      received is String &&
      expected.isNotEmpty &&
      received.isNotEmpty &&
      expected.length <= 20000 &&
      received.length <= 20000 &&
      expected != received) {
    if (expected.contains('\n') || received.contains('\n')) {
      return _diffLines(expected.split('\n'), received.split('\n'),
          expectedLabel, receivedLabel,
          emptyFirstOrLastLinePlaceholder: '↵');
    }
    final printLabel = _labelPrinter([expectedLabel, receivedLabel]);
    return '${printLabel(expectedLabel)}${printExpected(expected)}\n'
        '${printLabel(receivedLabel)}${printReceived(received)}';
  }

  if (_isLineDiffable(expected, received)) {
    final a = _prettyFormat(expected, min: false).split('\n');
    final b = _prettyFormat(received, min: false).split('\n');
    final difference = _diffLines(a, b, expectedLabel, receivedLabel);
    if (difference.contains('- $expectedLabel') &&
        difference.contains('+ $receivedLabel')) {
      return difference;
    }
  }

  final printLabel = _labelPrinter([expectedLabel, receivedLabel]);
  final expectedLine = '${printLabel(expectedLabel)}${printExpected(expected)}';
  final receivedLine = '${printLabel(receivedLabel)}'
      '${stringify(expected) == stringify(received) ? 'serializes to the same string' : printReceived(received)}';
  return '$expectedLine\n$receivedLine';
}

String _typeOf(Object? value) {
  if (identical(value, _undefined)) return 'undefined';
  if (value == null) return 'null';
  if (value is List) return 'array';
  if (value is Map) return 'object';
  if (value is RegExp) return 'regexp';
  if (value is DateTime) return 'date';
  if (value is String) return 'string';
  if (value is num) return 'number';
  if (value is bool) return 'boolean';
  return 'object';
}

/// jest-matcher-utils#isLineDiffable.
bool _isLineDiffable(Object? expected, Object? received) {
  final expectedType = _typeOf(expected);
  if (expectedType != _typeOf(received)) return false;
  if (expectedType == 'date') return false;
  if (expected is! List && expected is! Map && expected is! RegExp) {
    return expected is String &&
        received is String &&
        (expected.contains('\n') || received.contains('\n'));
  }
  if (expectedType == 'regexp') return false;
  return true;
}

/// jest-diff's line diff (diffLinesUnified, `expand: false`, five context
/// lines), without the color.
String _diffLines(
    List<String> a, List<String> b, String aAnnotation, String bAnnotation,
    {String emptyFirstOrLastLinePlaceholder = ''}) {
  // The longest common subsequence, then the edit script: within a gap the
  // deletions come before the insertions, as diff-sequences reports them.
  final n = a.length;
  final m = b.length;
  final lcs = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      lcs[i][j] = a[i] == b[j]
          ? lcs[i + 1][j + 1] + 1
          : (lcs[i + 1][j] >= lcs[i][j + 1] ? lcs[i + 1][j] : lcs[i][j + 1]);
    }
  }
  const equal = 0, delete = -1, insert = 1;
  final diffs = <(int, String)>[];
  var i = 0, j = 0;
  final deletes = <String>[];
  final inserts = <String>[];
  void flush() {
    for (final line in deletes) {
      diffs.add((delete, line));
    }
    for (final line in inserts) {
      diffs.add((insert, line));
    }
    deletes.clear();
    inserts.clear();
  }

  while (i < n || j < m) {
    if (i < n && j < m && a[i] == b[j]) {
      flush();
      diffs.add((equal, a[i]));
      i++;
      j++;
    } else if (j >= m || (i < n && lcs[i + 1][j] >= lcs[i][j + 1])) {
      deletes.add(a[i]);
      i++;
    } else {
      inserts.add(b[j]);
      j++;
    }
  }
  flush();

  if (!diffs.any((d) => d.$1 != equal)) {
    return 'Compared values have no visual difference.';
  }

  // printAnnotation, with the change counts.
  final aCount = '${diffs.where((d) => d.$1 == delete).length}';
  final bCount = '${diffs.where((d) => d.$1 == insert).length}';
  final annotationDiff = bAnnotation.length - aAnnotation.length;
  final countDiff = bCount.length - aCount.length;
  String pad(int count) => ' ' * (count > 0 ? count : 0);
  final annotation = '- $aAnnotation${pad(annotationDiff)}  - '
      '${pad(countDiff)}$aCount\n'
      '+ $bAnnotation${pad(-annotationDiff)}  + ${pad(-countDiff)}$bCount\n\n';

  // joinAlignedDiffsNoExpand.
  const contextLines = 5;
  const contextLines2 = contextLines * 2;
  final iLength = diffs.length;
  var jLength = iLength;
  var hasExcessAtStartOrEnd = false;
  var excessesBetweenChanges = 0;
  var k = 0;
  while (k != iLength) {
    final kStart = k;
    while (k != iLength && diffs[k].$1 == equal) {
      k++;
    }
    if (kStart != k) {
      if (kStart == 0) {
        if (k > contextLines) {
          jLength -= k - contextLines;
          hasExcessAtStartOrEnd = true;
        }
      } else if (k == iLength) {
        final count = k - kStart;
        if (count > contextLines) {
          jLength -= count - contextLines;
          hasExcessAtStartOrEnd = true;
        }
      } else {
        final count = k - kStart;
        if (count > contextLines2) {
          jLength -= count - contextLines2;
          excessesBetweenChanges++;
        }
      }
    }
    while (k != iLength && diffs[k].$1 != equal) {
      k++;
    }
  }
  final hasPatch = excessesBetweenChanges != 0 || hasExcessAtStartOrEnd;
  if (excessesBetweenChanges != 0) {
    jLength += excessesBetweenChanges + 1;
  } else if (hasExcessAtStartOrEnd) {
    jLength += 1;
  }
  final jLast = jLength - 1;
  final lines = <String>[];
  var jPatchMark = 0;
  if (hasPatch) lines.add('');
  var aStart = 0, bStart = 0, aEnd = 0, bEnd = 0;

  String printLine(String line, bool isFirstOrLast, String indicator) {
    if (line.isNotEmpty) return '$indicator $line';
    if (indicator != ' ') return indicator;
    if (isFirstOrLast && emptyFirstOrLastLinePlaceholder.isNotEmpty) {
      return '$indicator $emptyFirstOrLastLinePlaceholder';
    }
    return '';
  }

  void pushCommon(String line) {
    final index = lines.length;
    lines.add(printLine(line, index == 0 || index == jLast, ' '));
    aEnd++;
    bEnd++;
  }

  void pushDelete(String line) {
    final index = lines.length;
    lines.add(printLine(line, index == 0 || index == jLast, '-'));
    aEnd++;
  }

  void pushInsert(String line) {
    final index = lines.length;
    lines.add(printLine(line, index == 0 || index == jLast, '+'));
    bEnd++;
  }

  String patchMark() =>
      '@@ -${aStart + 1},${aEnd - aStart} +${bStart + 1},${bEnd - bStart} @@';

  k = 0;
  while (k != iLength) {
    var kStart = k;
    while (k != iLength && diffs[k].$1 == equal) {
      k++;
    }
    if (kStart != k) {
      if (kStart == 0) {
        if (k > contextLines) {
          kStart = k - contextLines;
          aStart = kStart;
          bStart = kStart;
          aEnd = aStart;
          bEnd = bStart;
        }
        for (var c = kStart; c != k; c++) {
          pushCommon(diffs[c].$2);
        }
      } else if (k == iLength) {
        final kEnd = k - kStart > contextLines ? kStart + contextLines : k;
        for (var c = kStart; c != kEnd; c++) {
          pushCommon(diffs[c].$2);
        }
      } else {
        final common = k - kStart;
        if (common > contextLines2) {
          final kEnd = kStart + contextLines;
          for (var c = kStart; c != kEnd; c++) {
            pushCommon(diffs[c].$2);
          }
          lines[jPatchMark] = patchMark();
          jPatchMark = lines.length;
          lines.add('');
          final omit = common - contextLines2;
          aStart = aEnd + omit;
          bStart = bEnd + omit;
          aEnd = aStart;
          bEnd = bStart;
          for (var c = k - contextLines; c != k; c++) {
            pushCommon(diffs[c].$2);
          }
        } else {
          for (var c = kStart; c != k; c++) {
            pushCommon(diffs[c].$2);
          }
        }
      }
    }
    while (k != iLength && diffs[k].$1 == delete) {
      pushDelete(diffs[k].$2);
      k++;
    }
    while (k != iLength && diffs[k].$1 == insert) {
      pushInsert(diffs[k].$2);
      k++;
    }
  }
  if (hasPatch) lines[jPatchMark] = patchMark();
  return annotation + lines.join('\n');
}

/// toMatchText.ts: the message for an expectation that is neither a string
/// nor a regular expression (jest-matcher-utils' printWithType).
String invalidExpectedMessage(
    {required bool isNot,
    required String matcherName,
    String? locator,
    required Object? expected}) {
  final type = _typeOf(expected);
  final hasType = type != 'null' && type != 'undefined'
      ? 'Expected has type:  $type\n'
      : '';
  return formatMatcherMessage(
    isNot: isNot,
    locator: locator,
    matcherName: matcherName,
    expectation: 'expected',
    errorMessage: 'Error: expected value must be a string or regular '
        'expression\n${hasType}Expected has value: ${printExpected(expected)}',
  );
}

/// pretty-format prints a `Date` with `toISOString`: UTC, milliseconds.
String _dateToISOString(DateTime date) {
  final utc = date.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  final year = utc.year >= 0 && utc.year <= 9999
      ? utc.year.toString().padLeft(4, '0')
      : '${utc.year < 0 ? '-' : '+'}${utc.year.abs().toString().padLeft(6, '0')}';
  return '$year-${two(utc.month)}-${two(utc.day)}T${two(utc.hour)}:'
      '${two(utc.minute)}:${two(utc.second)}.'
      '${utc.millisecond.toString().padLeft(3, '0')}Z';
}
