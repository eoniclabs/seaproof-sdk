import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../config.dart';
import '../controller.dart';
import '../design.dart';
import '../models.dart';
import '../screen_recorder.dart';
import '../shake_detector.dart';
import '../strings.dart';
import '../theme.dart';
import 'feedback_panel.dart';
import 'floater.dart';
import 'mask.dart';
import 'project_floater.dart';

/// Hosts Seaproof in the app: takes screenshots, listens for the triggers and shows the panel.
///
/// Put it in `MaterialApp.builder`, so it sits inside the app's theme and localizations:
///
/// ```dart
/// MaterialApp(builder: (context, child) => SeaproofHost(child: child!), ...)
/// ```
class SeaproofHost extends StatefulWidget {
  /// Hosts [child].
  const SeaproofHost({
    super.key,
    required this.child,
    this.controller,
    this.strings,
    this.theme,
    this.launcherObstructions,
    @visibleForTesting this.shakeSamples,
  });

  /// The app.
  final Widget child;

  /// The SDK state, or [Seaproof.instance] when null.
  final SeaproofController? controller;

  /// The SDK's texts. Built-in English or Swedish, from the app's locale, when null.
  final SeaproofStrings? strings;

  /// The look of the floating button and panel. Follows the app's theme when null; see
  /// [SeaproofTheme] for setting it through `ThemeData.extensions` instead.
  final SeaproofTheme? theme;

  /// Rectangles in this host's coordinates that the adaptive feedback button should avoid.
  /// Update the listenable when a control appears, moves or is dismissed.
  final ValueListenable<List<Rect>>? launcherObstructions;

  /// Replaces the accelerometer, for tests.
  final Stream<(double, double, double)>? shakeSamples;

  @override
  State<SeaproofHost> createState() => _SeaproofHostState();
}

class _SeaproofHostState extends State<SeaproofHost> {
  final GlobalKey _boundaryKey = GlobalKey();
  final MaskRegistry _masks = MaskRegistry();
  late SeaproofController _controller;
  StreamSubscription<ShowRequest>? _requests;
  ShakeDetector? _shake;
  bool _keyboardHandlerAdded = false;
  ({ShowRequest request, Uint8List? screenshot})? _open;
  bool _opening = false;
  ScreenRecorder? _recorder;
  Timer? _recordingTicker;
  SeaproofRecording? _recording;

  /// Counts the app's scrolls, so the panel knows when its screenshot is out of date.
  final ValueNotifier<int> _appScrolls = ValueNotifier(0);

  /// The panel is set aside while the user goes to another screen of the app.
  bool _away = false;
  final FeedbackPanelLink _panelLink = FeedbackPanelLink();

  @override
  void initState() {
    super.initState();
    _attach(widget.controller ?? Seaproof.instance);
  }

  @override
  void didUpdateWidget(SeaproofHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controller = widget.controller ?? Seaproof.instance;
    if (controller != _controller) {
      _detach();
      _attach(controller);
    }
  }

  @override
  void dispose() {
    _appScrolls.dispose();
    _recordingTicker?.cancel();
    unawaited(_recorder?.stop());
    _detach();
    super.dispose();
  }

  void _attach(SeaproofController controller) {
    _controller = controller;
    _requests = controller.showRequests.listen(_onShowRequest);
    controller.addListener(_onControllerChanged);
    _syncTriggers();
  }

  void _detach() {
    unawaited(_requests?.cancel());
    _controller.removeListener(_onControllerChanged);
    unawaited(_shake?.dispose());
    _shake = null;
    if (_keyboardHandlerAdded) {
      HardwareKeyboard.instance.removeHandler(_onKey);
      _keyboardHandlerAdded = false;
    }
  }

  void _onControllerChanged() {
    // The environment may have arrived, which can change the triggers.
    _syncTriggers();
    if (mounted) {
      setState(() {});
    }
  }

  void _syncTriggers() {
    final triggers = _controller.triggers;
    final wantShake = triggers.contains(SeaproofTrigger.shake) && (widget.shakeSamples != null || isMobilePlatform);
    if (wantShake && _shake == null) {
      _shake = ShakeDetector(
        samples:
            widget.shakeSamples ??
            userAccelerometerEventStream(samplingPeriod: SensorInterval.uiInterval).map((e) => (e.x, e.y, e.z)),
        onShake: () => _controller.show(),
      );
    } else if (!wantShake && _shake != null) {
      unawaited(_shake!.dispose());
      _shake = null;
    }

    final wantKeyboard = triggers.contains(SeaproofTrigger.keyboardShortcut);
    if (wantKeyboard && !_keyboardHandlerAdded) {
      HardwareKeyboard.instance.addHandler(_onKey);
      _keyboardHandlerAdded = true;
    } else if (!wantKeyboard && _keyboardHandlerAdded) {
      HardwareKeyboard.instance.removeHandler(_onKey);
      _keyboardHandlerAdded = false;
    }
  }

  bool _onKey(KeyEvent event) {
    final shortcut = _controller.config.shortcut ?? defaultShortcut();
    if (event is KeyDownEvent && shortcut.accepts(event, HardwareKeyboard.instance)) {
      _controller.show();
      return true;
    }

    return false;
  }

  Future<void> _onShowRequest(ShowRequest request) async {
    // Asking for the panel while it waits brings it back.
    if (_away) {
      _comeBack(point: false);
      return;
    }
    if (_open != null || _opening) {
      return;
    }

    _opening = true;
    try {
      final screenshot = await _capture();
      if (mounted) {
        setState(() => _open = (request: request, screenshot: screenshot));
      }
    } finally {
      _opening = false;
    }
  }

  // The panel stays mounted but hidden while recording, so what the user typed is kept.
  void _startRecording() {
    final recorder = ScreenRecorder(
      // Small frames: the steps matter more than sharpness, and they keep the upload small.
      capture: () => _capture(maxWidth: 480),
      maxDuration: _controller.config.maxRecordingDuration,
      onStop: _onRecordingStopped,
    );
    setState(() {
      _recorder = recorder;
      _recording = null;
    });
    // Let the panel disappear before the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => recorder.start());
    _recordingTicker = Timer.periodic(const Duration(milliseconds: 500), (_) => setState(() {}));
  }

  Future<void> _stopRecording() async => _onRecordingStopped(await _recorder?.stop());

  void _onRecordingStopped(SeaproofRecording? recording) {
    _recordingTicker?.cancel();
    _recordingTicker = null;
    if (recording == null) {
      debugPrint('Seaproof: the screen recording has no frames.');
    }

    if (mounted) {
      setState(() {
        _recorder = null;
        _recording = recording;
      });
    }
  }

  void _comeBack({required bool point}) {
    setState(() => _away = false);
    _panelLink.cameBack(point: point);
  }

  /// What of the app is under [position] (global logical pixels), as if Seaproof were not on top.
  HitTestResult? _hitTestApp(Offset position) {
    final boundary = _boundaryKey.currentContext?.findRenderObject();
    if (boundary is! RenderBox || !boundary.attached || !boundary.hasSize) {
      return null;
    }
    // Global positions are relative to the view's root box, not the device pixels of the view itself.
    RenderObject root = boundary;
    while (root.parent?.parent != null) {
      root = root.parent!;
    }
    final result = BoxHitTestResult();
    final hit = result.addWithPaintTransform(
      transform: boundary.getTransformTo(root),
      position: position,
      hitTest: (result, local) => boundary.hitTest(result, position: local),
    );
    return hit ? result : null;
  }

  /// The app as it looks now, with masked areas blacked out, as PNG. Null if it fails.
  /// [maxWidth] limits the width in pixels.
  Future<Uint8List?> _capture({double? maxWidth}) async {
    try {
      final boundary = _boundaryKey.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary || !boundary.hasSize) {
        return null;
      }

      // Enough for a sharp image without huge uploads from 3x phones and 4K monitors.
      final view = View.of(context);
      final fullRatio = view.devicePixelRatio.clamp(1.0, 2.0);
      final pixelRatio = maxWidth == null ? fullRatio : (maxWidth / boundary.size.width).clamp(0.1, fullRatio);
      final masks = _masks.rectsIn(boundary);
      final image = await boundary.toImage(pixelRatio: pixelRatio);
      final ui.Image result;
      if (masks.isEmpty) {
        result = image;
      } else {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder)..drawImage(image, Offset.zero, Paint());
        final black = Paint()..color = const Color(0xFF000000);
        for (final rect in masks) {
          canvas.drawRect(
            Rect.fromLTRB(
              rect.left * pixelRatio,
              rect.top * pixelRatio,
              rect.right * pixelRatio,
              rect.bottom * pixelRatio,
            ),
            black,
          );
        }

        final picture = recorder.endRecording();
        result = await picture.toImage(image.width, image.height);
        picture.dispose();
        image.dispose();
      }

      final bytes = await result.toByteData(format: ui.ImageByteFormat.png);
      result.dispose();
      return bytes?.buffer.asUint8List();
    } on Object catch (e) {
      debugPrint('Seaproof: could not take a screenshot ($e).');
      return null;
    }
  }

  Widget _configuredLauncher(
    SeaproofLauncherSettings settings,
    String defaultLabel,
    ThemeData theme,
    IconData icon,
    double minimumSize,
  ) {
    Widget buildButton(List<Rect> obstructions) => ProjectFloater(
      settings: settings,
      label: settings.label ?? defaultLabel,
      onPressed: _controller.show,
      theme: theme,
      icon: icon,
      minimumSize: minimumSize,
      obstructions: obstructions,
    );

    final obstructions = widget.launcherObstructions;
    return settings.avoidObstructions && obstructions != null
        ? ValueListenableBuilder(valueListenable: obstructions, builder: (_, value, _) => buildButton(value))
        : buildButton(const []);
  }

  @override
  Widget build(BuildContext context) {
    final strings =
        widget.strings ?? SeaproofStrings.forLocale(_controller.config.locale ?? Localizations.maybeLocaleOf(context));
    final open = _open;
    final theme = SeaproofTheme.of(context, widget.theme, _controller.brandingTheme);
    final themeData = theme.applyTo(Theme.of(context));
    final launcher = _controller.project?.launcher;
    final launcherSize = theme.floatingButtonSize ?? SeaproofTheme.defaultFloatingButtonSize;
    final launcherIcon = theme.floatingButtonIcon ?? Icons.chat_bubble_outline;

    return MaskScope(
      registry: _masks,
      child: _HostOverlay(
        child: Stack(
          fit: StackFit.expand,
          children: [
            NotificationListener<ScrollUpdateNotification>(
              onNotification: (_) {
                _appScrolls.value++;
                return false;
              },
              child: RepaintBoundary(key: _boundaryKey, child: widget.child),
            ),
            if (open == null && _controller.triggers.contains(SeaproofTrigger.floatingButton))
              if (launcher == null)
                SeaproofFloater(
                  onPressed: _controller.show,
                  tooltip: strings.openFeedback,
                  themeData: themeData,
                  size: launcherSize,
                  icon: launcherIcon,
                )
              else
                Positioned.fill(
                  child: _configuredLauncher(launcher, strings.openFeedback, themeData, launcherIcon, launcherSize),
                ),
            if (open != null)
              Positioned.fill(
                child: Offstage(
                  offstage: _recorder != null || _away,
                  child: Theme(
                    data: themeData,
                    child: FeedbackPanel(
                      controller: _controller,
                      strings: strings,
                      theme: theme,
                      request: open.request,
                      screenshot: open.screenshot,
                      recording: _recording,
                      onRecord: _controller.allowScreenRecording ? _startRecording : null,
                      onRemoveRecording: () => setState(() => _recording = null),
                      // The panel covers the app exactly, so the app's coordinates are the panel's.
                      maskRects: () => switch (_boundaryKey.currentContext?.findRenderObject()) {
                        final RenderObject boundary => _masks.rectsIn(boundary),
                        null => const <Rect>[],
                      },
                      hitTestApp: _hitTestApp,
                      appScrolls: _appScrolls,
                      capture: _capture,
                      onAway: () => setState(() => _away = true),
                      link: _panelLink,
                      onClose: () => setState(() {
                        _open = null;
                        _away = false;
                        _recording = null;
                      }),
                    ),
                  ),
                ),
              ),
            if (_away)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  child: Center(
                    child: Theme(
                      data: themeData,
                      child: _AwayBar(
                        strings: strings,
                        onPoint: () => _comeBack(point: true),
                        onBack: () => _comeBack(point: false),
                      ),
                    ),
                  ),
                ),
              ),
            if (_recorder case final recorder?)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  child: Center(
                    child: Theme(
                      data: themeData,
                      child: _RecordingBar(strings: strings, elapsed: recorder.elapsed, onStop: _stopRecording),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Shown while the user goes to another screen of the app: back to the conversation, or point right away.
class _AwayBar extends StatelessWidget {
  const _AwayBar({required this.strings, required this.onPoint, required this.onBack});

  final SeaproofStrings strings;
  final VoidCallback onPoint;
  final VoidCallback onBack;

  // Dark whatever the app's theme, like the recording bar.
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    child: Material(
      key: const ValueKey('seaproof-away'),
      elevation: 6,
      shape: const StadiumBorder(),
      color: SeaproofTokens.ink,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Text(strings.awayWaiting, overflow: TextOverflow.ellipsis)),
              // The hint fits on wide screens only.
              if (MediaQuery.sizeOf(context).width >= 600) ...[
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    strings.awayHint,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w400, color: Color(0xFF9DB2C2)),
                  ),
                ),
              ],
              const SizedBox(width: 10),
              FilledButton.icon(
                key: const ValueKey('seaproof-point-here'),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: SeaproofTokens.ink,
                  shape: const StadiumBorder(),
                  minimumSize: const Size(64, 36),
                ),
                onPressed: onPoint,
                icon: const Icon(Icons.place_outlined, size: 18),
                label: Text(strings.pointHere),
              ),
              TextButton(
                key: const ValueKey('seaproof-away-back'),
                style: TextButton.styleFrom(foregroundColor: Colors.white, minimumSize: const Size(48, 36)),
                onPressed: onBack,
                child: Text(strings.back),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Shown while recording, so the user can stop.
class _RecordingBar extends StatelessWidget {
  const _RecordingBar({required this.strings, required this.elapsed, required this.onStop});

  final SeaproofStrings strings;
  final Duration elapsed;
  final VoidCallback onStop;

  // Dark whatever the app's theme, so it stands out on any screen.
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Material(
      elevation: 6,
      shape: const StadiumBorder(),
      color: SeaproofTokens.ink,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _PulsingDot(),
              const SizedBox(width: 10),
              Text('${strings.recordingNow} ${SeaproofStrings.formatDuration(elapsed)}'),
              const SizedBox(width: 10),
              FilledButton.icon(
                key: const ValueKey('seaproof-stop-recording'),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFFB42318),
                  shape: const StadiumBorder(),
                  minimumSize: const Size(64, 36),
                ),
                onPressed: onStop,
                icon: const Icon(Icons.stop_rounded, size: 18),
                label: Text(strings.stopRecording),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The recording dot. Pulses, unless the platform asks for less motion.
class _PulsingDot extends StatefulWidget {
  const _PulsingDot();

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _pulse.stop();
    } else if (!_pulse.isAnimating) {
      unawaited(_pulse.repeat(reverse: true));
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween<double>(begin: 1, end: 0.35).animate(_pulse),
    child: const DecoratedBox(
      decoration: BoxDecoration(color: SeaproofTokens.recording, shape: BoxShape.circle),
      child: SizedBox.square(dimension: 10),
    ),
  );
}

/// Gives the floating button and panel an [Overlay], which tooltips and text fields need.
/// The host sits above the app's navigator, so the app's own overlay is not an ancestor.
class _HostOverlay extends StatefulWidget {
  const _HostOverlay({required this.child});

  final Widget child;

  @override
  State<_HostOverlay> createState() => _HostOverlayState();
}

class _HostOverlayState extends State<_HostOverlay> {
  late final OverlayEntry _entry = OverlayEntry(builder: (_) => widget.child);

  @override
  void didUpdateWidget(_HostOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _entry.markNeedsBuild();
  }

  @override
  void dispose() {
    _entry
      ..remove()
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}
