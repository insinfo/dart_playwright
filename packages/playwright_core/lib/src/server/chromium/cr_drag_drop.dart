import 'dart:async';

/// Ports upstream's `crDragDrop.ts#DragManager`.
///
/// A headless Chromium does not run a native drag-and-drop loop of its own:
/// a press-move-release over a `draggable` element produces the mouse events
/// and, at best, a `dragstart` the page never hears the end of. Upstream
/// asks the browser to hand the drag over instead (`Input.setInterceptDrags`)
/// whenever a move with the left button held might start one, and from then
/// on drives it with `Input.dispatchDragEvent`: `dragEnter` right away,
/// `dragOver` on every later move, `drop` on release, `dragCancel` on Escape.
class CrDragManager {
  final dynamic _session;

  /// Evaluates [expression] (a function) in every frame of the page that
  /// has a context, answering null for a frame that cannot.
  final Future<List<Object?>> Function(String expression) _evaluateInAllFrames;

  Map<String, dynamic>? _dragState;
  ({double x, double y}) _lastPosition = (x: 0, y: 0);

  CrDragManager(this._session, this._evaluateInAllFrames);

  /// Whether a drag is in progress.
  bool get isDragging => _dragState != null;

  /// Cancels the drag in progress; false when there is none.
  Future<bool> cancelDrag() async {
    if (_dragState == null) return false;
    await _session.send('Input.dispatchDragEvent', {
      'type': 'dragCancel',
      'x': _lastPosition.x,
      'y': _lastPosition.y,
      'data': {
        'items': <Object>[],
        'dragOperationsMask': 0xFFFF,
      },
    });
    _dragState = null;
    return true;
  }

  /// The page-side half of [interceptDragCausedByMove]: notes whether the
  /// next `mousemove` is followed by a `dragstart` the page did not cancel.
  static const _setupDragListeners = '''() => {
    let didStartDrag = Promise.resolve(false);
    let dragEvent = null;
    const dragListener = (event) => dragEvent = event;
    const mouseListener = () => {
      didStartDrag = new Promise(callback => {
        window.addEventListener('dragstart', dragListener, { once: true, capture: true });
        setTimeout(() => callback(dragEvent ? !dragEvent.defaultPrevented : false), 0);
      });
    };
    window.addEventListener('mousemove', mouseListener, { once: true, capture: true });
    window.__cleanupDrag = async () => {
      const val = await didStartDrag;
      window.removeEventListener('mousemove', mouseListener, { capture: true });
      window.removeEventListener('dragstart', dragListener, { capture: true });
      delete window.__cleanupDrag;
      return val;
    };
  }''';

  static const _cleanupDrag =
      '() => window.__cleanupDrag ? window.__cleanupDrag() : false';

  /// Performs the mouse move [moveCallback], intercepting the drag it may
  /// start; a move during a drag is a `dragOver` instead.
  Future<void> interceptDragCausedByMove(double x, double y, String button,
      int modifiers, Future<void> Function() moveCallback) async {
    _lastPosition = (x: x, y: y);
    final dragState = _dragState;
    if (dragState != null) {
      await _session.send('Input.dispatchDragEvent', {
        'type': 'dragOver',
        'x': x,
        'y': y,
        'data': dragState,
        'modifiers': modifiers,
      });
      return;
    }
    if (button != 'left') return moveCallback();

    final intercepted = Completer<Map<String, dynamic>>();
    void onDragIntercepted(dynamic params) {
      if (intercepted.isCompleted) return;
      intercepted
          .complete(Map<String, dynamic>.from((params as Map)['data'] as Map));
    }

    try {
      var expectingDrag = false;
      await _evaluateInAllFrames(_setupDragListeners);
      _session.on('Input.dragIntercepted', onDragIntercepted);
      await _session.send('Input.setInterceptDrags', {'enabled': true});
      try {
        await moveCallback();
        expectingDrag = (await _evaluateInAllFrames(_cleanupDrag))
            .any((started) => started == true);
      } finally {
        _session.off('Input.dragIntercepted', onDragIntercepted);
        await _session.send('Input.setInterceptDrags', {'enabled': false});
      }
      _dragState = expectingDrag ? await intercepted.future : null;
    } catch (_) {
      // Cleanup without blocking: it is done before the next drag anyway.
      unawaited(_evaluateInAllFrames(_cleanupDrag).catchError((_) => []));
      rethrow;
    }

    final started = _dragState;
    if (started != null) {
      await _session.send('Input.dispatchDragEvent', {
        'type': 'dragEnter',
        'x': x,
        'y': y,
        'data': started,
        'modifiers': modifiers,
      });
    }
  }

  /// Drops what is being dragged at ([x], [y]).
  Future<void> drop(double x, double y, int modifiers) async {
    final dragState = _dragState;
    if (dragState == null) throw StateError('missing drag state');
    await _session.send('Input.dispatchDragEvent', {
      'type': 'drop',
      'x': x,
      'y': y,
      'data': dragState,
      'modifiers': modifiers,
    });
    _dragState = null;
  }
}
