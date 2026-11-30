import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Finds what of the app is under a point (global logical pixels), as the app alone would be hit
/// tested there, without Seaproof on top. Null when there is no app to hit.
typedef AppHitTest = HitTestResult? Function(Offset position);

/// Lets the app scroll under Seaproof's veil (ADR 0039), while taps still never reach it.
///
/// The wheel, trackpad scrolling and pinch go straight to what of the app is under the pointer.
/// A touch is held back until it has moved far enough to be a drag: only then does the app see it,
/// as a new pointer that starts where the finger went down, so a scroll view takes the drag and
/// nothing in the app can take it as a tap. A touch that stays put is left to [child].
class ScrollThrough extends StatefulWidget {
  /// Creates the pass-through.
  const ScrollThrough({super.key, required this.hitTestApp, this.onScroll, required this.child});

  /// Hit tests the app. Null leaves everything to [child].
  final AppHitTest? hitTestApp;

  /// Called when a touch drag starts to scroll the app.
  final VoidCallback? onScroll;

  /// What takes the taps, such as the veil.
  final Widget child;

  @override
  State<ScrollThrough> createState() => _ScrollThroughState();
}

class _ScrollThroughState extends State<ScrollThrough> {
  /// Pointer ids of the drags the app sees, far from the ones the platform gives out.
  static int _nextPointer = 1 << 30;

  final Map<int, _Drag> _drags = {};

  @override
  Widget build(BuildContext context) {
    if (widget.hitTestApp == null) {
      return widget.child;
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: (e) => _end(e),
      onPointerCancel: (e) => _end(e),
      onPointerSignal: _signal,
      onPointerPanZoomStart: _panZoomStart,
      child: widget.child,
    );
  }

  void _down(PointerDownEvent e) {
    // A mouse drag does not scroll apps (selection and drag-and-drop use it), so it is not passed on.
    if (e.kind != PointerDeviceKind.mouse) {
      _drags[e.pointer] = _Drag((e.original as PointerDownEvent?) ?? e);
    }
  }

  void _move(PointerMoveEvent e) {
    final drag = _drags[e.pointer];
    if (drag == null) {
      return;
    }
    final event = e.original ?? e;
    if (drag.path == null) {
      if ((event.position - drag.down.position).distance < computeHitSlop(event.kind, null)) {
        return;
      }
      final path = widget.hitTestApp?.call(drag.down.position);
      if (path == null) {
        _drags.remove(e.pointer);
        return;
      }
      drag
        ..path = path
        ..pointer = _nextPointer++;
      _dispatch(drag.down.copyWith(pointer: drag.pointer), path);
      GestureBinding.instance.gestureArena.close(drag.pointer);
      widget.onScroll?.call();
    }
    _dispatch(event.copyWith(pointer: drag.pointer), drag.path!);
  }

  void _end(PointerEvent e) {
    final drag = _drags.remove(e.pointer);
    final path = drag?.path;
    if (drag == null || path == null) {
      return;
    }
    final event = e.original ?? e;
    _dispatch(event.copyWith(pointer: drag.pointer), path);
    GestureBinding.instance.gestureArena.sweep(drag.pointer);
  }

  /// The wheel and trackpad scrolling. The app's scroll view claims the event as it would without
  /// Seaproof, and the gesture binding settles the claim once every listener has seen it.
  void _signal(PointerSignalEvent e) {
    final event = (e.original ?? e) as PointerSignalEvent;
    if (widget.hitTestApp?.call(event.position) case final path?) {
      _dispatch(event, path, route: false);
    }
  }

  /// A trackpad gesture is never a tap, so the app joins it from the start, under its own pointer.
  /// Its updates then reach the app's recognizers through the pointer router.
  void _panZoomStart(PointerPanZoomStartEvent e) {
    final event = e.original ?? e;
    if (widget.hitTestApp?.call(event.position) case final path?) {
      _dispatch(event, path, route: false);
    }
  }

  /// Delivers [event] to the app as the gesture binding would: to each target on the path, then to
  /// the recognizers that follow the pointer.
  static void _dispatch(PointerEvent event, HitTestResult path, {bool route = true}) {
    for (final entry in path.path) {
      entry.target.handleEvent(event.transformed(entry.transform), entry);
    }
    if (route) {
      GestureBinding.instance.pointerRouter.route(event);
    }
  }

  @override
  void dispose() {
    for (final drag in _drags.values) {
      if (drag.path != null) {
        GestureBinding.instance.gestureArena.sweep(drag.pointer);
      }
    }
    super.dispose();
  }
}

class _Drag {
  _Drag(this.down);

  final PointerDownEvent down;
  HitTestResult? path;
  int pointer = 0;
}
