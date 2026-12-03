import 'dart:async' as dart_async show TimeoutException;

import 'package:playwright_core/src/server/core_response.dart';
import 'package:playwright_protocol/playwright_protocol.dart';

import 'network.dart';

/// Runs a navigation of the core and wraps what comes out the way upstream's
/// client does: the response as a [Response], and the failures with the
/// message upstream writes, naming the URL the caller wrote.
///
/// [what] is the line upstream's call log ends with (`navigating to "url"`)
/// and [url] the URL the caller passed, which an engine error must name.
Future<Response?> clientNavigation(Future<CoreResponse?> Function() navigation,
    {String? url, String? what}) async {
  final response = await withNavigationErrors(navigation, url: url, what: what);
  return response == null ? null : ResponseImpl(response);
}

/// Runs [body], a wait on the core's navigation model (`setContent`,
/// `waitForLoadState`), with the failures [clientNavigation] reports.
Future<T> withNavigationErrors<T>(Future<T> Function() body,
    {String? url, String? what}) async {
  try {
    return await body();
  } on PlaywrightException catch (error) {
    // The engine reports the URL it was handed, already encoded; upstream
    // names the one the caller wrote.
    if (what == null || (url != null && error.message.contains(url))) {
      rethrow;
    }
    final message = '${error.message}\n  $what';
    if (error is PlaywrightTimeoutException) {
      throw PlaywrightTimeoutException(message, timeout: error.timeout);
    }
    if (error is TargetClosedException) throw TargetClosedException(message);
    throw PlaywrightException(message);
  } on dart_async.TimeoutException catch (error) {
    // The lifecycle wait times out with the bare dart:async error;
    // upstream's message names the timeout and the URL. Checked after
    // PlaywrightException: a Playwright timeout is a dart:async one too.
    final ms = error.duration?.inMilliseconds;
    throw PlaywrightTimeoutException(
        'Timeout ${ms}ms exceeded.${what == null ? '' : '\n  $what'}',
        timeout: error.duration);
  }
}
