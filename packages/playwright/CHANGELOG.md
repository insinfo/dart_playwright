# Changelog

## 0.3.2

- `dart run playwright show-trace trace.zip`, upstream's `npx playwright
  show-trace`. The viewer stays a separate package, so this package still
  pulls no `package:web`: the command runs `playwright_trace_viewer_ui`'s
  `show_trace` when the project has it among its dev_dependencies, and
  otherwise says how to add it. Before, the command did not exist, although
  `playwright_test`'s docs told to use it.
- A Chromium popup is reported with its first real document (see
  `playwright_core` 0.1.10): `popup.url()` is its URL and its first
  `evaluate` no longer fails with "Execution context was destroyed".
- Requires `playwright_core` 0.1.10.

## 0.3.1

- `page.keyboard`, `page.mouse` and `page.touchscreen` calls are trace
  actions, as in upstream (`Page.keyboardPress`, `Page.mouseMove`,
  `Page.mouseClick`...), with DOM snapshots before and after. The mouse and
  touchscreen ones record where the pointer acted, which the viewer marks on
  the snapshot. Before, a trace of a drag showed nothing between the clicks.
- Depends on no third-party package: `args`, `path` and `meta` are gone (the
  first two come from `playwright_isomorphic`).
- Requires `playwright_core` 0.1.9.

## 0.3.0

Breaking: a context gets a 1280x720 viewport unless told otherwise, as
upstream's. `newContext()`, `newPage()` and `launchPersistentContext()` used
to leave the page at the size of the browser window; pass `viewport: null`
for that. The upstream `browsercontext-viewport` spec is ported and runs on
the three engines.

- `world: EvaluationWorld.utility` on `evaluate`, `evalOnSelector`,
  `evalOnSelectorAll` (page, frame and element handle), `JSHandle.evaluate`,
  `Locator.evaluate` and `Locator.evaluateAll` runs the function in the
  frame's utility world: same DOM, but none of the page's globals or
  patched prototypes. The upstream `page-evaluate-world` spec runs on the
  three engines.
- `viewport: null` with `deviceScaleFactor` or `isMobile` throws upstream's
  `"deviceScaleFactor" option is not supported with null "viewport"`.
- `screen` option on `newContext`, `newPage` and `launchPersistentContext`,
  and `DeviceDescriptor.screen` from upstream's descriptors (a breaking change
  for code that builds a `DeviceDescriptor` record itself).
- `tap()` throws `The page does not support tap. Use hasTouch context option
  to enable touch support.` on a context without `hasTouch`, as upstream's;
  it used to do nothing.
- `setViewportSize` keeps the context's `isMobile` and `deviceScaleFactor`.
- Touch emulation survives a full-page screenshot on Chromium.
- `defaultViewport` (1280x720) is exported.

## 0.2.4

The upstream `expect-*` and aria snapshot specs are ported
(`expect-boolean`, `expect-misc`, `expect-to-have-text`, `expect-timeout`,
`expect-matcher-result`, `page-aria-snapshot`, `page-aria-snapshot-json`,
`page-aria-snapshot-ai`, `to-match-aria-snapshot`...) and run on the three
engines; the port bugs they found are fixed.

- Locator and page assertions run as upstream's `frame.expect`: one check
  that ignores the deadline, then the `[0, 20, 50, 100, 100, 500]` backoff,
  with upstream's call log; locator handlers run within the deadline.
- `AbortController` / `AbortSignal`, which an assertion can be aborted with.
- `ariaSnapshot` and the new `ariaSnapshotJSON` on `Page` and `Locator` take
  `depth`, `boxes` and `mode` (`AriaSnapshotMode.ai`); `page.ariaSnapshot()`
  waits for the body until its timeout. The `ai` snapshot merges the iframes.
- `Locator.normalize()`.
- `aria-ref=` selectors resolve, also in child frames (`f3e2`).
- `APIResponse` keeps upstream's fetch log, which `toBeOK` prints.

## 0.2.3

The remaining upstream `tests/page` specs are ported (page-basic, evaluate,
init scripts, exposeFunction, console, dialogs, file chooser, screenshots,
JSHandle, frames, workers, locator handlers, strict mode, retargeting,
scrolling, `frameLocator()` any-frame...) and run on the three engines; the
port bugs they found are fixed.

- Errors carry the API name (`frame.evaluate: ...`, `page.exposeFunction:
  ...`) and the caller's stack, as upstream's.
- `JSHandle.toString()` is upstream's preview (`JSHandle@object`, `[1, 2, 3]`,
  `{a: 1}`, `[empty x 3, 1]`, `Symbol(foo)`...); `getProperty` does not await
  a promise; handles can be passed between same-origin frames, and a handle
  from another context is refused with upstream's message.
- `Frame.frameElement()` works across frames and throws for a detached frame;
  `evaluateHandle` takes a script (`const x = ...; x`); `framenavigated`
  fires for same-document navigations.
- `Worker.evaluate`/`evaluateHandle` take `arg`; worker handles work without
  a frame. On Firefox and WebKit a page's workers go away when it navigates;
  on Chromium their requests are reported with the right frame and the extra
  HTTP headers.
- Strict mode violations list each element with `aka <locator>`.
- `addScriptTag`/`addStyleTag` throw when the page's Content Security Policy
  blocks the tag.
- `ElementHandle.scrollIntoViewIfNeeded` takes `timeout`, waits for the
  element to be stable and laid out, fails for a detached element and scrolls
  `display: contents` elements; `Locator.scrollIntoViewIfNeeded` does the
  same.
- Actions wait for the element to keep the same box over two consecutive
  animation frames, as upstream's stable check, instead of comparing two
  polls: a slow machine no longer lets a moving element pass as stable.
- Clicking a `display: contents` element works; on Firefox the click scrolls
  once, to a whole pixel; retries after a hit-target miss wait upstream's
  backoff and log `retrying click action` / `waiting 500ms`.
- `ElementHandle.inputValue` and `Locator.selectText` follow a `<label>` to
  its control.
- Locator handlers log upstream's lines (`locator handler has finished,
  waiting for ... to be hidden`); the page has `window.builtins`.
- `Page.screenshot` takes `timeout` and reports the font wait in its call
  log; `type` defaults from the path's extension (`.jpg`, `.webp`) and
  upstream's validation messages are used.
- Media emulation defaults to upstream's values when nothing is asked for:
  `prefers-color-scheme: light`, `prefers-reduced-motion: no-preference`
  and `forced-colors: none`, instead of the operating system's preference.
- `emulateMedia` validates its values; `page.title()` during a navigation
  answers instead of failing; `waitForEvent('dialog')` works on the context;
  `waitForFileChooser` follows the default timeout and gives every watcher the
  same `FileChooser`; `ConsoleMessage` is the same object on page, context and
  worker, and its `toString()` is its text.
- Network:
  - `Response.headers()` joins repeated headers as upstream's `RawHeaders`;
  - `allHeaders()`/`headersArray()` return the raw headers on the three
    engines, and `sizes()` reports header and body sizes;
  - `fromServiceWorker()` works on Firefox and WebKit;
  - `finished()` completes after `requestfinished` is emitted;
  - `body()` of an evicted response is fetched again (Chromium);
  - `route.request()` is the same object the page events carry;
  - a navigation aborted by a route emits `requestfailed` before `goto`
    throws;
  - `route.fetch` times out with `route.fetch: Timeout Nms exceeded`;
  - `page.frame(url:)` takes a glob;
  - an internationalized host in a glob matches its punycode form;
  - the cache is off while requests are intercepted;
  - the context reports the requests of a popup before the `page` event.

## 0.2.2

Network interception and the network events now behave as upstream's; the
upstream specs `page-route`, `page-request-continue`/`-fallback`/`-fulfill`/
`-intercept`, `page-network-request`/`-response`/`-sizes`/`-idle`,
`page-event-request`/`-network`, `interception`, `network-post-data`,
`page-set-extra-http-headers` and `page-wait-for-request`/`-response` are
ported and run on the three engines.

- The `Request` a route handler gets is the same one the page's network events
  report, so `route.request()` has its frame, `isNavigationRequest()`,
  `response()`, `redirectedTo()` and the overrides of `continue_`/`fallback`.
  On Firefox its headers are no longer empty.
- `Request.headers()` and `Response.headers()` lower-case the header names,
  as upstream. Code that read `headers()['User-Agent']` must read
  `headers()['user-agent']`.
- `networkidle` works on Firefox and WebKit, and on all engines it is
  upstream's: 500ms without requests in the frame and its subframes, not
  counting an open `EventSource`.
- `Page.route` and `BrowserContext.route` take `times`, and `unroute` takes
  the handler to remove. Each handler is matched against the URL that the
  handlers before it rewrote with `fallback(url:)`.
- A route method called a second time throws `Route is already handled!`;
  `continue_` refuses a URL with another scheme and keeps the headers a page
  cannot set (`cookie`, `host`, `sec-*`...); `fulfill` allows a cross-origin
  request by default (`access-control-allow-origin`), uses the standard
  status text, and keeps the body of an error response for `body()`.
- Chromium: redirects of a routed request are no longer routed again, and
  keep the headers `continue_` set; the CORS preflight of a routed request is
  answered by Playwright; the preflight is not reported as a request; binary
  and multipart post data is read whole; dedicated workers' requests are
  reported and can be routed.
- WebKit: `fulfill` with a redirect status throws, and the default content
  type is `text/plain`.
- `Response.body()` waits for the response to finish, throws for a redirect,
  and says when the page navigated away; `Request.response()` waits for the
  response; `Response.ok()` is true for status 0; `Request.sizes()` throws for
  a failed request; `postDataJSON()` reads form bodies and throws upstream's
  message for invalid JSON.
- `waitForRequest`/`waitForResponse` use the page's default timeout
  (`Duration.zero` waits forever), throw `PlaywrightTimeoutException` with the
  URL in the log, and accept an async predicate. `page.waitForEvent` of
  `request`, `response`, `requestfinished` and `requestfailed` returns the
  public objects.

Navigation and waits also follow upstream; the specs `frame-goto`,
`page-history`, `page-navigation`, `page-event-load`,
`page-click-during-navigation`, `page-wait-for-load-state`/`-navigation`/
`-url` and `page-autowaiting-basic`/`-no-hang` are ported.

- `click` and `press` wait for the navigation they start to commit, as
  upstream's `waitForSignalsCreatedBy`: code that clicked a link and then
  read the page no longer sees the old one. A download that a click starts
  does not hold the click. `noWaitAfter: true` on `click` and `press`
  returns as soon as the input is dispatched, as upstream's option.
- `waitForNavigation` takes `url` (a glob, `RegExp` or predicate) and
  `waitForURL` takes `waitUntil`. A timeout of `waitForURL` throws
  `PlaywrightTimeoutException`, and the errors of both carry upstream's call
  log (`waiting for navigation to "..." until "load"`, `navigated to "..."`).
- `page.waitForEvent` returns the public objects for `popup`, `console`,
  `download`, `frameattached`/`-navigated`/`-detached`, `pageerror`,
  `websocket` and `worker`, and `context.waitForEvent` for `page`,
  `console`, `request`... Before, `waitForEvent('popup')` never completed.
- Chromium: `page.url()` keeps the `#fragment` after a reload, and
  `waitForLoadState` resolves on a page that loaded before Playwright
  attached to it (a `noopener` popup, `context.newPage()`).
- The page's `load` event fires before `waitForLoadState('load')` returns.
- The `goto` timeout message says `waiting until "load"`, as upstream.
- Error messages start with the name of the call that failed, as upstream's:
  `page.goto: Timeout 30000ms exceeded.`, `locator.click: ...`. Code that
  compared a whole message must expect the prefix.
- WebKit: a new page or popup is handed out once its first real document
  commits, as upstream; before, `waitForLoadState` could resolve on the
  initial empty document and `popup.url()` be `''`.
- Firefox: after a navigation that moves the page to another process (a
  `reload` that cancels a pending POST), the selectors work again; the
  execution context ids Juggler reuses no longer look already set up.

## 0.2.1

- `dart run playwright install-deps [browsers]` installs the system packages
  the browsers need on Linux with `apt-get`, as `npx playwright install-deps`
  does, so Linux no longer needs Node.js for it. `--dry-run` lists what is
  missing, and `install --with-deps` downloads the browsers and installs
  their packages in one step. Ubuntu 22.04, 24.04 and 26.04, Debian 12 and
  13; other Linuxes get the Ubuntu 24.04 list, as upstream.
- `click`, `dblclick`, `hover`, `tap`, `check` and `uncheck` check that the
  input lands on the element while it happens, as upstream's hit target
  interceptor does. The check before moving the mouse was already there; it
  missed the page changing under the pointer, a `:hover` rule that moves the
  button or a menu that opens over it, and the click went to whatever was
  there. Now the page does not get that input, the call log says what
  intercepted it, and the action is retried. `force: true` skips the check.

## 0.2.0

### Breaking: `TimeoutException` is `dart:async`'s

Importing `package:playwright/playwright.dart` and `dart:async` together no
longer clashes on `TimeoutException`, so `hide TimeoutException` is not needed
any more.

- Playwright's timeout error is now `PlaywrightTimeoutException`. It is still
  a `PlaywrightException`, and it also implements the `TimeoutException` of
  `dart:async`.
- The name `TimeoutException` exported by this library is now `dart:async`'s
  own class. `on TimeoutException catch (e)` keeps catching every Playwright
  timeout, and now also catches a `Future.timeout` that ran out.
- What breaks: through the `TimeoutException` type, `message` is a
  `String?` and the timeout is `duration`, as in `dart:async`. Code that read
  `e.timeout`, used `e.message` as a non-null `String`, or built
  `TimeoutException(message, timeout: ...)` should switch to
  `PlaywrightTimeoutException`, which keeps `timeout` and a non-null
  `message`.
- A `try` that catches `TimeoutException` before `PlaywrightException` now
  takes the Playwright timeouts in the first clause; put the Playwright
  clause first to keep them apart.

## 0.1.2

- `Keyboard`, `Mouse` and `Touchscreen`, the types of `page.keyboard`,
  `page.mouse` and `page.touchscreen`, are exported from
  `package:playwright/playwright.dart`. A helper can now take one as a
  parameter; before, the type had no public name.

## 0.1.1

- Screenshots on one page run one at a time, as upstream's `Screenshotter`
  queue does. `Page.screenshot`, `Locator.screenshot` and
  `ElementHandle.screenshot` started together used to interleave: one
  scrolled the page or resized the view (`captureBeyondViewport`) between
  another's measuring and its capture, which then came out blank.

## 0.1.0

First release on pub.dev.

### `Page.url()` is synchronous

- **Breaking:** `Page.url()` returns `String`, not `Future<String>`, as
  upstream's `page.url()`. It reads the URL the main frame tracks instead of
  evaluating `window.location.href` in the page, so a call left pending while
  the page closed no longer surfaces later as an unhandled "User initiated
  close". Existing `await page.url()` still compiles.

### Navigation returns the `Response`

- `page.goto`, `frame.goto`, `page.reload`, `page.goBack`,
  `page.goForward`, `page.waitForNavigation` and `frame.waitForNavigation`
  return `Future<Response?>`: the main resource's response (the last one of
  a redirect chain), or null when the navigation loads nothing from the
  network (`about:blank`, a `data:` URL, an anchor or `history.pushState`).
  `goBack`/`goForward` also return null when there is no entry to go to
  (they used to return `bool`). `reload`, `goBack` and `goForward` take
  `timeout`; `frame.goto` takes `referer`.
- A navigation fails as soon as the engine says so, as upstream: the main
  resource cannot be loaded (connection refused, a 204, a bad certificate),
  another navigation replaces it (`Navigation to "..." is interrupted by
  another navigation to "..."`), the frame detaches (`Frame was detached`),
  the page closes, or the page crashes (`Page crashed`;
  `Navigation failed because page crashed!` from `waitForNavigation`).
  `page.waitForEvent` also stops when the page crashes or closes.
- `goto` refuses a `referer` that contradicts one set with
  `setExtraHTTPHeaders`, and uses the header's when it gives none.
- `setContent` waits for the lifecycle event of the new content (its images
  and stylesheets), not for `document.readyState`.
- WebKit cross-site navigations, which move the page to another web process
  (a provisional target), complete; so does a `Cross-Origin-Opener-Policy`
  navigation.

### Browser, BrowserType

- `browser.newPage(...)`: a page in a context of its own, closed with the
  page; `newPage` on that context throws `Please use browser.newContext()`.
- `browser.browserType()`, `browser.onContext`, `browserType.executablePath()`.
- `browser.startTracing({page, path, screenshots, categories})` /
  `stopTracing()` (Chromium performance trace; the other engines throw
  `Tracing is only available in Chromium`, as upstream).
- `browser.newBrowserCDPSession()` and `context.newCDPSession(page)`, with a
  public `CDPSession` (`send`, `on`, `detach`). Chromium only.
- `newContext`/`newPage` take `storageState` (map or JSON file path),
  `ignoreHTTPSErrors` and `serviceWorkers: 'allow' | 'block'`;
  `launchPersistentContext` takes the last two as well.

### BrowserContext

- `browser()`, `backgroundPages()` (always empty, as upstream),
  `serviceWorkers()`, `onServiceWorker`, `waitForServiceWorker` (Chromium).
- `grantPermissions(permissions, origin:)`, `clearPermissions()`,
  `setOffline`, `setGeolocation`, `setExtraHTTPHeaders`, `setHTTPCredentials`
  at runtime, on the three engines. Chromium now honors `httpCredentials`
  (it silently ignored them before).
- `setDefaultTimeout` / `setDefaultNavigationTimeout`, honored by every
  page's locators, waits and navigations; a navigation now fails at its
  deadline even while the server has not answered yet.
- `cookies(urls)` filters by URL; `clearCookies(name:, domain:, path:)`
  takes String or RegExp filters.
- `storageState({path, indexedDB})` also collects origins whose pages are
  already closed, and IndexedDB; `setStorageState(state)`.
- `routeFromHAR(har, {url, notFound, update, updateContent, updateMode})`,
  shared through `HarRouter`.
- `route(..., times:)`, `unrouteAll(behavior: 'wait' | 'ignoreErrors')`.
- Events `onWebError`, `onPageClose`, `onPageLoad`, `onFrameAttached`,
  `onFrameDetached`, `onFrameNavigated`, `onBackgroundPage` (never fires).
- `context.request` now uses the context's `baseURL`, extra headers,
  credentials, user agent and `ignoreHTTPSErrors`.

### Network

- `Request.frame()` (was `UnimplementedError`), `serviceWorker()`,
  `existingResponse()`; `Response.frame()`, `httpVersion()`.
- `route.fallback(url:, method:, headers:, postData:)`, `route.fetch(...)`,
  `route.fulfill(path:, response:)`.

### Page

- `page.routeFromHAR(...)`, `page.close(runBeforeUnload:, reason:)` (without
  `runBeforeUnload` Chromium no longer runs `beforeunload` on close, as
  upstream, and every engine waits for the page to be gone), and
  `waitForRequest`/`waitForResponse(url:)` with a glob or a RegExp.

### APIRequest

- Every verb takes `failOnStatusCode`, `maxRedirects`, `maxRetries`,
  `ignoreHTTPSErrors` and `multipart`. Redirects are followed by hand, so
  `Set-Cookie` on a redirect is kept.
- `APIRequestContext.storageState({path})`, `dispose(reason:)`; a standalone
  context keeps a cookie jar of its own and takes `storageState`,
  `httpCredentials`, `userAgent`, `proxy`, `failOnStatusCode` and
  `maxRedirects`.
- `APIResponse.serverAddr()`, `securityDetails()`, `timing()`; reading the
  body after `dispose()` throws.

### Worker, Selectors

- `worker.onConsole`, for dedicated and service workers.
- `playwright.selectors.register(name, script)` (custom engines) and
  `playwright.selectors.setTestIdAttribute`. The core selector builders are
  no longer exported as `Selectors` from `package:playwright`.

### Codegen

- `playwright codegen` takes upstream's browser and context options:
  `-b/--browser` (with the `cr`, `ff` and `wk` aliases), `--channel`,
  `--device`, `--viewport-size`, `--lang`, `--timezone`, `--color-scheme`,
  `--geolocation`, `--user-agent`, `--http-credentials`, `--proxy-server`,
  `--proxy-bypass`, `--user-data-dir`, `--ignore-https-errors`,
  `--load-storage`, `--block-service-workers`, `--save-storage`, `--save-har`,
  `--save-har-glob`, `--save-trace` and `--timeout`. The generated header
  carries them, as upstream's does, in every target language.
- `--ignore-https-errors`, `--load-storage` (the file path, which
  `newContext(storageState:)` reads) and `--block-service-workers` reach the
  session's context; `--save-har` also blocks service workers, as upstream, so
  their requests land in the HAR.
- **Breaking:** `codegen --timeout` is now upstream's timeout in milliseconds:
  the context's default for actions and navigations
  (`setDefaultTimeout`/`setDefaultNavigationTimeout`), and no timeout at all
  when it is absent or 0. The session deadline it used to be is the
  `PWTEST_CLI_EXIT_AFTER_TIMEOUT` environment variable, as upstream, and
  `runCodegen(timeout:)` is now `runCodegen(exitAfter:)`; `runCodegen` takes
  an `OpenOptions` instead of `browserName`.
- `--device` expands to `devices['iPhone 13']` in the Dart code and to
  `...devices['iPhone 13']` / `**playwright.devices[...]` /
  `playwright.Devices[...]` in the others: `installDeviceDescriptors()`
  (exported by `package:playwright/recorder.dart`, called by
  `RecorderCollection`) fills the generators' device table from `devices`.
- The Dart generator prints the context options: the library flavour passes
  them to `newContext`, the test flavour puts the ones it can in
  `PlaywrightTestOptions` and otherwise creates its own context from
  `t.browser`. A HAR recorded with `--save-har` is replayed with
  `routeFromHAR`, as upstream's generators do.
- The session now ends when its last page closes, as upstream; storage, trace
  and HAR are saved before the browser goes.

### Action options, call log and drag

- `trial` on `click`, `dblclick`, `hover`, `tap`, `check`, `uncheck`,
  `setChecked`, `dragTo` and `dragAndDrop` (Page, Frame, Locator and
  ElementHandle, as upstream lists them): the actionability checks run, the
  input does not.
- `modifiers` on `click`, `dblclick`, `hover` and `tap`: only those keys are
  held during the action, and the ones held before are restored.
- `position` on `check`, `uncheck` and `setChecked`; `steps` on
  `Locator`/`ElementHandle` `click` and `dblclick`, and on `dragTo` and
  `dragAndDrop`. A drag now moves to the target in `steps` moves (one by
  default) instead of a fixed six.
- Action and wait timeouts carry upstream's `Call log:` (`waiting for
  locator(...)`, `locator resolved to ...`, `attempting click action`,
  `<div>…</div> intercepts pointer events`, `N × retrying ...`), and so does
  an `ElementNotAttachedError` raised while waiting.
- Chromium drives HTML5 drag-and-drop the way upstream does
  (`Input.setInterceptDrags` and `Input.dispatchDragEvent`): the drag events,
  Escape to cancel and a custom `dataTransfer` now behave as on the other
  engines.
- Clicking an `ElementHandle` of a text node works, and an action point in a
  quirks-mode document (no doctype) is no longer taken for off-screen.

### Page, Frame and handles: the rest of upstream's surface

- `Page` selector conveniences now cover upstream's full list and all go
  through the main frame's auto-waiting locator path: `check`, `uncheck`,
  `setChecked`, `focus`, `selectOption`, `dispatchEvent`, `dragAndDrop`,
  `textContent`, `innerText`, `innerHTML`, `inputValue`, `getAttribute`,
  `isVisible`, `isHidden`, `isEnabled`, `isDisabled`, `isEditable`,
  `isChecked`, plus `querySelector`/`querySelectorAll`/`evalOnSelector`/
  `evalOnSelectorAll` (upstream's `$`, `$$`, `$eval`, `$$eval`). `click`,
  `dblclick`, `hover`, `fill`, `tap`, `press` and `type` gained `timeout`,
  `strict` and `force`, and now wait for actionability like the frame's.
- `Page`/`Frame`: `addScriptTag`, `addStyleTag`; `evaluate`/`evaluateHandle`
  take `arg:`. `Frame` gained `setChecked`, `tap`, `setInputFiles`,
  `dragAndDrop` and `waitForTimeout`.
- `Page.emulateMedia` (media, colorScheme, reducedMotion, forcedColors,
  contrast), `viewportSize()`, `bringToFront()`, `requestGC()` on all three
  engines.
- `Page.setDefaultTimeout` / `setDefaultNavigationTimeout`, read by every
  locator, action and navigation of the page.
- `Page.consoleMessages`, `pageErrors`, `requests` (with `filter:
  since-navigation|all`) and `clearConsoleMessages`/`clearPageErrors`: the
  page keeps the last 200/200/100 from the moment it is created.
- `Page.addLocatorHandler` / `removeLocatorHandler`.
- `Page.pause()` (returns at once: there is no inspector), `localStorage`,
  `sessionStorage` (`WebStorage`), `request`, `onDialogClosed`.
- `ElementHandle`: `querySelector`, `querySelectorAll`, `evalOnSelector`,
  `evalOnSelectorAll`, `waitForSelector`, `waitForElementState`, `check`,
  `uncheck`, `setChecked`, `dblclick`, `hover`, `tap`, `press`, `type`,
  `selectOption`, `selectText`, `setInputFiles`, `dispatchEvent`,
  `screenshot`. `click`/`fill`/`focus` are now trusted, actionability-checked
  input instead of DOM calls; a handle whose element left the DOM throws
  `ElementNotAttachedError`.
- `JSHandle`: `evaluateHandle`, `jsonValue`, `asElement`, `getProperty`;
  `evaluate` takes `arg:`. A primitive result is a `PrimitiveJSHandle`.
- `Dialog.page()`, `Download.page()`, `Download.createReadStream()`,
  `ConsoleMessage.page()`, `ConsoleMessage.timestamp()`.
- `Locator.describe()`, `description()`, `allInnerTexts()`,
  `allTextContents()`; `Locator.evaluate` takes `arg:`.
- `Locator.locator()` and `FrameLocator.locator()` accept a `Locator` as
  well as a selector string (upstream's `string | Locator`): under a locator
  the inner one is resolved inside each match (`internal:chain`).

### Launch, recording and scripting

- `launchPersistentContext`, `connectOverCDP` (Chromium), and the launch
  options `channel`, `executablePath`, `env`, `downloadsPath`, `tracesDir`,
  `timeout`, `slowMo`, `chromiumSandbox`, `firefoxUserPrefs`,
  `ignoreDefaultArgs`/`ignoreAllDefaultArgs`, `extensionPaths` and
  `handleSIGINT`/`handleSIGTERM`/`handleSIGHUP`; `proxy` per launch and per
  context; `baseURL` with upstream's URL globs.
- `context.tracing` (`start`, `startChunk`, `stopChunk`, `stop`, `group`,
  `groupEnd`) writes upstream's trace format, with DOM snapshots, the
  screencast filmstrip and the Dart sources, which `npx playwright
  show-trace` and `playwright_trace_viewer_ui` open.
- Video recording (`recordVideo`, `page.video()`) and HAR recording
  (`recordHar`).
- `WebSocket` events, `routeWebSocket`, and `Worker` on the three engines.
- `addInitScript`, `exposeFunction`/`exposeBinding`, `Clock`, and `Coverage`
  (Chromium only, as upstream).
- `page.accessibilitySnapshot()` and `ariaSnapshot()`, computed in the page
  so the three engines agree.
- Playwright's CSS extensions (`:has-text()`, `:visible`, `:nth-match()`, the
  layout selectors and the rest) in the `css` engine, which pierces open
  shadow roots like the other engines.
- Screenshots with `mask`, `maskColor`, `caret`, `animations`, `style` and
  `omitBackground`.
- `dart run playwright codegen`, which records what you do in the browser
  and prints the code, in Dart by default.

### Foundation

What the items above are built on.

### Browsers

- Launch Chromium, Firefox and WebKit from Dart, with no Node.js driver.
- `dart run playwright install` / `list` to download and inspect browser
  binaries.
- `Browser.newContext(viewport:, userAgent:)`, `contexts()`, `isConnected()`,
  `version()`, `onDisconnected`.

### Pages, frames and locators

- `Page`: navigation with `waitUntil` and `timeout`, `reload`, `goBack`,
  `goForward`, `setContent`, `content`, `url`, `title`, `screenshot`,
  `evaluate`, `evaluateHandle`, `setViewportSize`, `setExtraHTTPHeaders`.
- Waiters: `waitForSelector`, `waitForLoadState`, `waitForNavigation`,
  `waitForURL`, `waitForFunction`, `waitForRequest`, `waitForResponse`,
  `waitForPopup`, `waitForConsoleMessage`, `waitForDialog`, `waitForEvent`,
  `waitForTimeout`.
- `Frame` with ~45 methods and its own execution context per frame;
  `FrameLocator` complete. On Chromium an out-of-process (cross-origin)
  iframe is a frame of the page too, driven through its own CDP session, as
  upstream's `FrameSession`.
- Inside an iframe, the click point and `boundingBox` come from the engine's
  content quads, so an iframe with a CSS `transform` or in another origin
  gets the right coordinates.
- `Locator` with composition (`first`, `last`, `nth`, `filter`, `and`, `or`,
  `visible`, `all`), actions, state, evaluation and `waitFor`.
- `getByRole`, `getByText`, `getByLabel`, `getByPlaceholder`, `getByAltText`,
  `getByTitle`, `getByTestId` on `Page`, `Frame`, `Locator` and `FrameLocator`.
- Auto-waiting actionability: `visible`, `stable`, `enabled`, `editable` and
  `receivesEvents` (hit-target testing, so an element covered by another is
  not clicked), retried until the timeout, with `force` and `strict`.
- `Mouse` and `Keyboard` dispatching trusted protocol input, including macOS
  editing commands on WebKit.

### Events

- `Page`: `onClose`, `onLoad`, `onDomContentLoaded`, `onFrameAttached`,
  `onFrameNavigated`, `onFrameDetached`, `onRequest`, `onResponse`,
  `onRequestFinished`, `onRequestFailed`, `onConsole`, `onPageError`,
  `onPopup`, `onCrash`, `onDialog`.
- `BrowserContext`: `onPage`, `onClose`, `onConsole`, `onPageError`,
  `onDialog`, `onRequest`, `onResponse`, `onRequestFinished`,
  `onRequestFailed`, `waitForPage`, `waitForConsoleMessage`.
- A dialog nobody is watching is dismissed automatically, as upstream does.
- Every waiter gives up on timeout, on the target closing and — on a page — on
  the page crashing.

### Network

- `page.route` / `unroute` / `unrouteAll`, with `Route.continue_` (including
  URL, method, header and body overrides), `fallback` into the next matching
  handler, `fulfill` (status, headers, body, `json`, `contentType`) and
  `abort` with the documented error codes.
- `Request`: `resourceType`, `isNavigationRequest`, `failure`, `response`,
  `redirectedFrom`/`redirectedTo`, `allHeaders`/`headersArray`/`headerValue`,
  `postData`/`postDataBuffer`/`postDataJSON`, `timing`, `sizes`.
- `Response`: `headers`, `allHeaders`, `headersArray`, `headerValue`,
  `headerValues`, `serverAddr`, `securityDetails`, `fromServiceWorker`,
  `finished`, `body`/`text`/`json`.
- `APIRequestContext`: `playwright.request.newContext()` for standalone HTTP,
  and `context.request` sharing the browser context's cookie jar both ways.

### Artifacts

- Uploads: `setInputFiles` on `Page`, `Frame`, `Locator` and `ElementHandle`,
  and `FileChooser.setFiles`, taking file paths, in-memory `FilePayload`s
  (up to 50MB) or a directory for a `webkitdirectory` input; plus `FileChooser`
  with `Page.onFileChooser` / `Page.waitForFileChooser`.
- Downloads: `Download` with `path`, `saveAs`, `failure`, `cancel`, `delete`;
  `Page.onDownload`, `Page.waitForDownload`, `BrowserContext.onDownload`, and
  the `acceptDownloads` / `downloadsPath` context options.
- Screenshots with `type`, `quality`, `fullPage`, `clip` and `scale`, plus
  `Locator.screenshot` capturing exactly the element's box.
- `Page.pdf` on Chromium, with paper formats, margins, header and footer
  templates and page ranges.

### Storage

- `cookies`, `addCookies`, `clearCookies`, `storageState` with cookies and
  per-origin localStorage.

### Emulation

- Context options: `locale`, `timezoneId`, `colorScheme`, `reducedMotion`,
  `forcedColors`, `deviceScaleFactor`, `isMobile`, `hasTouch`, `offline`,
  `extraHTTPHeaders`, `httpCredentials`, `geolocation` and `permissions`.
- `Page.touchscreen`, `Page.tap` and `Locator.tap`, which need
  `hasTouch: true`.
- A `devices` catalogue of ready-made presets, and `setTestIdAttribute`.

### Evaluation

`page.evaluate` of an expression returning a promise resolves it on all three
engines: Chromium through `awaitPromise`, WebKit through
`Runtime.callFunctionOn`, Firefox through Juggler's `Runtime.callFunction`.
Return values go through upstream's serializer (`NaN`, `Date`, `RegExp`,
cycles), and so do arguments, on `evaluate`/`evaluateHandle` of `Page`,
`Frame`, `JSHandle` and `Locator`, `evalOnSelector(All)`, `waitForFunction`
and `dispatchEvent`'s `eventInit`:

- `null` is JavaScript's `null`; the new constant `undefined` (type
  `JSUndefined`) is its `undefined`. Leaving `arg` out, or passing `null` as
  the whole argument, calls the function with `undefined`. Both come back as
  `null`, as in upstream's Java, .NET and Python clients.
- `NaN`, the infinities and `-0.0`, `DateTime` (`Date`), `Uri` (`URL`),
  `RegExp`, `BigInt` (`bigint`), `EvaluatedJsError` (`Error`), the
  `dart:typed_data` lists (typed arrays) and `ByteBuffer` (`ArrayBuffer`)
  survive the trip both ways; lists and maps keep shared and cyclic
  references. A `Map` with non-`String` keys and a `Set` arrive as empty
  objects, which is what upstream does with a JavaScript `Map`/`Set`.
- A `JSHandle`/`ElementHandle` anywhere inside the argument arrives as the
  object it points at; one from another context fails with upstream's
  `JSHandles can be evaluated only in the context they were created!`, a
  disposed one with `JSHandle is disposed!`.
- A value that cannot be serialized (a closure) throws `Attempting to
  serialize unexpected value at position "a.b[1]"`; a result nested too
  deep for the engine throws `Cannot serialize result: object reference
  chain is too long.`.
- **Breaking:** `Page`/`Frame.waitForFunction` take `arg:` and return a
  `JSHandle` to the truthy value (which may be `window`) instead of the
  value; use `jsonValue()` for the value. The predicate is polled in the
  page, on every animation frame unless `polling:` is given.
- **Breaking:** `ElementHandle.ownerFrame()` is asynchronous and asks the
  engine for the frame of the node's document, as upstream: a node adopted
  by another frame's (or a popup's) document reports that frame.

### Verified on

The parity suite, including ports of upstream's `locator-*`, `selectors-*`,
`page-*` and `elementhandle-*` specs, runs on Chromium, Firefox and WebKit,
on Linux, Windows and macOS, plus the MCP protocol tests.
