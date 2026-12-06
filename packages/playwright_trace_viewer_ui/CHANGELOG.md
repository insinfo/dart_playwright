# Changelog

## 0.1.3

- The README opens a trace with `dart run playwright show-trace`, which
  hands it to this package's `show_trace`.

## 0.1.2

- The SHA-1 is `playwright_isomorphic`'s instead of package:crypto's.
- Requires `playwright_trace_viewer` 0.1.2.

## 0.1.1

- The `show-trace` server no longer goes down on macOS when the browser
  drops a connection right after opening it. Dart's `HttpServer` sets
  `TCP_NODELAY` on every accepted socket outside any handler, and on a socket
  the peer already reset that fails with `EINVAL`; the `OSError` escaped as
  an uncaught error and took the process with it. Socket errors from the
  server's accept loop are now ignored.

## 0.1.0

First release: the Playwright trace viewer, ported to Dart and compiled to the
web with dart2js.

No Node and no npm at runtime, and no compiled bundle of somebody else's viewer
vendored in. The model it reads is `playwright_trace_viewer`; this package is
the interface over it, plus the `show_trace` command that serves both
(`dart run playwright_trace_viewer_ui:show_trace trace.zip`).

### What renders

The action list with the groups the recorder writes, the timeline and the film
strip, the playback control (transport buttons, 0.5x/1x/2x speed and a
scrubber over the timeline), the metadata view, and the panels for snapshot,
call, log, errors, console, network, source, attachments and annotations. The
snapshot URL, each call parameter and the source file name have copy buttons.
Selecting a request opens upstream's request details -- headers, payload,
response, and a WebSocket's messages -- with the "Copy request" menu: copy as
`curl` and as `fetch()` (the DevTools generators, ported with their escaping)
and as a Playwright API request call in the trace's language. The source
panel carries the stack, and the stack here is a **Dart** stack: the frames
come from `StackTrace.current` at the moment of the call.

### What is not here yet

UI mode -- the test list, the filters and the live trace view -- and the
smaller pieces around it: the settings view, the inspector tab and the aria
mode view. In the request details, bodies are plain text rather than
CodeMirror, a WebSocket message has no detail pane, and fonts are not
previewed.
