# Changelog

## 0.1.10

- Chromium hands out a new page (a popup above all) only once its first real
  document has committed, as upstream's `FrameSession._initialize` and this
  port's WebKit already did. A popup opened with `rel=noopener` was reported
  on the initial empty document: its `url()` was still empty and its first
  `evaluate` raced the commit of its URL, failing with "Execution context was
  destroyed" (intermittent on the CI's Linux runner).

## 0.1.9

- Depends only on `playwright_protocol` and `playwright_isomorphic`. Gone:
  `archive`, `path`, `crypto`, `yaml` (their code now comes from
  `playwright_isomorphic`), `web_socket_channel` (the WebSocket is
  `dart:io`'s), `logging` (its two messages go to stderr with
  `PLAYWRIGHT_DEBUG`), `stdlibc`, `ffi` and `win32` (the libc and kernel32
  calls of the pipe transports are bound with `dart:ffi` in
  `lib/src/transport/libc.dart` and `kernel32.dart`), and the unused `http`,
  `collection`, `async` and `meta`.
- `CoreCallMetadata.point`: where the pointer acted, written to the trace's
  `after` event as upstream does, for the viewer's red dot.

## 0.1.8

- The utility world: every frame gets upstream's isolated world on the three
  engines (Chromium `Page.createIsolatedWorld` and a `worldName` script,
  Juggler's `worldName` init script, WebKit `Page.createUserWorld`), with
  its own execution contexts. `CoreWorld` selects it in
  `executionContextFor`, `evaluateInFrame`, `evaluateInjected` and friends,
  and `adoptElementHandle` moves an element between worlds
  (`DOM.resolveNode`, `Page.adoptNode`).
- `CoreContextOptions.screen`: what `window.screen` reports, the viewport
  when not given, as upstream's `page.emulatedSize()`. Chromium, WebKit
  (`Page.setScreenSizeOverride`) and Firefox (`screenSize`) apply it.
- `setViewportSize` keeps the context's `isMobile` and `deviceScaleFactor`
  on the three engines; it used to reset them to a desktop page at scale 1.
- Chromium re-enables touch emulation after a screenshot captured beyond the
  viewport, which resets it (upstream issue 42607).
- Headless WebKit on Ubuntu 22.04 x64 and Debian 12 waits 500 ms after a
  viewport change, as upstream's `_updateViewport` does for the WPE/mesa race.

## 0.1.7

- The injected script runs upstream's `expect` (`expectOnSelector`): every
  locator assertion is evaluated in the page, including `to.be.in.viewport`,
  with the aria snapshot upstream attaches to a failure.
- Aria snapshots: the YAML is rendered from the JSON tree, as upstream's
  `renderAriaTreeAsJSON` / `renderAriaSnapshotAsYaml`, with `depth` and
  `boxes`; the `ai` mode (stable refs, `[active]`, `[cursor=pointer]`,
  `aria-hidden`, iframe refs) and the `aria-ref=` selector engine.
- Accessible names keep the elements they came from; the accessible error
  message (`aria-errormessage`) is computed as in `roleUtils.ts`.
- Frames are numbered in the order they attach (`seq`), as `frames.ts`.
- A selector that does not parse keeps its source text as its description.
- Aria templates: `/children: contain` applies again inside `deep-equal`, and
  parse errors are formatted as upstream's (YAML errors with line, column and
  cursor).

## 0.1.6

- Screenshots wait for `document.fonts.ready` in bounded looks, so a document
  that navigates away does not hold the capture, and log upstream's
  `taking page screenshot`; each look at the page size across navigations is
  bounded too.
- Chromium: a screenshot reads `Page.getLayoutMetrics` before the capture, as
  upstream does, and captures again when the main frame commits a new
  document meanwhile: Chromium never answers a capture whose document is
  replaced under it, so a screenshot taken while the page reloaded could hang
  until the timeout.
- `CorePage.scrollRectIntoViewIfNeeded` reports upstream's outcome (`done`,
  `error:notvisible`, `error:notconnected`); `scrollOutcomeOf` maps the
  engines' protocol errors to it.
- Remote objects are rendered per engine as upstream's `renderPreview`
  (`remote_object_preview.dart`): JSHandle previews, console text, sparse
  arrays. `CoreJSHandle.preview` and `getPropertyHandle`.
- A page that failed to initialize is still reported, with a dummy main frame,
  and then closed (`reportFailedPage`); a session that closed throws
  `TargetClosedException('Target page, context or browser has been closed')`.
- `publicFrameNavigated` covers same-document navigations; `frameNavigated`
  stays new-document only. A frame's children are removed before it commits.
- Every page carries upstream's `builtins` (the timers and `Date` as they were
  before any script ran) as `window.builtins` and `__playwright_builtins__`.
- Chromium: new targets start paused and are resumed after their setup, so a
  worker's or a popup's first requests carry the extra headers and are not
  lost; requests of a page not yet reported go to its context; worker requests
  belong to the frame that owns the worker; the raw request and response
  headers come from the `ExtraInfo` events; an evicted response body is
  fetched again, as upstream's `createResponseBodyCallback`; the cache is
  disabled while requests are intercepted; `BlockOriginHeaderModificationOnRedirect`
  is disabled as upstream does.
- Firefox: workers are dropped when their frame commits a navigation; the
  page knows its context from the start; raw headers, sizes and
  `fromServiceWorker` come from Juggler; the cache is disabled while
  intercepting.
- WebKit: workers are dropped when the main frame navigates; raw headers
  (with `host`), sizes and `fromServiceWorker`; `Console.messageRepeatCountUpdated`
  repeats the last message; protocol errors are `ProtocolException`; the
  default user agent and `version()` follow the bundled WebKit.
- `CoreRequest`/`CoreResponse` keep the headers as a list (`CoreHeader`) and
  report raw headers and sizes asynchronously, as upstream's `RawHeaders` and
  `_sizes`; the HAR tracer reads them.
- Every context pins upstream's media defaults (light, no-preference,
  none); Chromium sends the context's options in the batch that resumes a new
  page, so a popup held by a dialog is still set up.
- WebKit off macOS refuses a screenshot larger than 32767 pixels on a side,
  as upstream's `validateScreenshotDimension`.
- Screenshots: the font wait cannot hang on a navigating document;
  upstream's `validate()` messages, the call log of the font
  wait, metrics read across navigations and returned as a string (Firefox
  with `window.Array` deleted).

## 0.1.5

- A route carries the request the network manager reported (Chromium matches
  `Fetch.requestPaused` with `Network.requestWillBeSent`, as upstream), and
  network idle is computed from the requests in flight; see `playwright`
  0.2.2.
- `CorePage.unroute` and `CoreBrowserContext.unroute` take the handler to
  remove; `CorePage.removeRouteEntry` drops one without touching the engine's
  interception.
- `httpStatusText`, `isForbiddenHeader`, `applyHeadersOverrides` and
  `mergeHeaders` (moved here from `core_page.dart`) are ported from upstream's
  `network.ts`.
- `CoreFrameManager.waitForSignalsCreatedBy` and `SignalBarrier` (upstream's
  `frames.ts`), fed by Chromium's `Page.frameRequestedNavigation`, Firefox's
  `Page.linkClicked`/`navigationStarted` and WebKit's
  `willCheckNavigationPolicy`; `CorePage.inputActionEpilogue`. Firefox and
  WebKit abort the navigation that turned into a download.
- `CoreFrame.waitForNavigation`/`waitForNextNavigation` take `url` and `log`,
  and `CoreFrame.waitForURL` takes `waitUntil`.
- Chromium: the frame URL carries `urlFragment`, and the frame tree is read
  before the lifecycle events are enabled.
- WebKit: `WkPage.waitForInitialNavigation` (upstream's
  `_firstNonInitialNavigationCommitted`); the browser hands a page out after
  it.
- Firefox: a new execution context forgets the injected script of an old one
  with the same id.

## 0.1.4

- The registry knows the system packages each browser needs on Linux
  (upstream's `nativeDeps.ts`) and installs them with `apt-get`
  (`installDependencies`, behind `playwright install-deps`).
- The input helpers (`clickTarget`, `dblclickTarget`, `hoverTarget`,
  `tapTarget`) can check the hit target while the input happens, with
  upstream's hit target interceptor; see `playwright` 0.2.1.
- `install webkit` works on macOS 14: the CDN has no build of the current
  WebKit for it, and macOS 14 now gets r2251, as upstream's
  `revisionOverrides` (`mac14`, `mac14-arm64`) does. The override keys use
  upstream's host platform names, which the registry did not pass before.

## 0.1.3

- Throws `PlaywrightTimeoutException` (`playwright_protocol` 0.1.1), which is
  also a `TimeoutException` of `dart:async`.

## 0.1.2

- The browser's own `/favicon.ico` request, and any redirect it follows, no
  longer reaches the page's and the context's `request`, `response`,
  `requestfinished` and `requestfailed` events, and is aborted when routing
  is on, so no route handler sees it. This matches upstream's
  `frames.ts#requestStarted`. Firefox fetches the icon even headless, so a
  test that counted the requests of a navigation could see one more than it
  expected (`page-goto.spec.ts` "should work with Cross-Origin-Opener-Policy
  after redirect" failed this way on CI). A navigation to a `/favicon.ico`
  URL is still reported.

## 0.1.1

- Firefox: an action on a page whose content process crashed fails with
  `Target crashed` again. Juggler detaches the crashed page's target right
  after `Page.crashed`, and the session reported `Session closed` instead
  whenever the detach landed first; the crash now wins, as in upstream's
  `ffConnection.ts`.
- `Route.fulfill`, `continue_` and `abort` no longer fail when the request
  is already gone - cancelled, or its page closed and its session detached
  (Chromium's "Session with given id not found"). Upstream tolerates those
  protocol errors on all three engines; a route handler that did not await
  the call used to surface them as an unhandled error, with no stack, in
  whatever test was running. Chromium still reports an invalid status or an
  unsafe header, and an unknown abort code still throws.
- Registry: on Linux, Firefox and WebKit are downloaded for the host
  distribution (Ubuntu 22.04/24.04/26.04, Debian 12/13), as upstream does.
  Every Linux used to get the Ubuntu 22.04 build.
- WebKit rolled to r2364 (26.6). On Linux, r2333's web process crashed
  (`Target crashed`) on its compositor thread: Mesa's software EGL path
  copied a frame past the end of its 800x600 shared-memory buffer. Upstream
  hit the same compositor crash and fixed it by rolling to r2364
  (microsoft/playwright#42637). `Emulation.setAuthCredentials` takes a list
  of credentials from that revision on.
- WebKit: a new page gets the context's viewport and emulation before its
  target is resumed, as in upstream's `wkPage.ts`.

## 0.1.0

First release, extracted as the engine layer under `playwright`.

- Browser registry: resolve, download and verify Chromium, the Chromium
  headless shell, Firefox, WebKit and ffmpeg builds per platform, including
  the macOS WebKit build that matches the system version.
- Transport: the Playwright fd3/fd4 pipe model on Windows named pipes and
  POSIX FIFOs, plus a WebSocket transport.
- Chromium driver over Chrome DevTools Protocol, Firefox driver over Juggler,
  WebKit driver over the inspector protocol, each with frames, per-frame
  execution contexts, a network manager, input and dialogs.
- Flattened target tracking per engine, so pages opened by the page itself are
  adopted the same way as pages the API asked for.
- Console, page-error and crash events normalized to one shape across the
  three protocols.
- Injected selector engine: `text`, `label`, `role` and `internal:*` engines,
  ARIA role resolution and accessible-name computation, entering open shadow
  roots, and the `css` engine running upstream's `selectorEvaluator` with
  Playwright's CSS extensions.
- The accessibility tree and the aria snapshot, computed in the page by the
  same injected code on all three engines.
- US keyboard layout and macOS editing commands.
- Complete network model per engine: resource types, failure text, redirect
  chains, timings, sizes, remote address and TLS details, normalized across
  the three protocols.
- Route interception gained request overrides, a handler chain with
  `fallback`, and the per-engine error-code tables for `abort`.
- File input support (`DOM.setFileInputFiles`, `Page.setFileInputFiles`,
  `DOM.setInputFiles` plus WebKit's `grantFileReadAccess`) and file chooser
  interception.
- Downloads per engine, with a shared `CoreDownload` covering the three very
  different event shapes.
- Screenshot geometry computed once in document coordinates and translated
  per engine; `Page.printToPDF` on Chromium, read back over the `IO` stream.
- Hit-target testing in the injected script.
- Context emulation per engine: locale, timezone, colour scheme, reduced
  motion, forced colours, device scale factor, mobile, touch, offline, extra
  headers, HTTP credentials, geolocation and permissions - applied at the
  browser, context, pageProxy or page layer depending on what each engine
  wants.
- Touch dispatch per engine, and the permission name tables, which differ in
  size between the three.
- Promise results resolve on all three engines: `awaitPromise` on Chromium,
  `Runtime.callFunctionOn` on WebKit, Juggler's `Runtime.callFunction` on
  Firefox. Results go through upstream's evaluation serializer.
- Tracing in upstream's format (snapshotter, HAR tracer, instrumentation),
  and the per-engine screencast behind video recording and the trace
  filmstrip.
- WebSocket and worker events on the three engines, and the injected
  WebSocket mock behind `routeWebSocket`.
- Persistent contexts, `connectOverCDP`, per-context proxy, and browser
  processes that are taken down when the Dart process is interrupted.
- Firefox launches on recent macOS: `MOZ_APP_DATA` points away from
  `~/Library/Application Support`, which macOS refuses to builds that are not
  Mozilla's own, so the profile service no longer hangs the launch.


The API of this package is internal and will change without a major version
bump while the port matures.
