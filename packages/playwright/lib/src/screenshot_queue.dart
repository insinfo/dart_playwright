/// The tail of the screenshots queued on each page.
final _tails = Expando<Future<void>>('screenshot queue');

/// Runs [task] once every screenshot queued before it on [page] is done:
/// the `TaskQueue` of upstream's `Screenshotter`, one per page.
///
/// A screenshot is not one command. It decorates the page (caret, style,
/// animations), scrolls the element into view, reads where it ended up and
/// only then captures, and Chromium's `captureBeyondViewport` resizes the
/// view while it does. Two of these on one page at once interleave: one
/// scrolls or resizes between the other's measuring and its capture, and the
/// other captures an empty part of the document.
Future<T> runScreenshotTask<T>(Object page, Future<T> Function() task) {
  final previous = _tails[page] ?? Future<void>.value();
  final result = previous.then((_) => task());
  // The next one waits for this one to end, whether it worked or not.
  _tails[page] = result.then<void>((_) {}, onError: (Object _) {});
  return result;
}
