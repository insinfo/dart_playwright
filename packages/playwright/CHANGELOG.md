# Changelog

## Unreleased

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
- `setDefaultTimeout` / `setDefaultNavigationTimeout`. Navigations honor them
  on every page; a navigation now fails at its deadline even while the
  server has not answered yet.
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

## 0.1.0

First release. Milestone 2 of 5 of the port; see the README for what is
missing and when it is planned.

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
  `FrameLocator` complete.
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

- Uploads: `Locator.setInputFiles`, `Page.setInputFiles`, and `FileChooser`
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

### Known limitation

`page.evaluate` of an expression returning a promise resolves it on Chromium
and WebKit but not on Firefox: Juggler's `Runtime.evaluate` has no
`awaitPromise` flag and no equivalent command. Store the result on the page
and poll for it with `waitForFunction` when you need this on Firefox.

### Verified on

391 end-to-end parity tests run on Chromium, Firefox and WebKit, plus the
MCP protocol tests.
