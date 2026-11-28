# Changelog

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
The `curl` and `fetch` generators of the DevTools are ported, but the network
panel does not offer them yet. The source panel carries the stack, and the
stack here is a **Dart** stack: the frames come from `StackTrace.current` at
the moment of the call.

### What is not here yet

UI mode -- the test list, the filters and the live trace view -- and the
smaller pieces around it: the settings view, the inspector tab and the aria
mode view.
