# playwright

[![CI](https://github.com/insinfo/dart_playwright/actions/workflows/ci.yml/badge.svg)](https://github.com/insinfo/dart_playwright/actions/workflows/ci.yml)
[![AI Assisted](https://img.shields.io/badge/AI-Assisted-purple.svg)](https://github.com/insinfo/dart_playwright#how-this-package-was-built)

Browser automation for Chromium, Firefox and WebKit, implemented natively in
Dart.

This is a port of [Playwright](https://playwright.dev), not a client for it.
There is no Node.js driver in the loop: the browser registry, the process
launch, the pipe transport and the three protocol adapters (Chrome DevTools
Protocol, Firefox's Juggler, WebKit's inspector protocol) are all written in
Dart. A Dart CLI, server or agent can drive a real browser without treating
Node as its control plane.

## Read this before you install

**This port covers most of Playwright's library API, on all three engines,
but it is not at full parity with Playwright for Node.** Read what is missing
below before you build on it.

What works, end to end on Chromium, Firefox and WebKit:

- **Browsers and contexts**: `launch`, `launchPersistentContext`,
  `connectOverCDP` (Chromium), `browser.newPage()`; contexts with the
  emulation options (locale, timezone, color scheme, geolocation, permissions,
  proxy, HTTP credentials, `storageState`, `ignoreHTTPSErrors`, `devices`).
- **Finding elements**: the full `Locator` surface with `getBy*`, Playwright's
  selector engines and CSS extensions (piercing open shadow roots),
  `selectors.register`, frames and frame locators, and auto-waiting
  actionability including the hit-target check.
- **Acting on them**: the selector-based `Page` and `Frame` methods,
  `ElementHandle` and `JSHandle`, trusted mouse, keyboard and touch input.
- **Network**: request and response events, `route` with
  `fulfill`/`continue`/`fallback`/`fetch`, `routeFromHAR`, HAR recording,
  WebSockets with `routeWebSocket`, and `APIRequestContext`.
- **Events**: workers and their console, service workers (Chromium), dialogs,
  downloads, the file chooser, popups, console messages and page errors.
- **Scripting the page**: `addInitScript`, `exposeFunction`/`exposeBinding`,
  `Clock`, and `Coverage` (Chromium).
- **Artifacts**: screenshots with `mask`, `caret`, `animations` and `style`,
  `page.pdf` (Chromium), video recording, and tracing in upstream's format,
  which `npx playwright show-trace` and this repository's own viewer
  (`playwright_trace_viewer_ui`) open.
- **Accessibility**: `ariaSnapshot()` and `accessibilitySnapshot()`.
- **Codegen**: `dart run playwright codegen` records what you do in the browser
  as Dart code, in the terminal.

The tests include ports of upstream's own specs (`locator-*`, `selectors-*`,
`page-*` and `elementhandle-*` from `tests/page`), run on the three engines.

What is **missing**:

| Missing | Why |
| --- | --- |
| `BrowserType.launchServer`, `connect`, `run-server` | They need upstream's client/server protocol, which this port does not have |
| The inspector, so `page.pause()` returns at once, and the recorder's window | `codegen` runs in the terminal instead |
| Android, Electron, WebView and BiDi | Each one is a new engine |
| WebAuthn (`context.credentials`) and client certificates | They need the same server layer |
| `evaluate` arguments that are not JSON (`Date`, `RegExp`, `NaN`, handles nested in objects) | Return values come back in full; arguments are still JSON |
| `ConsoleMessage.args()` | The engines would have to keep each argument's object alive |
| Some call options and results: `trial` and `modifiers` on actions, `goto`/`reload` returning the `Response`, `waitForFunction` with `arg` or returning a handle, `setInputFiles` with a directory or an in-memory file | Not ported yet |

Known defects, each covered by a skipped test that names it:

- WebKit does not finish a cross-origin navigation that swaps the web process.
- Chromium does not attach out-of-process (cross-origin) iframes as frames of
  the page, and clicks inside transformed iframes land in the wrong place.
- Chromium does not intercept native HTML5 drag (`Input.setInterceptDrags`),
  so a drag between `draggable` elements does not fire the events upstream's
  does.
- `setContent` does not wait for images to load.

If any of the above is on your critical path, use the Node Playwright for now.

## Install

```yaml
dependencies:
  playwright: ^0.1.0
```

Then download the browser binaries. They come from the same CDN the upstream
project uses and are not bundled with this package:

```bash
dart run playwright install chromium firefox webkit
dart run playwright list
```

With no names, `install` downloads every browser plus `ffmpeg`, which video
recording needs (`dart run playwright install ffmpeg` adds it on its own).

## Example

```dart
import 'package:playwright/playwright.dart';

Future<void> main() async {
  final playwright = await Playwright.create();
  final browser = await playwright.chromium.launch(headless: true);

  try {
    final context = await browser.newContext();
    final page = await context.newPage();

    page.onConsole.listen((message) {
      print('[${message.type()}] ${message.text()}');
    });

    await page.setContent('''
      <title>Demo</title>
      <h1>Hello</h1>
      <button onclick="console.log('clicked')">Say it</button>
    ''');
    print(await page.title());
    print(await page.getByRole('heading').textContent());

    // Start the wait before the action that triggers it.
    final message = page.waitForConsoleMessage();
    await page.getByRole('button', name: 'Say it').click();
    print((await message).text());
  } finally {
    await browser.close();
  }
}
```

## The other packages

| Package | What it is |
| --- | --- |
| `playwright` | This one. The API you write against. |
| `playwright_core` | Browser registry, transport and the three engine drivers. A dependency, not something you import directly. |
| `playwright_protocol` | Protocol envelopes, errors and the event emitter shared by both. |
| `playwright_isomorphic` | Selector parsing, locator rendering, URL globs and the code generators behind `codegen`. A dependency. |
| `playwright_test` | Browser fixtures and retrying assertions on top of `package:test`, plus HTML, JSON and JUnit reports. |
| `playwright_mcp` | A Model Context Protocol server that drives this port. |
| `playwright_trace_viewer` | The trace model: reads and renders the archives `context.tracing` writes. |
| `playwright_trace_viewer_ui` | The trace viewer itself: `dart run playwright_trace_viewer_ui:show_trace trace.zip`. |

## How this package was built

Parts of the code, the tests and the documentation were written with the help
of LLM tooling. Everything in the package goes through the test suite
(`dart test`), the analyzer (`dart analyze`) and `dart pub publish --dry-run`
before it lands, and the person who commits it is responsible for it. Treat the
disclosure as information about how the work was produced, not as a disclaimer
about its quality: the checks are the same either way, and so is the
accountability.

## License

Apache License 2.0. See `LICENSE`.

This is a derivative work of [Playwright](https://github.com/microsoft/playwright),
Copyright (c) Microsoft Corporation, which is itself derived from Puppeteer,
Copyright 2017 Google Inc. — both under Apache 2.0. The `NOTICE` file that
ships with this package lists what was ported and how it was modified.

This project is not produced, endorsed or supported by Microsoft. "Playwright"
is a trademark of Microsoft Corporation, used here only to say what this is
compatible with.
