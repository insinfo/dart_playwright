# Changelog

## 0.4.2

- A failed `expect` in a test that keeps a screenshot, trace or video is
  still a failure: the error is a `TestFailure` again, with the paths of the
  artifacts appended to its message, and keeps the original stack, so it
  points at the test's line. In 0.4.1 it became a `StateError` thrown from
  `fixtures.dart`, which the runner reported as an error. Other errors keep
  their stack too, and no longer read `Bad state: Bad state: ...`.
- The trace hint (docs and HTML report) is `dart run playwright show-trace
  <file>`, which exists from `playwright` 0.3.2 on, with
  `playwright_trace_viewer_ui` in the dev_dependencies.
- Requires `playwright` 0.3.2.

## 0.4.1

- `PlaywrightTestOptions.channel` and `launchOptions` (`LaunchOptions`:
  `args`, `executablePath`, `env`, `slowMo`, `proxy`...), upstream's
  `use: { channel, launchOptions }`: run the Chrome a CI runner already has
  instead of downloading Chromium.
- `trace` (`TraceMode.off`, `on`, `retainOnFailure`, `onFirstRetry`),
  `video` (`VideoMode.off`, `on`, `retainOnFailure`) and `screenshot`
  (`ScreenshotMode.off`, `on`, `onlyOnFailure`, the default and the old
  behavior), upstream's `use: { trace, video, screenshot }`. The files go
  under `artifactsPath/<test>-<engine>/`, into the HTML report as
  attachments, and a failure's message says where they are.
- No dependency on `image`, and through it `archive`: the PNG, JPEG and
  WebP decoders and the PNG encoder of the image comparator are
  package:image 4.13.1's (MIT), copied under `lib/src/third_party/image/`.
  Checked against the original on 236 images, pixel for pixel. That also
  ends the failure with an old `pubspec.lock` where `image` 4.11.0 met an
  `archive` older than 4.4.0.
- `args`, `crypto` and `path` are gone too, from `playwright_isomorphic`.
- Requires `playwright` 0.3.1.

## 0.4.0

- Requires `playwright` 0.3.0.
- Breaking: `PlaywrightTestOptions.viewport` defaults to 1280x720, upstream's
  `viewport` fixture; `viewport: null` leaves the page at the window's size.

## 0.3.0

- Requires `playwright` 0.2.4.
- Breaking: `toHaveAttribute(name, value)` takes the value as a required
  positional argument, `null` meaning "the attribute is present", so that
  `timeout` and `ignoreCase` can be passed per call as upstream does:
  `toHaveAttribute('disabled')` becomes `toHaveAttribute('disabled', null)`.
- The matchers are upstream's: failures are formatted by
  `formatMatcherMessage` (`expect(locator).toHaveText(expected) failed`,
  expected/received, diff, `Timeout:` and the call log), and each takes the
  options upstream's does (`timeout`, `ignoreCase`, `useInnerText`,
  `checked`, `indeterminate`, `visible`, `attached`, `enabled`, `editable`,
  `ratio`, `signal`...).
- New: `toHaveAccessibleErrorMessage`, `toContainClass`; `toHaveText`,
  `toContainText` and `toHaveClass` take lists; `toHaveURL` takes a
  predicate.
- `toMatchAriaSnapshot` is upstream's (`toMatchAriaSnapshot.ts`): the template
  is unshifted, a parse error fails at once, and the failure shows the diff
  and the call log.
- `ExpectError.matcherResult` (`MatcherResult`: name, expected, actual,
  message, pass, log, timeout, ariaSnapshot, diff, attachments), also on
  `toHaveScreenshot` failures.

## 0.2.1

- Requires `playwright` 0.2.3.
- `expect` assertions and `toHaveScreenshot` run the page's locator handlers
  before each check, as upstream's.
- `toHaveValues` follows a `<label>` to its `<select>`.

## 0.2.0

- Requires `playwright` 0.2.0, which this package re-exports: its
  `TimeoutException` is now `dart:async`'s, and Playwright's timeout error is
  `PlaywrightTimeoutException`. See the `playwright` 0.2.0 changelog.

## 0.1.0

First release on pub.dev.

### Custom fixtures

- `defineFixture(name, setUp, tearDown:, scope:)` declares a fixture. The
  object it returns is the typed key: `t.use(key)` returns `Future<T>`, with no
  cast and no code generation.
- `FixtureScope.test` (the default) and `FixtureScope.worker` (once per file
  and engine, torn down by `playwrightGroup`).
- Teardown runs in the reverse order of setup, **including when the test
  fails**.
- `FixtureContext` gives the built-in fixtures plus `use` and `onTeardown`, so
  one fixture composes with another.
- `defineOption(name, default)` and `option.overrideWith(value)` for option
  fixtures; `fixture.asAuto` for automatic ones. Both go in
  `PlaywrightTestOptions.fixtures`.

### storageState

- `StorageState(path:, logIn:, verify:, maxAge:)` logs in once and applies the
  state to every context, through `PlaywrightTestOptions.storageState`.
- Stale state is detected by an expired cookie in the file, by the file's age
  and by `verify`, which redoes the login once.

### test.step

- `step(title, body)` records a `before`/`after` pair as
  `Tracing.tracingGroup`, which the official viewer draws. The actions inside
  nest under the step, and steps nest within each other.
- `attach(name, body:, path:, contentType:)` hangs a file off the running
  step, in the trace and in the HTML report.

### Assertions

- New locator matchers: `toHaveCSS`, `toHaveId`, `toHaveJSProperty`,
  `toHaveValues`, `toBeInViewport`, `toHaveAccessibleName`,
  `toHaveAccessibleDescription`, `toHaveRole`, and `toMatchAriaSnapshot` on
  locators and pages.
- `expectPoll(function, matcher)` retries a function until the matcher holds.
- `.soft` on the assertion classes records the failure and fails the test at
  the end with all of them together.
- An invalid argument (a `toHaveValues` on a `<select>` without `multiple`)
  fails at once instead of waiting out the whole timeout.

### Snapshots and screenshots

- `expectSnapshot(value).toMatchSnapshot(path)` compares bytes or a string
  with a reference file, with `.not` and `.soft`. Images (`.png`, `.jpg`,
  `.webp`) go through a port of upstream's comparator: pixelmatch
  (`threshold`, default 0.2), `maxDiffPixels`, `maxDiffPixelRatio`, and the
  `ssim-cie94` comparator; `.txt` is diffed line by line; anything else is
  compared byte by byte.
- `toHaveScreenshot(path)` on `LocatorAssertions` and `PageAssertions` waits
  for two consecutive equal screenshots (animations disabled, caret hidden)
  and compares the stable one, as upstream's `expectScreenshot` loop does.
- A missing reference is written and the assertion fails, upstream's default;
  `PLAYWRIGHT_UPDATE_SNAPSHOTS` / `updateSnapshots:` (`all`, `changed`,
  `missing`, `none`) change it. Mismatches leave `-actual`, `-expected` and
  `-diff` images under `outputDir`.
- `getComparator`, `ImageComparatorOptions` and `ComparatorResult` are
  exported for direct use.

### Reports

- `dart run playwright_test:report [options] -- <dart test arguments>` runs
  `dart test` and writes an HTML report, a Playwright-shaped JSON
  (`--json`) and JUnit XML (`--junit`) from its `--file-reporter json:`
  stream; `--input` reports on a stream an earlier run wrote. The console
  output and the exit code stay `dart test`'s.
- `package:playwright_test/reporters.dart` exposes `DartTestParser`,
  `HtmlReporter`, `JsonReporter` and `JUnitReporter`. Steps, attachments and
  the failure screenshot reach the report through the
  `PLAYWRIGHT_REPORT_EVENTS` side file.

### Web server

- `PlaywrightWebServer.start(...)` starts the server that serves the app under
  test and `stop()` takes it down. Port-only and URL probes follow upstream's
  `webServer` plugin; `readyUrl` and `readyBody` add what upstream has no
  reason to: a wait that measures the dart2js build instead of the socket.
- Shutdown kills the whole process tree (`taskkill /T` on Windows, children
  first on POSIX) and does not return until the port is free.
- `reuseExistingServer` defaults to upstream's rule: reuse outside CI, refuse
  on CI.
- `playwrightGroup(..., webServer: ...)` starts one for the group and hands it
  to the bodies as `PlaywrightFixtures.webServer`, stopping it after the
  browsers close.

### Dart stack traces from the browser

- `translateDartStackTrace` / `DartSourceMapResolver` rewrite dart2js frames
  (`main.dart.js:4821:3`) to `main.dart:11:3` using the source map the
  compiler emits, folding runtime frames with `Trace.terse`.
- Source maps are cached per URL, and a missing or unreadable one degrades to
  the original trace with a note instead of failing.
- A failing `playwrightTest` gets the page's uncaught errors appended already
  translated. `PlaywrightTestOptions.translateDartStackTraces` turns it off.

### Foundation

What the items above are built on.

### Fixtures

- `playwrightTest(description, body, options:)` runs a body once per engine
  named in the options, each as its own `dart test` case.
- `playwrightGroup(description, body)` closes the browsers the group opened.
- `PlaywrightFixtures` carries `browserName`, `browser`, `context` and `page`.
  The browser is shared per file and engine; the context and page are created
  fresh for each test and closed after it.
- `PlaywrightTestOptions` carries `browsers`, `headless`, `viewport`,
  `locale`, `timezoneId`, `colorScheme`, `hasTouch`, `baseURL` and
  `artifactsPath`.
- A full-page screenshot is written when a test fails, and its path is added
  to the error.

### Assertions

All locator and page assertions retry until they pass or their timeout runs
out, and every one accepts `.not`.

- Locator: `toBeVisible`, `toBeHidden`, `toBeAttached`, `toBeEnabled`,
  `toBeDisabled`, `toBeEditable`, `toBeChecked`, `toBeFocused`, `toBeEmpty`,
  `toHaveText`, `toContainText`, `toHaveValue`, `toHaveAttribute`,
  `toHaveClass`, `toHaveCount`.
- Page: `toHaveTitle`, `toHaveURL`.
- API response: `toBeOK`.
- A failure reports both what was expected and what was last seen.

### Not included

This is a layer over `package:test`, not a runner: `dart test` keeps its CLI,
its console reporters, its filtering and its parallelism. Video and trace on
failure, projects, sharding and UI mode are not here; the README says why for
each.
