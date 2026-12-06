// Port of upstream's packages/playwright/src/matchers/toMatchSnapshot.ts
// (`toMatchSnapshot`, `toHaveScreenshot` and the `SnapshotHelper` they
// share) and of the stable-screenshot loop of
// packages/playwright-core/src/server/page.ts#expectScreenshot.
//
// Copyright Microsoft Corporation. Licensed under the Apache License,
// Version 2.0. Modified: translated to Dart. There is no `testInfo` here, so
// the caller names the snapshot file instead of the runner deriving it from
// the test, and the loop runs on the client against the public screenshot
// API instead of inside the server.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:playwright_isomorphic/path.dart' as p;
import 'package:playwright/playwright.dart';
import 'package:playwright/src/page.dart' show performLocatorHandlersCheckpoint;

import 'assertions.dart' show AssertionFailure;
import 'matcher_hint.dart' show ExpectError, MatcherResult;
import 'comparators.dart';
import 'soft_failures.dart';

/// When snapshot files are written, as upstream's `updateSnapshots`.
enum UpdateSnapshots {
  /// Every snapshot that differs, even within the thresholds, is rewritten,
  /// and missing ones are written.
  all,

  /// Snapshots that fail the comparison are rewritten, and missing ones are
  /// written.
  changed,

  /// Missing snapshots are written and the assertion passes.
  missing,

  /// Nothing is written; a missing snapshot fails.
  none,

  /// Upstream's `default`: a missing snapshot is written, and the assertion
  /// still fails, so a run that had to create a reference image never goes
  /// green by accident (on CI, say).
  standard;

  /// The mode named by `PLAYWRIGHT_UPDATE_SNAPSHOTS` (`all`, `changed`,
  /// `missing` or `none`, the values of upstream's `--update-snapshots`), or
  /// [standard] when it is unset.
  static UpdateSnapshots fromEnvironment() {
    final value = Platform.environment['PLAYWRIGHT_UPDATE_SNAPSHOTS'];
    if (value == null || value.isEmpty) return standard;
    return values.firstWhere((mode) => mode.name == value,
        orElse: () => throw ArgumentError.value(
            value,
            'PLAYWRIGHT_UPDATE_SNAPSHOTS',
            'expected all|changed|missing|none'));
  }
}

/// A snapshot or screenshot assertion that did not hold.
///
/// [message] is upstream's text: what differs, then the snapshot name and
/// the files written for inspection (`-actual`, `-expected`, `-diff`,
/// `-previous`).
///
/// It is an [ExpectError]: [matcherResult] is upstream's, with the
/// expected, actual and diff paths and the attachments.
class SnapshotAssertionFailure extends ExpectError {
  /// The files written next to the failure, by kind (`actual`, `expected`,
  /// `diff`, `previous`).
  final Map<String, String> attachments;

  SnapshotAssertionFailure(super.message,
      {this.attachments = const {}, super.matcherResult})
      : super(log: matcherResult?.log);
}

/// Assertions about a value against a reference file on disk:
/// `expectSnapshot(await element.screenshot()).toMatchSnapshot(path)`.
class SnapshotAssertions {
  final Object _actual;
  final bool _isNot;
  final bool _isSoft;

  SnapshotAssertions(this._actual, {bool isNot = false, bool isSoft = false})
      : _isNot = isNot,
        _isSoft = isSoft;

  /// The negated form: the value must differ from the snapshot.
  SnapshotAssertions get not =>
      SnapshotAssertions(_actual, isNot: !_isNot, isSoft: _isSoft);

  /// Records the failure and lets the test go on, failing it at the end.
  SnapshotAssertions get soft =>
      SnapshotAssertions(_actual, isNot: _isNot, isSoft: true);

  /// The value matches the file at [snapshotPath].
  ///
  /// The comparator follows the file's extension, as upstream's: `.png`,
  /// `.jpg`/`.jpeg` and `.webp` are compared pixel by pixel (pixelmatch, or
  /// `ssim-cie94` through [comparator]) within [threshold] (default 0.2),
  /// [maxDiffPixels] and [maxDiffPixelRatio]; `.txt` line by line; anything
  /// else byte by byte. The value is a `List<int>` or a `String`.
  ///
  /// A missing snapshot is handled per [updateSnapshots] (by default
  /// [UpdateSnapshots.fromEnvironment]). On a mismatch the actual value and
  /// the diff image are written to [outputDir] (default `test-results`).
  void toMatchSnapshot(
    String snapshotPath, {
    double? threshold,
    int? maxDiffPixels,
    double? maxDiffPixelRatio,
    String? comparator,
    String outputDir = 'test-results',
    UpdateSnapshots? updateSnapshots,
  }) {
    final helper = _SnapshotHelper(
      'toMatchSnapshot',
      snapshotPath,
      outputDir,
      updateSnapshots ?? UpdateSnapshots.fromEnvironment(),
      ImageComparatorOptions(
          threshold: threshold,
          maxDiffPixels: maxDiffPixels,
          maxDiffPixelRatio: maxDiffPixelRatio,
          comparator: comparator),
    );
    final actual = _actual;
    if (actual is! String && actual is! List<int>) {
      throw ArgumentError.value(
          actual, 'actual', 'toMatchSnapshot takes a List<int> or a String');
    }
    _reportSync(_isSoft, () {
      final expectedFile = File(helper.expectedPath);
      if (_isNot) {
        if (!expectedFile.existsSync()) return helper.handleMissingNegated();
        final isDifferent = helper.comparator(
                actual, expectedFile.readAsBytesSync(), helper.options) !=
            null;
        if (!isDifferent) helper.handleMatchingNegated();
        return;
      }

      if (!expectedFile.existsSync()) return helper.handleMissing(actual);
      final expected = expectedFile.readAsBytesSync();

      if (helper.updateSnapshots == UpdateSnapshots.all) {
        if (compareBuffersOrStrings(actual, expected) == null) return;
        _writeFile(helper.expectedPath, actual);
        print('${helper.expectedPath} is not the same, writing actual.');
        return;
      }

      if (helper.updateSnapshots == UpdateSnapshots.changed) {
        if (helper.comparator(actual, expected, helper.options) == null) {
          return;
        }
        _writeFile(helper.expectedPath, actual);
        print('${helper.expectedPath} does not match, writing actual.');
        return;
      }

      final result = helper.comparator(actual, expected, helper.options);
      if (result == null) return;
      helper.handleDifferent(
        actual: actual,
        expected: expected,
        diff: result.diff,
        header: '${helper.kind} comparison failed:\n\n',
        diffError: result.errorMessage,
      );
    });
  }
}

/// Assertions about a value against a reference file:
/// `expectSnapshot(bytes).toMatchSnapshot('golden.png')`.
SnapshotAssertions expectSnapshot(Object actual) => SnapshotAssertions(actual);

void _reportSync(bool soft, void Function() run) {
  if (!soft) return run();
  try {
    run();
  } on AssertionFailure catch (failure) {
    recordSoftFailure(failure);
  }
}

String _mimeTypeForPath(String path) =>
    switch (p.extension(path).toLowerCase()) {
      '.png' => 'image/png',
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.webp' => 'image/webp',
      '.txt' => 'text/plain',
      _ => 'application/octet-stream',
    };

void _writeFile(String path, Object content) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  if (content is String) {
    file.writeAsStringSync(content);
  } else {
    file.writeAsBytesSync(content as List<int>);
  }
}

String _addSuffix(String path, String suffix) {
  final ext = p.extension(path);
  return '${path.substring(0, path.length - ext.length)}$suffix$ext';
}

String _indent(String lines, String tab) =>
    lines.replaceAllMapped(RegExp(r'^(?=.+$)', multiLine: true), (_) => tab);

class _SnapshotHelper {
  final String matcherName;
  final String expectedPath;
  final String legacyExpectedPath;
  final String previousPath;
  final String actualPath;
  final String diffPath;
  final String mimeType;
  final String kind;
  final UpdateSnapshots updateSnapshots;
  final Comparator comparator;
  final ImageComparatorOptions options;

  factory _SnapshotHelper(
      String matcherName,
      String snapshotPath,
      String outputDir,
      UpdateSnapshots updateSnapshots,
      ImageComparatorOptions options) {
    final maxDiffPixels = options.maxDiffPixels;
    if (maxDiffPixels != null && maxDiffPixels < 0) {
      throw ArgumentError(
          '`maxDiffPixels` option value must be non-negative integer');
    }
    final ratio = options.maxDiffPixelRatio;
    if (ratio != null && (ratio < 0 || ratio > 1)) {
      throw ArgumentError(
          '`maxDiffPixelRatio` option value must be between 0 and 1');
    }
    final outputBase = p.join(outputDir, p.basename(snapshotPath));
    final mimeType = _mimeTypeForPath(snapshotPath);
    return _SnapshotHelper._(
      matcherName,
      snapshotPath,
      _addSuffix(outputBase, '-expected'),
      _addSuffix(outputBase, '-previous'),
      _addSuffix(outputBase, '-actual'),
      _addSuffix(outputBase, '-diff'),
      mimeType,
      mimeType.startsWith('image/') ? 'Screenshot' : 'Snapshot',
      updateSnapshots,
      getComparator(mimeType),
      options,
    );
  }

  _SnapshotHelper._(
      this.matcherName,
      this.expectedPath,
      this.legacyExpectedPath,
      this.previousPath,
      this.actualPath,
      this.diffPath,
      this.mimeType,
      this.kind,
      this.updateSnapshots,
      this.comparator,
      this.options);

  bool get _isWriteMissingMode => updateSnapshots != UpdateSnapshots.none;

  /// toMatchSnapshot.ts#createMatcherResult.
  MatcherResult _matcherResult(String message, bool pass,
          [List<String>? log, Map<String, String>? attachments]) =>
      MatcherResult(
        name: matcherName,
        expected: expectedPath,
        actual: actualPath,
        diff: diffPath,
        pass: pass,
        message: message,
        log: log,
        attachments: attachments == null
            ? null
            : [
                for (final MapEntry(:key, :value) in attachments.entries)
                  {
                    'name': _addSuffix(p.basename(expectedPath), '-$key'),
                    'contentType': mimeType,
                    'path': value,
                  }
              ],
      );

  // With `.not` a missing snapshot passes: there is nothing to be equal to.
  void handleMissingNegated() {}

  Never handleMatchingNegated() {
    final message = '$kind comparison failed:\n\n'
        '${_indent('Expected result should be different from the actual one.', '  ')}';
    // NOTE: 'isNot' matcher implies inversed value.
    throw SnapshotAssertionFailure(message,
        matcherResult: _matcherResult(message, true));
  }

  void handleMissing(Object actual) {
    final attachments = <String, String>{};
    if (_isWriteMissingMode) {
      _writeFile(expectedPath, actual);
      attachments['expected'] = expectedPath;
    }
    _writeFile(actualPath, actual);
    attachments['actual'] = actualPath;
    final message = "A snapshot doesn't exist at $expectedPath"
        "${_isWriteMissingMode ? ', writing actual.' : '.'}";
    if (updateSnapshots == UpdateSnapshots.all ||
        updateSnapshots == UpdateSnapshots.changed ||
        updateSnapshots == UpdateSnapshots.missing) {
      print(message);
      return;
    }
    throw SnapshotAssertionFailure(message,
        attachments: attachments,
        matcherResult: _matcherResult(message, false, null, attachments));
  }

  Never handleDifferent({
    Object? actual,
    List<int>? expected,
    List<int>? previous,
    Uint8List? diff,
    required String header,
    required String diffError,
    List<String>? log,
  }) {
    final output = ['$header${_indent(diffError, '  ')}'];
    output.add('');
    output.add('  Snapshot: ${p.basename(expectedPath)}');
    final attachments = <String, String>{};
    if (expected != null) {
      // A copy of the expectation next to the actual, as upstream keeps in
      // test-results/, so the output folder alone tells the whole story.
      _writeFile(legacyExpectedPath, expected);
      attachments['expected'] = expectedPath;
      output.add('  Expected: $expectedPath');
    }
    if (actual != null) {
      _writeFile(actualPath, actual);
      attachments['actual'] = actualPath;
      output.add('  Received: $actualPath');
    }
    if (previous != null) {
      _writeFile(previousPath, previous);
      attachments['previous'] = previousPath;
      output.add('  Previous: $previousPath');
    }
    if (diff != null) {
      _writeFile(diffPath, diff);
      attachments['diff'] = diffPath;
      output.add('  Diff: $diffPath');
    }
    if (log != null && log.isNotEmpty) {
      output.add('');
      output.add('Call log:');
      output.addAll(log.map((line) => '  - $line'));
    }
    final message = output.join('\n');
    throw SnapshotAssertionFailure(message,
        attachments: attachments,
        matcherResult: _matcherResult(message, false, log, attachments));
  }
}

/// Options of [toHaveScreenshotImpl] that go to the screenshot itself.
class _ScreenshotOptions {
  final String animations;
  final String caret;
  final String scale;
  final List<Locator> mask;
  final String maskColor;
  final bool omitBackground;
  final bool fullPage;
  final ({double x, double y, double width, double height})? clip;
  final String? style;

  _ScreenshotOptions({
    required this.animations,
    required this.caret,
    required this.scale,
    required this.mask,
    required this.maskColor,
    required this.omitBackground,
    required this.fullPage,
    required this.clip,
    required this.style,
  });
}

class _ExpectScreenshotResult {
  final Uint8List? actual;
  final Uint8List? previous;
  final Uint8List? diff;
  final String? errorMessage;
  final List<String> log;
  final bool timedOut;

  _ExpectScreenshotResult({
    this.actual,
    this.previous,
    this.diff,
    this.errorMessage,
    this.log = const [],
    this.timedOut = false,
  });
}

/// The stable-screenshot loop of upstream's server `Page.expectScreenshot`:
/// take screenshots, waiting longer each time, until one matches
/// [expected] (on the first try) or the one before it.
Future<_ExpectScreenshotResult> _expectScreenshot({
  required Page page,
  required Locator? locator,
  required _ScreenshotOptions shot,
  required Comparator comparator,
  required ImageComparatorOptions comparatorOptions,
  required Uint8List? expected,
  required bool isNot,
  required Duration timeout,
}) async {
  final deadline = DateTime.now().add(timeout);
  final log = <String>[];
  Uint8List? interActual, interPrevious, interDiff;
  String? interError;

  bool areEqualScreenshots(
      Uint8List? actual, Uint8List? expectation, Uint8List? previous) {
    final comparatorResult = actual != null && expectation != null
        ? comparator(actual, expectation, comparatorOptions)
        : null;
    final compared = actual != null && expectation != null;
    if (compared && (comparatorResult != null) == isNot) return true;
    if (comparatorResult != null) {
      interError = comparatorResult.errorMessage;
      interDiff = comparatorResult.diff;
      interActual = actual;
      interPrevious = previous;
    }
    return false;
  }

  Future<Uint8List> rafrafScreenshot(Duration wait, Duration budget) async {
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    // page.ts#expectScreenshot: the locator handlers get their chance to
    // clear an overlay before every capture.
    await performLocatorHandlersCheckpoint(page);
    await page.evaluate('() => new Promise(f => requestAnimationFrame(() => '
        'requestAnimationFrame(f)))');
    final List<int> bytes;
    if (locator != null) {
      bytes = await locator.screenshot(
        timeout: budget,
        scale: shot.scale,
        mask: shot.mask,
        maskColor: shot.maskColor,
        animations: shot.animations,
        caret: shot.caret,
        style: shot.style,
        omitBackground: shot.omitBackground,
      );
    } else {
      bytes = await page
          .screenshot(
            fullPage: shot.fullPage,
            clip: shot.clip,
            scale: shot.scale,
            mask: shot.mask,
            maskColor: shot.maskColor,
            animations: shot.animations,
            caret: shot.caret,
            style: shot.style,
            omitBackground: shot.omitBackground,
          )
          .timeout(budget);
    }
    return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  }

  if (!isNot || expected != null) {
    log.add(expected != null
        ? '  verifying given screenshot expectation'
        : '  generating new stable screenshot expectation');
  }
  if (isNot && expected == null) {
    throw StateError('"not" matcher requires expected result');
  }

  final pollIntervals = [0, 100, 250, 500];
  Uint8List? actual;
  Uint8List? previous;
  var isFirstIteration = true;
  try {
    while (true) {
      if (page.isClosed()) throw StateError('The page has closed');
      final wait = Duration(
          milliseconds:
              pollIntervals.isEmpty ? 1000 : pollIntervals.removeAt(0));
      if (wait > Duration.zero) {
        log.add('waiting ${wait.inMilliseconds}ms before taking screenshot');
      }
      final remaining = deadline.difference(DateTime.now()) - wait;
      if (remaining <= Duration.zero) {
        throw TimeoutException('Timeout ${timeout.inMilliseconds}ms exceeded.');
      }
      previous = actual;
      try {
        actual = await rafrafScreenshot(wait, remaining);
      } on PlaywrightTimeoutException catch (error) {
        // The screenshot had what was left of the timeout: it ran out.
        throw TimeoutException('$error');
      } on TimeoutException {
        rethrow;
      } catch (error) {
        if (page.isClosed()) rethrow;
        log.add('failed to take screenshot - $error');
        actual = null;
      }
      if (actual == null) continue;
      // Compare against the expectation on the first iteration.
      final expectation =
          expected != null && isFirstIteration ? expected : previous;
      if (areEqualScreenshots(actual, expectation, previous)) break;
      if (interError != null) log.add(interError!);
      isFirstIteration = false;
    }

    if (!isFirstIteration) log.add('captured a stable screenshot');
    if (expected == null) {
      return _ExpectScreenshotResult(actual: actual, log: log);
    }
    if (isFirstIteration) {
      log.add('screenshot matched expectation');
      return _ExpectScreenshotResult(log: log);
    }
    if (areEqualScreenshots(actual, expected, null)) {
      log.add('screenshot matched expectation');
      return _ExpectScreenshotResult(log: log);
    }
    return _ExpectScreenshotResult(
        actual: interActual,
        previous: interPrevious,
        diff: interDiff,
        errorMessage: interError,
        log: log);
  } on TimeoutException catch (e) {
    log.add(e.message ?? 'Timeout ${timeout.inMilliseconds}ms exceeded.');
    return _ExpectScreenshotResult(
      actual: interActual,
      previous: interPrevious,
      diff: interDiff,
      errorMessage: interPrevious != null
          ? 'Failed to take two consecutive stable screenshots.'
          : (interError ?? 'Timeout ${timeout.inMilliseconds}ms exceeded.'),
      log: log,
      timedOut: true,
    );
  }
}

/// `toHaveScreenshot` for [LocatorAssertions] and [PageAssertions]; not part
/// of the public surface.
Future<void> toHaveScreenshotImpl({
  required Page page,
  required Locator? locator,
  required String snapshotPath,
  required bool isNot,
  required bool isSoft,
  required Duration timeout,
  String animations = 'disabled',
  String caret = 'hide',
  String scale = 'css',
  List<Locator> mask = const [],
  String maskColor = '#FF00FF',
  bool omitBackground = false,
  bool fullPage = false,
  ({double x, double y, double width, double height})? clip,
  List<String> stylePath = const [],
  double? threshold,
  int? maxDiffPixels,
  double? maxDiffPixelRatio,
  String? comparator,
  String outputDir = 'test-results',
  UpdateSnapshots? updateSnapshots,
}) async {
  final helper = _SnapshotHelper(
    'toHaveScreenshot',
    snapshotPath,
    outputDir,
    updateSnapshots ?? UpdateSnapshots.fromEnvironment(),
    ImageComparatorOptions(
        threshold: threshold,
        maxDiffPixels: maxDiffPixels,
        maxDiffPixelRatio: maxDiffPixelRatio,
        comparator: comparator),
  );
  if (helper.mimeType != 'image/png') {
    // The port's screenshots are PNG or JPEG; upstream also takes `.webp`,
    // which the screenshot API here does not produce for comparison.
    throw ArgumentError('Screenshot name "${p.basename(snapshotPath)}" '
        "must have a '.png' extension");
  }
  final styles = [
    for (final path in stylePath) File(path).readAsStringSync().trim(),
  ].join('\n').trim();
  final shot = _ScreenshotOptions(
    animations: animations,
    caret: caret,
    scale: scale,
    mask: mask,
    maskColor: maskColor,
    omitBackground: omitBackground,
    fullPage: fullPage,
    clip: clip,
    style: styles.isEmpty ? null : styles,
  );
  final what = locator != null ? 'locator(${locator.toString()})' : 'page';
  String header(bool timedOut) =>
      'expect($what).${isNot ? 'not.' : ''}toHaveScreenshot(expected) '
      'failed\n\n'
      '${timedOut ? '  Timeout: ${timeout.inMilliseconds}ms\n' : ''}';

  Future<_ExpectScreenshotResult> run(Uint8List? expected) => _expectScreenshot(
        page: page,
        locator: locator,
        shot: shot,
        comparator: helper.comparator,
        comparatorOptions: helper.options,
        expected: expected,
        isNot: isNot,
        timeout: timeout,
      );

  Future<void> body() async {
    final expectedFile = File(helper.expectedPath);
    final hasSnapshot = expectedFile.existsSync();
    if (isNot) {
      if (!hasSnapshot) return helper.handleMissingNegated();
      final result = await run(expectedFile.readAsBytesSync());
      // An error means the loop timed out waiting for the screenshots not to
      // match, so they are the same in the end.
      if (result.errorMessage != null) helper.handleMatchingNegated();
      return;
    }

    if (helper.updateSnapshots == UpdateSnapshots.none && !hasSnapshot) {
      throw SnapshotAssertionFailure(
          "A snapshot doesn't exist at ${helper.expectedPath}.");
    }

    if (!hasSnapshot) {
      // Generate a new screenshot by waiting until two screenshots match.
      final result = await run(null);
      if (result.errorMessage != null) {
        helper.handleDifferent(
          actual: result.actual,
          previous: result.previous,
          diff: result.diff,
          header: header(result.timedOut),
          diffError: result.errorMessage!,
          log: result.log,
        );
      }
      return helper.handleMissing(result.actual!);
    }

    final expected = expectedFile.readAsBytesSync();
    final result = await run(
        helper.updateSnapshots == UpdateSnapshots.all ? null : expected);
    void writeFiles(Uint8List actual) {
      _writeFile(helper.expectedPath, actual);
      _writeFile(helper.actualPath, actual);
      print('${helper.expectedPath} is re-generated, writing actual.');
    }

    if (result.errorMessage == null) {
      // Matching, but not necessarily byte-identical to the expectation.
      final actual = result.actual;
      if (helper.updateSnapshots == UpdateSnapshots.all &&
          actual != null &&
          compareBuffersOrStrings(actual, expected) != null) {
        writeFiles(actual);
      }
      return;
    }

    if (helper.updateSnapshots == UpdateSnapshots.changed ||
        helper.updateSnapshots == UpdateSnapshots.all) {
      if (result.actual != null) return writeFiles(result.actual!);
      helper.handleDifferent(
        actual: result.actual,
        expected: expected,
        previous: result.previous,
        diff: result.diff,
        header: '${header(result.timedOut)}  Failed to re-generate expected.\n',
        diffError: result.errorMessage!,
        log: result.log,
      );
    }

    helper.handleDifferent(
      actual: result.actual,
      expected: expected,
      previous: result.previous,
      diff: result.diff,
      header: header(result.timedOut),
      diffError: result.errorMessage!,
      log: result.log,
    );
  }

  if (!isSoft) return body();
  try {
    await body();
  } on AssertionFailure catch (failure) {
    recordSoftFailure(failure);
  }
}
