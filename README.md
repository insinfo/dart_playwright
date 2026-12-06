# Playwright for Dart

[![CI](https://github.com/insinfo/dart_playwright/actions/workflows/ci.yml/badge.svg)](https://github.com/insinfo/dart_playwright/actions/workflows/ci.yml)
[![AI Assisted](https://img.shields.io/badge/AI-Assisted-purple.svg)](https://github.com/insinfo/dart_playwright#how-this-package-was-built)

A native Dart port of Playwright focused on browser automation across Chromium,
Firefox, and WebKit.

This repository is organized as a Dart workspace and provides the public
`playwright` API, a protocol/core implementation, browser binary management, a
test layer over `package:test`, a trace viewer, and an MCP server package.

## Why This Port Exists

Most Playwright ports are thin client bindings around the upstream Node.js
driver. This project takes a different path: it implements the browser launch,
transport, registry, and engine protocol layers directly in Dart.

That means Dart applications can automate browsers without treating Node.js as
the runtime control plane.

## Packages

| Package | Purpose | Published |
| --- | --- | --- |
| `packages/playwright` | User-facing Dart API. | yes |
| `packages/playwright_core` | Browser registry, process transport, and engine-specific implementations for Chromium, Firefox, and WebKit. | yes, as a dependency of `playwright` |
| `packages/playwright_protocol` | Shared protocol types, transport types, errors, and event utilities. | yes, as a dependency of the two above |
| `packages/playwright_mcp` | Model Context Protocol server backed by this Playwright Dart implementation. | yes |
| `packages/playwright_test` | Browser fixtures and retrying assertions on top of `package:test`, plus HTML, JSON and JUnit reports. | yes |
| `packages/playwright_isomorphic` | Selector parsing, locator rendering, URL globs and the code generators, shared by the recorder and the trace viewer. | yes, as a dependency of `playwright` and `playwright_core` |
| `packages/playwright_trace_viewer` | The trace model: reads, modernizes and renders a trace archive, in pure Dart. | yes |
| `packages/playwright_trace_viewer_ui` | The trace viewer UI, compiled to the web with dart2js, and the `show_trace` command. | yes |

All eight are published, at 0.1.0. `playwright_mcp` was internal for a while — it had no
public library, no tests, and six tools sitting on an API that was still
moving. It now has a public library, twenty-three tools, dual-era MCP version
negotiation, and protocol tests that run the server as a real process and
speak JSON-RPC over the pipe.

## Current Capabilities

- Launch Chromium, Firefox, and WebKit from Dart.
- Install official Playwright browser binaries with `dart run playwright install`.
- Use isolated browser contexts, pages, frames, locators, element handles, JS
  handles, requests, responses, routes, dialogs, and console messages.
- Navigate pages, evaluate JavaScript, inspect text/content/URL state, take
  screenshots, and interact with forms.
- Dispatch real protocol-level mouse and keyboard input, including trusted
  click/input events, special keys, chords, and `ControlOrMeta`.
- Intercept network routes with continue, fulfill, and abort support.
- Manage cookies and capture `storageState()` with cookies plus localStorage.
- Record a trace the official viewer opens: `context.tracing.start(...)`,
  then `npx playwright show-trace trace.zip`. Actions, network, console, DOM
  snapshots of every frame, and the Dart source of each call.
- Run browser parity tests across Chromium, Firefox, and WebKit.
- Exercise CI on Linux, Windows, and macOS.

## Installation

From the workspace root:

```bash
dart pub get
dart run playwright install chromium firefox webkit
```

`dart run playwright install` with no names downloads every browser plus
`ffmpeg`, which video recording needs; `dart run playwright install ffmpeg`
adds it on its own.

On Linux the browsers also need system libraries and fonts.
`dart run playwright install-deps` installs them with `apt-get` (through
`sudo` when not root), on the distributions upstream supports: Ubuntu 22.04,
24.04 and 26.04, and Debian 12 and 13. Name browsers to install only theirs,
pass `--dry-run` to list what is missing without installing anything, or
use `dart run playwright install --with-deps` to do both steps at once.

List installed browsers:

```bash
dart run playwright list
```

Run the test suite:

```bash
dart analyze packages
dart test packages/playwright/test packages/playwright_core/test packages/playwright_mcp/test packages/playwright_test/test packages/playwright_isomorphic/test packages/playwright_trace_viewer/test packages/playwright_trace_viewer_ui/test --timeout 180s
```

Load an unpacked Chromium extension:

```dart
final context = await playwright.chromium.launchPersistentContext(
  '/tmp/profile',
  headless: false,
  extensionPaths: ['path/to/extension'],
);
```

The Chromium launcher exposes `ignoreDefaultArgs`, `executablePath`,
`userDataDir`, and `extensionPaths`. `extensionPaths` requires `userDataDir`;
it drops `--disable-extensions` and passes `--disable-extensions-except` plus
`--load-extension` for you. Firefox requires a signed add-on for permanent
installation; use `about:debugging` or Mozilla's `web-ext` for a temporary
development install.

## Quick Example

```dart
import 'package:playwright/playwright.dart';

Future<void> main() async {
  final playwright = await Playwright.create();
  final browser = await playwright.chromium.launch(headless: true);

  try {
    final context = await browser.newContext();
    final page = await context.newPage();

    await page.setContent('<title>Hello</title><h1>Playwright for Dart</h1>');

    print(await page.title());
    print(await page.locator('h1').textContent());
  } finally {
    await browser.close();
  }
}
```

## Architecture

This port is split into three main layers:

1. Public API: ergonomic Dart classes exposed by `package:playwright`.
2. Core layer: browser registry, process launch, transport, contexts, pages, and
   engine-specific protocol adapters.
3. Protocol layer: shared typed protocol structures and event infrastructure.

Browser communication is implemented per engine:

- Chromium uses Chrome DevTools Protocol over `--remote-debugging-pipe`.
- Firefox uses Playwright's Juggler protocol.
- WebKit uses the Playwright WebKit protocol.

The transport layer supports the Playwright-style fd3/fd4 pipe model on Linux,
macOS, and Windows. On Windows, the implementation uses named pipes passed to
the child process; on POSIX systems it uses FIFO-backed descriptors.

## Comparison With `devsdocs/playwright-dart`

The competing `devsdocs/playwright-dart` analysis describes a Dart SDK that
communicates with the Playwright Node.js driver via JSON-RPC over stdio. Its own
architecture summary states that the Node.js driver executes browser automation,
while Dart wrapper classes forward commands to that driver.

This repository has a different advantage:

| Area | This Port | `devsdocs/playwright-dart` Analysis |
| --- | --- | --- |
| Runtime model | Native Dart control plane. Browser processes and protocol transports are implemented in Dart. | Dart wrappers talk to the Playwright Node.js driver over JSON-RPC. |
| Node.js dependency | No Node.js driver is required for normal browser automation. | Node.js driver is central to browser execution. |
| Engine implementation | Contains engine-specific Dart implementations for Chromium, Firefox, and WebKit. | Delegates engine behavior to upstream Playwright's Node driver. |
| Transport | Implements native pipe/WebSocket transport, including fd3/fd4 handling across Windows, Linux, and macOS. | Uses JSON-RPC over stdio to the Node driver. |
| Browser registry | Downloads and resolves browser binaries from Dart. | Browser management is tied to the driver-based architecture. |
| Embedding story | Better fit for Dart CLIs, servers, tools, and agents that want a pure Dart automation stack. | Better fit for projects that prefer upstream Node driver parity over native implementation. |
| MCP integration | Includes a dedicated `playwright_mcp` package. | Not highlighted in the referenced analysis. |

In short: the competitor's strongest point is likely API breadth through the
official Node driver. This project's strongest point is ownership of the Dart
runtime path: fewer moving pieces outside Dart, deeper control of browser
transport, and a foundation for Dart-native automation tooling.

## Status

This port covers most of Playwright's library API, on all three engines, but
it is **not at full parity with Playwright for Node**.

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
| `ConsoleMessage.args()` | The engines would have to keep each argument's object alive |
| Some call options and results: `trial` and `modifiers` on actions, `goto`/`reload` returning the `Response`, `setInputFiles` with a directory or an in-memory file | Not ported yet |

Known defects, each covered by a skipped test that names it:

- WebKit does not finish a cross-origin navigation that swaps the web process.
- Chromium does not attach out-of-process (cross-origin) iframes as frames of
  the page, and clicks inside transformed iframes land in the wrong place.
- Chromium does not intercept native HTML5 drag (`Input.setInterceptDrags`),
  so a drag between `draggable` elements does not fire the events upstream's
  does.
- `setContent` does not wait for images to load.

`page.coverage` is **Chromium only**, and that is not a gap of this port:
the counts come from V8's `Profiler` domain and from Blink's CSS rule-usage
tracking, and neither the Juggler protocol nor the WebKit inspector protocol
has an equivalent. Upstream Playwright exposes `page.coverage` on its Chromium
page type alone. Here Firefox and WebKit throw `UnsupportedError` with that
explanation, rather than answering with an empty list that would read as
"nothing ran".

One thing the accessibility tree does **not** give you, on any engine: the
browser's own accessibility tree. `page.accessibilitySnapshot()` and
`page.ariaSnapshot()` compute ARIA roles and accessible names from the DOM, in
the page, with the same injected code everywhere — which is how the three
engines agree, and is what upstream Playwright does since it removed
`page.accessibility.snapshot()` and its three per-engine protocol backends. If
you need to know what a platform screen reader would announce, that question
is outside what any Playwright, this one included, answers.

`page.evaluate` of an expression that returns a promise resolves it on all
three engines, and each one needs a different door to get there. Chromium has
`awaitPromise` on `Runtime.evaluate`. WebKit does not, and does not even tag a
promise with `subtype: 'promise'`, so the value is fetched through
`Runtime.callFunctionOn`, which *does* have the flag. Firefox has no flag
anywhere, but Juggler's `Runtime.callFunction` settles a promise it is handed,
so the promise goes back through that. A rejected promise throws on all three.

The `css` selector engine runs the ported `selectorEvaluator`, so it supports
Playwright's CSS extensions (`:has-text()`, `:text()`, `:text-is()`,
`:text-matches()`, `:visible`, `:has()`, `:is()`/`:where()`, `:not()`,
`:scope`, `:nth-match()`, `:left-of()`, `:right-of()`, `:above()`, `:below()`,
`:near()` and `:light()`) and pierces open shadow roots, the same as the
`text`, `label` and `role` engines. Closed shadow roots stay invisible, as
upstream. Actionability checks
`visible`, `stable`, `enabled`, `editable` and that the element receives the
pointer event, as upstream.

Tracing records into upstream's own format, so `npx playwright show-trace`
opens what this port writes, and so does `dart run playwright show-trace
trace.zip` (with `playwright_trace_viewer_ui` in the dev_dependencies). See
`doc/07_API_PUBLICA.md`.

`doc/11_RELATORIO_GAPS_PLAYWRIGHT_ORIGINAL.md` tracks the gap in detail.

## Development Notes

Useful commands:

```bash
dart pub get
dart analyze packages
dart run playwright install chromium firefox webkit
dart test packages/playwright/test packages/playwright_core/test packages/playwright_mcp/test packages/playwright_test/test packages/playwright_isomorphic/test packages/playwright_trace_viewer/test packages/playwright_trace_viewer_ui/test --timeout 180s
```

From the workspace root a bare `dart test` does not pick the packages up; name
the test directories, as above.

### What CI actually runs

Being precise, because "CI is green" means different things in different
repositories:

- `dart analyze packages` on Ubuntu.
- `dart format --output=none --set-exit-if-changed .` on Ubuntu, pinned to
  Dart 3.6.2 — the minimum the packages declare. The formatter's style changed
  wholesale in 3.7, so the same tree cannot satisfy two SDKs at once and this
  gate can never go in a matrix.
- `dart doc` for each published package, on Ubuntu, failing unless the output
  says `Found 0 warnings and 0 errors` — `dart doc` exits 0 even when it warns,
  so the exit code alone would prove nothing.
- `dart pub publish --dry-run` for each published package, on Ubuntu.
- **The full parity suite — including the ports of upstream's specs, on
  Chromium, Firefox and WebKit — on Ubuntu, Windows and macOS**, plus the MCP protocol tests, which start the
  server as a real process and drive a browser through it. All three engines
  really are launched on all three operating systems; the browsers come from
  this repository's own Dart registry, not from an npm install.

What CI does not cover: headful mode (everything runs headless) and
architectures other than x64.

## How this package was built

Parts of the code, the tests and the documentation were written with the help
of LLM tooling. Everything in the package goes through the test suite
(`dart test`), the analyzer (`dart analyze`) and `dart pub publish --dry-run`
before it lands, and the person who commits it is responsible for it. Treat the
disclosure as information about how the work was produced, not as a disclaimer
about its quality: the checks are the same either way, and so is the
accountability.

## License and attribution

Apache License 2.0 — see `LICENSE`.

This is a derivative work of [Playwright](https://github.com/microsoft/playwright),
Copyright (c) Microsoft Corporation, under Apache 2.0, which is itself derived
from Puppeteer, Copyright 2017 Google Inc. `NOTICE` lists the files ported from
upstream and how each was modified, and a copy of both files travels inside
every published package, as Apache 2.0 section 4 requires.

`referencias/` holds read-only clones of the upstream projects used while
porting — `playwright-typescript` (Apache 2.0, 107 MB) and `playwright-dotnet`
(MIT, 19 MB). Both are gitignored and outside every package, so they are in
neither the repository nor the published archives.

This project is not produced, endorsed or supported by Microsoft. "Playwright"
is a trademark of Microsoft Corporation; Apache 2.0 section 6 grants no
trademark rights, and the name is used here only to say what this is
compatible with.

### Dependency licenses

Read from the local pub cache, not guessed.

The packages depend on almost no third-party package. What they used from
other packages was copied into the repository, each copy under
`lib/src/third_party/<package>/` with its own `LICENSE`, and only its imports
rewritten:

| Copied code | Into | License |
| --- | --- | --- |
| `path` 1.9.1, `args` 2.7.0, the SHA-1 of `crypto` 3.0.8 | `playwright_isomorphic` | BSD-3-Clause (Dart project authors) |
| `yaml` 3.1.3 | `playwright_isomorphic` | MIT |
| `source_span`, `string_scanner`, `term_glyph`, part of `collection` (what `yaml` needs) | `playwright_isomorphic` | BSD-3-Clause (Dart project authors) |
| `image` 4.13.1 (PNG, JPEG and WebP codecs) | `playwright_test` | MIT |

The zip reader and writer, and the `dart:ffi` bindings of libc and kernel32
used by the browser pipe transports, are this project's own code.

The pub dependencies that remain:

| Dependency | Used by | License |
| --- | --- | --- |
| `test`, `test_api`, `stack_trace`, `source_maps`, `source_map_stack_trace` | `playwright_test` | BSD-3-Clause (Dart project authors) |
| `web` | `playwright_trace_viewer_ui` (the browser half) | BSD-3-Clause (Dart project authors) |

No dependency, copied or not, is copyleft.

The browser binaries downloaded by `dart run playwright install` are not
covered by this license. Each carries its own: Chromium is BSD-3-Clause plus
third-party licenses, Firefox is MPL-2.0, WebKit is LGPL-2.1/BSD, and the
optional ffmpeg build is LGPL or GPL depending on its configuration. Nothing is
bundled — they are fetched at install time.

## Reference

- Competitor analysis:
  <https://github.com/devsdocs/playwright-dart/blob/main/dart-port-plan/analysis.md>
- Official Playwright documentation:
  <https://playwright.dev/docs/intro>
