# Changelog

## 0.1.3

What the other packages of this repository used from third-party packages,
so none of them depends on those any more:

- `path.dart`: package:path 1.9.1, copied (BSD-3-Clause).
- `args.dart` and `command_runner.dart`: package:args 2.7.0, copied
  (BSD-3-Clause).
- `sha1.dart`: the SHA-1 of package:crypto 3.0.8, copied (BSD-3-Clause).
- `yaml.dart`: package:yaml 3.1.3 (MIT) with the source_span,
  string_scanner, term_glyph and the bit of collection it uses, copied.
- `zip.dart`: a zip reader (stored and deflated entries, zip64, Unix modes
  and symlinks) and writer of its own, with the names package:archive used
  (`ZipDecoder`, `ZipEncoder`, `Archive`, `ArchiveFile`) and a `ZipWriter`
  that streams. Deflate is `dart:io`'s zlib on the VM; in the browser,
  entries are inflated in pure Dart and written stored.

The copies live under `lib/src/third_party/`, each with its license, and
only their package imports were rewritten.

## 0.1.2

- `renderAriaSnapshotAsYaml` and the YAML escaping of upstream's `yaml.ts`
  (`aria_snapshot_renderer.dart`), used to render the `ai` aria snapshot after
  the frames are merged.
- `urlMatches` keeps a `data:` or `about:` URL as written, as WHATWG `URL`
  does, instead of percent-encoding it.

## 0.1.1

- `urlMatches` converts an internationalized host to punycode (RFC 3492)
  before comparing, as upstream's URL parsing does, so a glob written with
  `例子.测试` matches the request for `xn--fsqu00a.xn--0zwm56d`.

## 0.1.0

First release: the isomorphic layer of Playwright, in pure Dart.

Port of `packages/isomorphic` from upstream. It holds code that has to be able
to run in two places at once -- compiled to the web and in the VM -- so it
imports only `dart:convert`, and never `dart:io`, `dart:html` or
`package:web`. Today its users are the recorder (`playwright codegen`) and the
engine layer; the trace viewer packages do not depend on it.

### What is in it

- `locatorGenerators`, `locatorParser` and `locatorUtils`: an internal selector
  into the idiomatic locator of each language, and back.
- `selectorParser`, `cssParser` and `cssTokenizer`. These were not ported
  before: what existed was a translation into JavaScript inside a Dart string,
  which only runs inside the page. `parseSelector` needs `parseCSS` to tell a
  selector from a locator expression, which is what makes the reverse path
  work.
- The `codegen/` framework and the generators for JavaScript, Python, Java,
  C# and JSONL.
- A Dart generator, which upstream does not have because there is no official
  Dart binding. It emits code for `package:playwright` and
  `package:playwright_test`, with a header carrying the context options the
  session ran with (in `newContext`, or in `PlaywrightTestOptions` where they
  fit) -- `ignoreHTTPSErrors`, `storageState` and `serviceWorkers` included --
  and `routeFromHAR` replaying a HAR the session recorded.
- The Dart locator factory renders `internal:chain` as
  `locator(page.<inner locator>)`, since `Locator.locator` takes a `Locator`.
  A selectorless `frameLocator()` (`any-frame`) still has no Dart spelling and
  falls back to the raw selector.
- A device table the generators read for `--device`, filled by the caller
  (`package:playwright` fills it from its `devices`).
- `urlMatches`, `globToRegexPattern` and `constructURLBasedOnBaseURL`:
  upstream's URL glob matching and `baseURL` resolution, used by routing and
  the waiters.
- `JsRegExp`, because Dart's `RegExp` keeps neither the source nor the flag
  string, so `/a/im` did not survive the round trip. It reproduces the
  `EscapeRegExpPattern` of ECMA-262.
