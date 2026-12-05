/// Public API for Playwright Dart.
///
/// This package exposes the user-facing API for automating Chromium,
/// Firefox, and WebKit browsers.
library playwright;

export 'src/playwright.dart';
export 'src/abort_signal.dart' show AbortController, AbortSignal;
export 'src/browser_type.dart';
export 'src/browser.dart' hide validateViewportOptions;
export 'src/browser_context.dart';
export 'src/cdp_session.dart' show CDPSession;
export 'src/selectors.dart' show Selectors;
export 'src/page.dart' hide performLocatorHandlersCheckpoint;
export 'src/locator.dart'
    hide
        Selectors,
        nestedPartsFor,
        filterParts,
        ExpectResult,
        locatorExpect,
        frameExpect,
        expectedURLFor,
        renderExpectValue;
export 'src/frame.dart';
export 'src/frame_locator.dart';
export 'src/network.dart';
export 'src/web_socket.dart';
export 'src/web_socket_route.dart';
export 'src/worker.dart';
export 'src/js_handle.dart'
    hide PreparedArgument, prepareArgument, withArgument;
export 'package:playwright_core/src/server/evaluation_serializer.dart'
    show EvaluatedJsError, JSUndefined, undefined;
export 'src/element_handle.dart';
export 'src/console_message.dart';
export 'src/dialog.dart';
export 'src/api_request.dart';
export 'src/devices.dart';
export 'src/test_id.dart';
export 'src/download.dart';
export 'src/file_chooser.dart';
export 'src/page_error.dart';
export 'src/clock.dart' show Clock;
export 'src/coverage.dart';
export 'src/binding_source.dart'
    show BindingCallback, BindingSource, ExposedFunction;
export 'package:playwright_core/src/accessibility.dart';
export 'package:playwright_core/src/aria_template.dart';
export 'src/route.dart';
export 'src/har.dart';
export 'src/har_router.dart' show HarRouter;
export 'src/tracing.dart';
export 'src/video.dart';
export 'src/web_storage.dart' show WebStorage;
// The types behind `page.keyboard`, `page.mouse` and `page.touchscreen`, so
// that a helper can take one as a parameter.
export 'package:playwright_core/src/server/keyboard.dart' show Keyboard;
export 'package:playwright_core/src/server/mouse.dart' show Mouse, Touchscreen;

// Re-export common types from protocol
export 'package:playwright_protocol/playwright_protocol.dart'
    show
        ViewportSize,
        LoadState,
        WaitUntil,
        PlaywrightException,
        PlaywrightTimeoutException;

// `dart:async`'s own class, which every Playwright timeout implements: the
// name no longer clashes with `dart:async`, and `on TimeoutException` still
// catches the timeouts of this library.
export 'dart:async' show TimeoutException;
