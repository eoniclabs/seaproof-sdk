import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../client.dart';
import '../controller.dart';
import '../design.dart';
import '../models.dart';
import '../pointing.dart';
import '../screen_recorder.dart';
import '../strings.dart';
import '../theme.dart';
import 'annotator.dart';
import 'assist_views.dart';
import 'chat.dart';
import 'ios_composer.dart';
import 'reporter_views.dart';
import 'scroll_through.dart';
import 'tester_sign_in.dart';

/// The feedback form. Full screen on phones, a centred card on wider screens.
class FeedbackPanel extends StatefulWidget {
  /// Creates the panel.
  const FeedbackPanel({
    super.key,
    required this.controller,
    required this.strings,
    required this.request,
    required this.onClose,
    this.screenshot,
    this.theme = const SeaproofTheme(),
    this.recording,
    this.onRecord,
    this.onRemoveRecording,
    this.maskRects,
    this.hitTestApp,
    this.appScrolls,
    this.capture,
    this.onAway,
    this.link,
  });

  /// The SDK state.
  final SeaproofController controller;

  /// Texts.
  final SeaproofStrings strings;

  /// What opened the panel.
  final ShowRequest request;

  /// The screen as it was when the panel opened, as PNG, if one could be taken.
  final Uint8List? screenshot;

  /// Closes the panel.
  final VoidCallback onClose;

  /// Layout and shape; colours come from the surrounding [Theme].
  final SeaproofTheme theme;

  /// The screen recording to attach, once one was made.
  final SeaproofRecording? recording;

  /// Hides the panel and starts recording. Null when recording is not offered.
  final VoidCallback? onRecord;

  /// Removes [recording].
  final VoidCallback? onRemoveRecording;

  /// The masked areas, in the panel's coordinates: pins there get no name.
  final List<Rect> Function()? maskRects;

  /// Hit tests the app under the panel, so it can scroll through the veil. Null keeps it still.
  final AppHitTest? hitTestApp;

  /// Counts the app's scrolls: when it changes, the screenshot no longer shows what the user sees.
  final ValueListenable<int>? appScrolls;

  /// Takes a new screenshot of the app, as PNG.
  final Future<Uint8List?> Function()? capture;

  /// Sets the panel aside so the user can go to another screen of the app. Null when not offered.
  final VoidCallback? onAway;

  /// How the host brings the panel back from another screen.
  final FeedbackPanelLink? link;

  /// Width from which the panel is a card instead of full screen.
  static const double wideBreakpoint = 600;

  bool _isCard(BuildContext context) => switch (theme.panelStyle ?? SeaproofPanelStyle.auto) {
    SeaproofPanelStyle.card => true,
    SeaproofPanelStyle.fullScreen => false,
    SeaproofPanelStyle.auto => MediaQuery.sizeOf(context).width >= wideBreakpoint,
  };

  @override
  State<FeedbackPanel> createState() => _FeedbackPanelState();
}

/// How the host tells the panel the user came back from another screen of the app.
class FeedbackPanelLink {
  void Function(bool point)? _cameBack;

  /// The user is back; with [point] they want to point at the screen right away.
  void cameBack({required bool point}) => _cameBack?.call(point);
}

/// The screenshot a screen's pins are drawn on, and how many pins it already shows.
typedef _Base = ({Uint8List png, int drawn, int screen});

enum _Tab { send, ownFeedback, ideas }

enum _Quick { point, pointAgain, record, done }

/// One line in the conversation.
sealed class _Line {
  const _Line();
}

final class _AssistantLine extends _Line {
  const _AssistantLine(this.text, [this.quickReplies = const []]);

  final String text;
  final List<_Quick> quickReplies;
}

final class _YourText extends _Line {
  const _YourText(this.text);

  final String text;
}

final class _YourPin extends _Line {
  const _YourPin(this.number, this.label, this.note);

  final int number;
  final String label;
  final String? note;
}

final class _YourImage extends _Line {
  const _YourImage(this.png, this.label, {this.recording});

  final Uint8List png;
  final String label;
  final Uint8List? recording;
}

/// The conversation that makes a report. The first message saves it, with the screenshot
/// and recording waiting in the composer; everything after that is added to the saved report,
/// so nothing the user said is lost if Seaproof Assist is slow, off or out of quota.
class _FeedbackPanelState extends State<FeedbackPanel> {
  final TextEditingController _description = TextEditingController();
  final TextEditingController _email = TextEditingController();
  final FocusNode _emailFocus = FocusNode();
  final GlobalKey<IosComposerState> _iosComposer = GlobalKey();
  final GlobalKey _pastedPreview = GlobalKey();
  final ScrollController _scroll = ScrollController();
  late FeedbackType _type;
  late bool _mayContact;
  bool _showEmail = false;
  bool _signingIn = false;
  bool _doItNow = false;
  bool _emailEdited = false;

  /// The screen as it was when the panel opened. Kept to mark it up later in the conversation.
  Uint8List? _screenshot;

  /// What goes out with the next message.
  Uint8List? _pendingShot;
  FeedbackAttachment? _pastedShot;
  bool _pendingMarked = false;
  ui.Image? _decoded;
  Uint8List? _playingRecording;
  bool _annotating = false;
  bool _annotatingPasted = false;
  bool _openingAnnotator = false;
  bool _recordingForOwn = false;
  final List<_Line> _lines = [];
  SubmittedFeedback? _saved;
  bool _finished = false;
  bool _busy = false;
  String? _error;
  Timer? _closeTimer;
  _Tab _tab = _Tab.send;
  List<OwnFeedback> _ownFeedback = const [];
  List<PublicIdea> _ideas = const [];
  AssistSettings _assist = AssistSettings.off;
  List<Suggestion> _suggestions = const [];
  final Set<String> _voted = {};
  List<({String text, String? receipt})> _questions = const [];

  // Pointing (ADR 0039): pins on the paused app, drawn into the screenshot.
  bool _pointing = false;
  String _pointingHint = '';
  PointedElement? _hover;
  List<Pin> _pins = const [];
  int? _noting;
  SemanticsHandle? _semantics;

  /// The image the pins are drawn on, and how many pins it already shows.
  _Base? _pinBase;

  /// The screen the user points at. A new one starts when the app scrolls or the user goes to
  /// another screen; then the next pin gets a screenshot of its own, and earlier pins are hidden.
  int _screen = 0;
  bool _screenChanged = false;
  final Map<int, int> _pinScreens = {};

  /// The screenshot of a new screen while it is taken.
  ({int screen, Future<_Base?> base})? _baseLoading;

  /// The screen the pending screenshot shows, and marked screenshots of earlier screens, which go
  /// with the first message.
  int _shotScreen = 0;
  List<Uint8List> _earlierShots = const [];

  /// The user is using the app to get to another screen, with the conversation set aside.
  bool _away = false;

  /// Where the user dragged the conversation.
  Offset _chatOffset = Offset.zero;

  /// The side the conversation had when it was first moved; it then stays there. Null until moved.
  bool? _movedOnLeft;
  bool _chatHovered = false;
  final GlobalKey _floatKey = GlobalKey();

  /// Testers see the longer pointing guide once per app run.
  static bool _guideShown = false;

  /// All Assist help for this report is one conversation against the plan's quota.
  final String _conversationId = newConversationId();
  Timer? _suggestTimer;
  String _suggestedFor = '';

  /// Wait this long after the last keystroke before looking for similar reports.
  static const _suggestDelay = Duration(milliseconds: 600);
  static const _minSuggestLength = 10;

  /// Seaproof Assist asks at most this many questions per report.
  static const _maxQuestions = 5;

  /// At most this share of the height above the composer goes to suggestions and previews.
  static const _extrasShare = 0.45;

  SeaproofController get _controller => widget.controller;
  SeaproofStrings get _strings => widget.strings;

  /// A signed-in tester whose group may use the fast track for this type can ask for it; never for questions.
  bool get _offerDoItNow => _controller.isTesterMode && (_controller.tester?.canFastTrackType(_type) ?? false);

  Future<void> _signOutTester() async {
    await _controller.signOutTester();
    if (mounted) {
      setState(() => _doItNow = false);
    }
  }

  String get _reporterEmail => (_emailEdited ? _email.text : _controller.user?.email ?? '').trim();

  @override
  void initState() {
    super.initState();
    final types = _controller.types;
    _type = widget.request.type != null && types.contains(widget.request.type) ? widget.request.type! : types.first;
    _screenshot = widget.screenshot;
    // Testers want the screenshot; end users choose to share it, with the camera button.
    if (_screenshot != null && (widget.request.includeScreenshot ?? _controller.isTesterMode)) {
      _pendingShot = _screenshot;
    }
    // Testers are colleagues; end users must say yes before the team contacts them.
    _mayContact = _controller.isTesterMode;
    unawaited(_loadTabs());
    unawaited(_loadAssist());
    _description.addListener(_onDescriptionChanged);
    HardwareKeyboard.instance.addHandler(_onKey);
    widget.appScrolls?.addListener(_onAppScroll);
    widget.link?._cameBack = _cameBack;
  }

  void _onAppScroll() {
    if (!_screenChanged && mounted) {
      setState(() => _screenChanged = true);
    }
  }

  /// Esc steps back one level: out of the note, out of pointing, then closes.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape || _annotating || _away) {
      return false;
    }
    if (_noting != null) {
      unawaited(_finishPin(null, null));
    } else if (_pointing) {
      _stopPointing();
    } else {
      widget.onClose();
    }
    return true;
  }

  @override
  void didUpdateWidget(FeedbackPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.appScrolls != widget.appScrolls) {
      oldWidget.appScrolls?.removeListener(_onAppScroll);
      widget.appScrolls?.addListener(_onAppScroll);
    }
    if (oldWidget.link != widget.link) {
      oldWidget.link?._cameBack = null;
      widget.link?._cameBack = _cameBack;
    }
    // A recording made after the report was saved goes straight to it.
    if (_sendRecording case final recording? when oldWidget.recording == null && _saved != null) {
      widget.onRemoveRecording?.call();
      unawaited(
        _addFiles(
          [recording.toAttachment()],
          shown: _YourImage(
            recording.firstFrame,
            _strings.recordingLabel(recording.duration),
            recording: recording.apng,
          ),
          what: _Added.recording,
        ),
      );
    }
  }

  Future<void> _loadAssist() async {
    final assist = await _controller.assistSettings();
    if (mounted) {
      setState(() => _assist = assist);
      _refreshSuggestions();
    }
  }

  /// Looks again for the current text, after the type or the settings changed.
  void _refreshSuggestions() {
    _suggestedFor = '';
    _onDescriptionChanged();
  }

  void _onDescriptionChanged() {
    if (_error == _strings.descriptionRequired && _description.text.trim().isNotEmpty) {
      setState(() => _error = null);
    }
    final text = _description.text.trim();
    final wanted =
        _saved == null && _assist.suggestions && _type != FeedbackType.question && text.length >= _minSuggestLength
        ? text
        : '';
    if (wanted == _suggestedFor) {
      return;
    }

    _suggestedFor = wanted;
    _suggestTimer?.cancel();
    if (wanted.isEmpty) {
      if (_suggestions.isNotEmpty) {
        setState(() => _suggestions = const []);
      }
      return;
    }

    _suggestTimer = Timer(_suggestDelay, () async {
      List<Suggestion> found;
      try {
        found = await _controller.suggest(wanted, type: _type);
      } on SeaproofException catch (e) {
        // Suggestions are optional help: a failure must never get in the way of feedback.
        debugPrint('Seaproof: could not load suggestions ($e).');
        found = const [];
      }
      if (mounted && _suggestedFor == wanted) {
        setState(() => _suggestions = found);
      }
    });
  }

  Future<void> _toggleVote(Suggestion idea) async {
    final voting = !_voted.contains(idea.id);
    setState(() => voting ? _voted.add(idea.id) : _voted.remove(idea.id));
    try {
      await (voting ? _controller.vote(idea.id) : _controller.unvote(idea.id));
    } on SeaproofException catch (e) {
      debugPrint('Seaproof: voting failed ($e).');
      if (mounted) {
        setState(() => voting ? _voted.remove(idea.id) : _voted.add(idea.id));
      }
    }
  }

  // The tabs appear only once there is something in them, so a first-time user sees the conversation.
  Future<void> _loadTabs() async {
    final config = _controller.config;
    Future<List<T>> load<T>(bool enabled, Future<List<T>> Function() fetch) async {
      if (!enabled) {
        return const [];
      }

      try {
        return await fetch();
      } on SeaproofException catch (e) {
        debugPrint('Seaproof: could not load the panel tabs ($e).');
        return const [];
      }
    }

    final (own, ideas) = await (
      load(config.showOwnFeedback, _controller.myFeedback),
      load(config.showIdeas, _controller.ideas),
    ).wait;
    if (mounted) {
      setState(() {
        _ownFeedback = own;
        _ideas = ideas;
      });
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    widget.appScrolls?.removeListener(_onAppScroll);
    widget.link?._cameBack = null;
    _semantics?.dispose();
    _closeTimer?.cancel();
    _suggestTimer?.cancel();
    _description.dispose();
    _email.dispose();
    _emailFocus.dispose();
    _scroll.dispose();
    _decoded?.dispose();
    super.dispose();
  }

  void _say(_Line line) {
    setState(() => _lines.add(line));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        unawaited(
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200),
            curve: SeaproofTokens.tide,
          ),
        );
      }
    });
  }

  String get _shotLabel => _pendingMarked ? _strings.screenshotMarked : _strings.screenshotLabel;

  /// "Show where" is offered for problems and opinions; pointing works without a screenshot too.
  List<_Quick> get _showOptions => [_Quick.point, if (widget.onRecord != null) _Quick.record];

  static FeedbackAttachment _shotAttachment(Uint8List png, {bool marked = false, String? fileName}) =>
      FeedbackAttachment(
        kind: AttachmentKind.screenshot,
        fileName: fileName ?? (marked ? 'screenshot-marked.png' : 'screenshot.png'),
        contentType: 'image/png',
        bytes: png,
      );

  /// The marked screenshots of earlier screens, then the pending one: one per screen pointed at.
  List<FeedbackAttachment> _shotAttachments(List<Uint8List> earlier, Uint8List? shot) {
    final all = [...earlier, ?shot];
    return [
      for (final (index, png) in all.indexed)
        _shotAttachment(
          png,
          fileName: index < earlier.length || _pendingMarked
              ? (all.length > 1 ? 'screenshot-marked-${index + 1}.png' : 'screenshot-marked.png')
              : 'screenshot.png',
        ),
    ];
  }

  SeaproofRecording? get _sendRecording => _recordingForOwn ? null : widget.recording;

  void _record({bool forOwnFeedback = false}) {
    _dismissKeyboard();
    setState(() => _recordingForOwn = forOwnFeedback);
    widget.onRecord?.call();
  }

  static FeedbackAttachment _pastedAttachment(Uint8List png) => FeedbackAttachment(
    kind: AttachmentKind.screenshot,
    fileName: 'screenshot-pasted.png',
    contentType: 'image/png',
    bytes: png,
  );

  void _pasteScreenshot(Uint8List? bytes) {
    if (_busy || _annotating) {
      return;
    }
    setState(() {
      _error = bytes == null ? _strings.pasteScreenshotFailed : null;
      if (bytes != null) {
        _pastedShot = _pastedAttachment(bytes);
      }
    });
    if (bytes != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pastedPreview.currentContext case final preview?) {
          unawaited(Scrollable.ensureVisible(preview, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd));
        }
      });
    }
  }

  Future<void> _startAnnotating({bool pasted = false, Uint8List? sentScreenshot}) async {
    final image = sentScreenshot ?? (pasted ? _pastedShot?.bytes : _pendingShot ?? _screenshot);
    if (image == null || _openingAnnotator) {
      return;
    }

    _openingAnnotator = true;
    _dismissKeyboard();
    try {
      final codec = await ui.instantiateImageCodec(image);
      final frame = await codec.getNextFrame().whenComplete(codec.dispose);
      if (!mounted || _busy || _tab != _Tab.send || (pasted && !identical(_pastedShot?.bytes, image))) {
        frame.image.dispose();
        return;
      }
      _decoded?.dispose();
      _decoded = frame.image;
      _annotatingPasted = pasted;
      setState(() => _annotating = true);
    } finally {
      _openingAnnotator = false;
    }
  }

  void _playRecording(Uint8List apng) {
    _dismissKeyboard();
    setState(() => _playingRecording = apng);
  }

  void _finishAnnotating(Uint8List png, int hidden) {
    setState(() {
      _annotating = false;
      _decoded?.dispose();
      _decoded = null;
    });
    if (_annotatingPasted) {
      setState(() => _pastedShot = _pastedAttachment(png));
    } else if (_saved == null) {
      setState(() {
        _pendingShot = png;
        _pendingMarked = true;
        // Later pins are drawn on top of the markup, which already shows the pins so far.
        if (_pinBase case final base? when _pins.isNotEmpty) {
          _pinBase = (png: png, drawn: _pins.length, screen: base.screen);
        }
      });
    } else {
      unawaited(
        _addFiles(
          [_shotAttachment(png, marked: true)],
          shown: _YourImage(png, _strings.screenshotMarked),
          what: _Added.screenshot,
        ),
      );
    }
  }

  Future<void> _send({Suggestion? linkedTo}) async {
    if (_busy) {
      return;
    }

    final text = _description.text.trim();
    if (_saved case final saved?) {
      if (text.isEmpty && _pendingShot == null && _pastedShot == null) {
        return;
      }
      _dismissKeyboard();
      await _addMessage(saved, text);
      return;
    }

    // Notes at the pins can say it all; then they are the description.
    final description = text.isEmpty ? _pinNotes : text;
    if (description.isEmpty) {
      setState(() => _error = _strings.descriptionRequired);
      return;
    }

    _dismissKeyboard();
    await _save(description, linkedTo, typed: text.isNotEmpty);
  }

  Future<void> _save(String description, Suggestion? linkedTo, {bool typed = true}) async {
    final identified = _controller.user;
    final email = _reporterEmail;
    final user = identified == null && email.isEmpty
        ? null
        : SeaproofUser(
            id: identified?.id,
            name: identified?.name,
            userHash: identified?.userHash,
            email: email.isEmpty ? null : email,
          );
    final shot = _pendingShot;
    final earlier = _earlierShots;
    final pastedShot = _pastedShot;
    final recording = _sendRecording;
    final firstLine = _lines.length;
    for (final png in earlier) {
      _say(_YourImage(png, _strings.screenshotMarked));
    }
    if (shot != null) {
      _say(_YourImage(shot, _shotLabel));
    }
    if (recording != null) {
      _say(_YourImage(recording.firstFrame, _strings.recordingLabel(recording.duration), recording: recording.apng));
    }
    if (typed) {
      _say(_YourText(description));
    }
    _description.clear();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await _controller.submit(
        FeedbackDraft(
          type: _type,
          description: description,
          user: user,
          mayContact: user?.email != null && _mayContact,
          linkedTo: linkedTo?.id,
          doItNow: _offerDoItNow && _doItNow,
          attachments: [
            ..._shotAttachments(earlier, shot),
            ?pastedShot,
            if (recording != null) recording.toAttachment(),
          ],
        ),
      );
      if (result.failedUploads.isNotEmpty) {
        debugPrint(
          'Seaproof: #${result.number} was sent, but ${result.failedUploads.length} attachment(s) failed to upload.',
        );
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _saved = result;
        _pendingShot = null;
        _earlierShots = const [];
        _pendingMarked = false;
        _suggestions = const [];
        if (result.failedUploads.contains(pastedShot)) {
          _error = _strings.addFailed;
        } else {
          _pastedShot = null;
        }
      });
      if (pastedShot != null && _pastedShot == null) {
        setState(() => _lines.insert(firstLine, _YourImage(pastedShot.bytes, _strings.pastedScreenshot)));
      }
      if (recording != null) {
        widget.onRemoveRecording?.call();
      }
      // What the pins point at, as one message right after the description.
      if (_pins.isNotEmpty) {
        try {
          await _controller.sendMessage(result.id, _pinMessage(_pins));
        } on SeaproofException catch (e) {
          debugPrint('Seaproof: #${result.number} was sent, but the pins could not be added ($e).');
        }
      }
      if (!mounted) {
        return;
      }
      // Assist reads what the pins point at too, so it can ask about the marked element.
      await _followUp(result, _pins.isEmpty ? description : '$description\n\n${_pinMessage(_pins)}', linkedTo);
    } on SeaproofException catch (e) {
      debugPrint('Seaproof: sending feedback failed ($e).');
      if (mounted) {
        // Nothing was saved: put it all back so the user can try again.
        setState(() {
          _lines.removeRange(firstLine, _lines.length);
          _description.text = description;
          _error = _strings.failed;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _followUp(SubmittedFeedback saved, String description, Suggestion? linkedTo) async {
    final n = saved.number;
    if (linkedTo != null) {
      _say(_AssistantLine(SeaproofStrings.fill(_strings.savedLinked, number: n), const [_Quick.done]));
      return;
    }

    if (_assist.followUpQuestions) {
      final review = await _controller.review(
        _type,
        description,
        conversationId: _conversationId,
        feedbackId: saved.id,
      );
      final asked = [
        for (final (index, text) in review.questions.take(_maxQuestions).indexed)
          (text: text, receipt: index < review.questionReceipts.length ? review.questionReceipts[index] : null),
      ];
      final first = asked.firstOrNull;
      final recorded = mounted && first != null && await _controller.recordAssistQuestion(saved.id, first.receipt);
      if (!mounted) {
        return;
      }
      if (first != null && recorded) {
        _questions = asked.skip(1).toList();
        _say(
          _AssistantLine(SeaproofStrings.fill(_strings.savedWithQuestion, number: n, question: first.text), [
            if (_type == FeedbackType.bug || _type == FeedbackType.feedback) ..._showOptions,
            _Quick.done,
          ]),
        );
        return;
      }
    }

    final show = _showOptions;
    _say(switch (_type) {
      FeedbackType.bug when show.isNotEmpty => _AssistantLine(SeaproofStrings.fill(_strings.savedPoint, number: n), [
        ...show,
        _Quick.done,
      ]),
      FeedbackType.bug => _AssistantLine(SeaproofStrings.fill(_strings.savedBug, number: n), const [_Quick.done]),
      FeedbackType.idea => _AssistantLine(SeaproofStrings.fill(_strings.savedIdea, number: n), const [_Quick.done]),
      FeedbackType.question => _AssistantLine(SeaproofStrings.fill(_strings.savedQuestion, number: n), const [
        _Quick.done,
      ]),
      FeedbackType.feedback => _AssistantLine(SeaproofStrings.fill(_strings.savedFeedback, number: n), [
        ...show,
        _Quick.done,
      ]),
    });
  }

  Future<void> _addMessage(SubmittedFeedback saved, String text) async {
    final shot = _pendingShot;
    final pastedShot = _pastedShot;
    var attachmentLine = _lines.length;
    if (text.isNotEmpty) {
      _say(_YourText(text));
    }
    _description.clear();
    setState(() {
      _busy = true;
      _error = null;
      _pendingShot = null;
    });
    try {
      final message = text.isEmpty ? null : await _controller.sendMessage(saved.id, text);
      if (shot != null) {
        if (!mounted) return;
        setState(() => _lines.insert(attachmentLine++, _YourImage(shot, _shotLabel)));
        await _controller.addAttachments(saved.id, [
          _shotAttachment(shot, marked: _pendingMarked),
        ], messageId: message?.id);
      }
      if (pastedShot != null) {
        final failed = await _controller.addAttachments(saved.id, [pastedShot], messageId: message?.id);
        if (!mounted) {
          return;
        }
        if (failed.isNotEmpty) {
          setState(() => _error = _strings.addFailed);
          return;
        }
        setState(() {
          _pastedShot = null;
          _lines.insert(attachmentLine, _YourImage(pastedShot.bytes, _strings.pastedScreenshot));
        });
      }
      if (!mounted) {
        return;
      }

      final next = _questions.firstOrNull;
      if (text.isNotEmpty && next != null) {
        final recorded = await _controller.recordAssistQuestion(saved.id, next.receipt);
        if (!mounted) {
          return;
        }
        _questions = recorded ? _questions.skip(1).toList() : const [];
        if (recorded) {
          _say(_AssistantLine(next.text, const [_Quick.done]));
          return;
        }
      }
      _say(_AssistantLine(SeaproofStrings.fill(_strings.addedMessage, number: saved.number), const [_Quick.done]));
    } on SeaproofException catch (e) {
      debugPrint('Seaproof: adding to #${saved.number} failed ($e).');
      if (mounted) {
        setState(() => _error = _strings.addFailed);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _addFiles(List<FeedbackAttachment> files, {required _Line shown, required _Added what}) async {
    final saved = _saved!;
    _say(shown);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final failed = await _controller.addAttachments(saved.id, files);
      if (!mounted) {
        return;
      }
      if (failed.isNotEmpty) {
        setState(() => _error = _strings.addFailed);
      } else {
        final template = what == _Added.screenshot ? _strings.addedScreenshot : _strings.addedRecording;
        _say(_AssistantLine(SeaproofStrings.fill(template, number: saved.number), const [_Quick.done]));
      }
    } on SeaproofException catch (e) {
      debugPrint('Seaproof: adding to #${saved.number} failed ($e).');
      if (mounted) {
        setState(() => _error = _strings.addFailed);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  void _onQuick(_Quick quick) {
    switch (quick) {
      case _Quick.point:
      case _Quick.pointAgain:
        _startPointing();
      case _Quick.record:
        _record();
      case _Quick.done:
        setState(() => _finished = true);
        _closeTimer = Timer(const Duration(seconds: 2), widget.onClose);
    }
  }

  String _pinMessage(List<Pin> pins) =>
      pinMessage(pins, roles: _strings.pinRoles, pin: _strings.pin, spot: _strings.spotOnScreen);

  String get _pinNotes => [
    for (final pin in _pins)
      if (pin.note?.trim() case final note? when note.isNotEmpty) note,
  ].join('\n');

  /// Pointing mode: the conversation steps aside and the next tap on the app places a pin.
  void _startPointing() {
    _dismissKeyboard();
    // The element map reads the semantics tree, which is built only while someone needs it.
    _semantics ??= SemanticsBinding.instance.ensureSemantics();
    final guide = _controller.isTesterMode && !_guideShown;
    _guideShown = true;
    setState(() {
      _pointing = true;
      _pointingHint = guide ? _strings.pointingGuide : _strings.pointingHint;
      _hover = null;
      _error = null;
    });
  }

  void _stopPointing() {
    _semantics?.dispose();
    _semantics = null;
    setState(() {
      _pointing = false;
      _hover = null;
    });
  }

  /// The element at [local], a point in the panel, read from the app's semantics.
  PointedElement? _elementAt(Offset local) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) {
      return null;
    }
    final root = box.owner?.semanticsOwner?.rootSemanticsNode;
    if (root == null) {
      return null;
    }
    final masks = widget.maskRects?.call() ?? const <Rect>[];
    return elementAt(
      box.localToGlobal(local),
      root: root,
      devicePixelRatio: View.of(context).devicePixelRatio,
      screen: box.size,
      toLocal: (r) => Rect.fromPoints(box.globalToLocal(r.topLeft), box.globalToLocal(r.bottomRight)),
      isMasked: (r) => masks.any((m) => m.overlaps(r)),
    );
  }

  /// A tap placed a pin: next, an optional note at the pin.
  void _pick(Offset local) {
    final element = _elementAt(local);
    _stopPointing();
    final pin = Pin(number: _pins.length + 1, point: local, element: element);
    var screen = _screen;
    if (_screenChanged) {
      // The app shows something the screenshot does not: this screen gets a screenshot of its own, taken now.
      screen = _screen + 1;
      _baseLoading = (screen: screen, base: _captureBase(screen));
    }
    setState(() {
      _screen = screen;
      _screenChanged = false;
      _pinScreens[pin.number] = screen;
      _pins = [..._pins, pin];
      _noting = pin.number;
    });
  }

  Future<_Base?> _captureBase(int screen) async {
    final capture = widget.capture;
    // Before the report is saved, a screenshot the user removed (or never added) stays out.
    if (capture == null || (_saved == null && _pendingShot == null)) {
      return null;
    }
    final png = await capture();
    return png == null ? null : (png: png, drawn: 0, screen: screen);
  }

  int _screenOf(Pin pin) => _pinScreens[pin.number] ?? 0;

  /// The pending screenshot becomes the marked one; the one of an earlier screen stays if something is marked on it.
  void _showMarked(Uint8List png, int screen) {
    setState(() {
      if (screen != _shotScreen) {
        _shotScreen = screen;
        if (_pendingShot case final earlier? when _pendingMarked) {
          _earlierShots = [..._earlierShots, earlier];
        }
      }
      _pendingShot = png;
      _pendingMarked = true;
    });
  }

  /// Sets the conversation aside, so the user can use the app to get to another screen.
  void _goToAnotherScreen() {
    _dismissKeyboard();
    if (_pointing) {
      _stopPointing();
    }
    setState(() {
      _away = true;
      _screenChanged = true;
    });
    widget.onAway?.call();
  }

  void _cameBack(bool point) {
    if (!mounted) {
      return;
    }
    setState(() => _away = false);
    if (point) {
      _startPointing();
    }
  }

  /// The note is written (or skipped): the pin joins the conversation, and once saved, the report.
  Future<void> _finishPin(String? note, Offset? position) async {
    final number = _noting;
    if (number == null) {
      return;
    }
    final all = [
      for (final p in _pins)
        if (p.number == number) p.copyWith(note: note?.trim(), notePosition: position) else p,
    ];
    final pin = all.firstWhere((p) => p.number == number);
    final label = pinLabel(pin.element, _strings.pinRoles) ?? _strings.spotOnScreen;
    setState(() {
      _noting = null;
      _pins = all;
    });
    _say(_YourPin(pin.number, label, pin.note?.trim().isEmpty ?? true ? null : pin.note!.trim()));
    final marked = await _markScreenshot(all, _screenOf(pin));
    if (!mounted) {
      return;
    }
    final hasNote = pin.note?.trim().isNotEmpty ?? false;
    final saved = _saved;
    if (saved == null) {
      // Goes with the first message: the marked screenshot replaces the plain one.
      if (marked != null) {
        _showMarked(marked, _screenOf(pin));
      }
      _say(_AssistantLine((hasNote ? _strings.pinnedWithNote : _strings.pinnedAsk).replaceAll('{label}', label)));
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final message = await _controller.sendMessage(saved.id, _pinMessage([pin]));
      if (marked != null) {
        await _controller.addAttachments(saved.id, [_shotAttachment(marked, marked: true)], messageId: message.id);
      }
      _say(
        _AssistantLine(
          SeaproofStrings.fill(_strings.pinnedSaved, number: saved.number).replaceAll('{label}', label),
          const [_Quick.pointAgain, _Quick.done],
        ),
      );
    } on SeaproofException catch (e) {
      debugPrint('Seaproof: adding the pin to #${saved.number} failed ($e).');
      if (mounted) {
        setState(() => _error = _strings.addFailed);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  /// Notes can be moved until they are sent: before the report is saved, and not once drawn over by markup.
  bool _canMoveNote(Pin pin) => switch (_pinBase) {
    final base? => _saved == null && _screenOf(pin) == base.screen && pin.number > base.drawn,
    null => _saved == null,
  };

  Future<void> _moveNote(Pin pin, Offset position) async {
    final all = [for (final p in _pins) p.number == pin.number ? p.copyWith(notePosition: position) : p];
    setState(() => _pins = all);
    final marked = await _markScreenshot(all, _screenOf(pin));
    if (mounted && marked != null && _saved == null) {
      _showMarked(marked, _screenOf(pin));
    }
  }

  /// Before the report is saved, pins can be taken back.
  void _removePins() {
    final base = _pinBase;
    setState(() {
      _pins = const [];
      _pinScreens.clear();
      _earlierShots = const [];
      _pinBase = null;
      _baseLoading = null;
      if (_screen == 0) {
        if (base != null && _pendingShot != null) {
          _pendingShot = base.png;
          _pendingMarked = false;
        }
      } else {
        // Back to the screenshot from when the panel opened, though the app may show another screen by now.
        if (_pendingShot != null && _screenshot != null) {
          _pendingShot = _screenshot;
          _pendingMarked = false;
        }
        _shotScreen = 0;
        _screen = 0;
        _screenChanged = true;
      }
    });
  }

  /// The screenshot of [screen] with its pins drawn in, or null when there is none (pins then go as text only).
  Future<Uint8List?> _markScreenshot(List<Pin> all, int screen) async {
    var base = _pinBase?.screen == screen ? _pinBase : null;
    if (base == null) {
      if (screen > 0) {
        base = _baseLoading?.screen == screen ? await _baseLoading!.base : null;
      } else {
        // Before the report is saved, a screenshot the user removed stays removed.
        final png = _saved == null ? _pendingShot : _screenshot;
        base = png == null ? null : (png: png, drawn: 0, screen: 0);
      }
      if (base == null || !mounted) {
        return null;
      }
      _pinBase = base;
    }
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) {
      return null;
    }
    final (:png, :drawn, screen: _) = base;
    try {
      // A PNG's width is in its header; the screenshot covers the host, like the panel.
      final width = ByteData.sublistView(png, 16, 20).getUint32(0);
      return await drawPins(png, [
        for (final p in all)
          if (_screenOf(p) == screen && p.number > drawn) p,
      ], scale: width / box.size.width);
    } on Object catch (e) {
      debugPrint('Seaproof: the pins could not be drawn on the screenshot ($e).');
      return null;
    }
  }

  void _dismissKeyboard() {
    FocusScope.of(context).unfocus();
    unawaited(_iosComposer.currentState?.dismissKeyboard());
  }

  Future<void> _toggleEmail() async {
    if (_showEmail) {
      _emailFocus.unfocus();
      setState(() => _showEmail = false);
      return;
    }
    await _iosComposer.currentState?.dismissKeyboard();
    if (!mounted || _saved != null || _busy) {
      return;
    }
    if (!_emailEdited) {
      _email.text = _reporterEmail;
    }
    setState(() => _showEmail = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _showEmail) {
        _emailFocus.requestFocus();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final wide = widget._isCard(context);
    // The host sits above the app's Navigator, outside its Scaffold's keyboard resizing.
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final Widget body;
    if (_playingRecording != null || _annotating) {
      // Full-size tools keep a card on wide screens and the whole screen on phones.
      final content = _annotating
          ? ScreenshotAnnotator(
              image: _decoded!,
              strings: _strings,
              penColor: widget.theme.annotationColor ?? ScreenshotAnnotator.defaultPenColor,
              hideFirst: !_controller.isTesterMode,
              onCancel: () => setState(() => _annotating = false),
              onDone: _finishAnnotating,
            )
          : ChatRecordingViewer(
              image: MemoryImage(_playingRecording!),
              title: _strings.screenRecording,
              back: _strings.back,
              loadFailed: _strings.loadFailed,
              onClose: () => setState(() => _playingRecording = null),
            );
      body = LayoutBuilder(
        builder: (context, constraints) =>
            _surface(content, wide: wide, height: constraints.maxHeight, keyboardVisible: keyboardInset > 0),
      );
    } else {
      body = Material(
        type: MaterialType.transparency,
        // Tapping outside the fields hides the keyboard; buttons and the app's veil still get their taps.
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          excludeFromSemantics: true,
          onTap: _dismissKeyboard,
          child: LayoutBuilder(builder: (context, constraints) => _stage(context, constraints.biggest, wide: wide)),
        ),
      );
    }

    // The app is paused: screen readers do not reach it either, except while pointing, when its
    // semantics name what the user points at. Seaproof's own nodes are marked, so pointing skips them.
    return BlockSemantics(
      blocking: !_pointing,
      child: Semantics(
        identifier: seaproofSemanticsIdentifier,
        container: true,
        explicitChildNodes: true,
        child: Padding(
          padding: EdgeInsets.only(bottom: keyboardInset),
          child: body,
        ),
      ),
    );
  }

  Widget _surface(Widget content, {required bool wide, required double height, required bool keyboardVisible}) {
    if (!wide) {
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      return TweenAnimationBuilder<Offset>(
        duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 260),
        curve: SeaproofTokens.swell,
        tween: Tween(begin: const Offset(0, 1), end: Offset.zero),
        builder: (context, offset, child) => FractionalTranslation(translation: offset, child: child),
        child: Material(child: SafeArea(child: content)),
      );
    }

    return Stack(
      children: [
        Positioned.fill(child: ColoredBox(color: widget.theme.barrierColor ?? const Color(0x8A000000))),
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: _annotating ? 1100 : 480,
              maxHeight: height * (keyboardVisible ? 1 : (_annotating ? 0.92 : 0.86)),
            ),
            child: SizedBox(
              height: _annotating ? height * 0.92 : 680,
              child: Material(
                elevation: 12,
                borderRadius: BorderRadius.circular(widget.theme.borderRadius ?? SeaproofTheme.defaultBorderRadius),
                clipBehavior: Clip.antiAlias,
                child: content,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The paused app with the conversation floating over it (ADR 0039).
  Widget _stage(BuildContext context, Size size, {required bool wide}) {
    final strings = _strings;
    final tabs = [_Tab.send, if (_ownFeedback.isNotEmpty) _Tab.ownFeedback, if (_ideas.isNotEmpty) _Tab.ideas];
    final tab = tabs.contains(_tab) ? _tab : _Tab.send;
    final noting = _pins.where((p) => p.number == _noting).firstOrNull;
    // Pins of an earlier screen are in its screenshot; on the app they would mark the wrong thing.
    final shown = [
      if (!_screenChanged)
        for (final p in _pins)
          if (p.number != _noting && _screenOf(p) == _screen) p,
    ];
    // The conversation moves to the other side when the last pin is on the right half, until the
    // user moves it themselves.
    final lastPin = shown.lastOrNull;
    final onLeft = wide && (_movedOnLeft ?? (lastPin != null && lastPin.point.dx > size.width * 0.55));
    final sheetHeight = math.min(560.0, size.height - 120);

    final Widget float = _finished
        ? _sheet(
            _Sent(
              strings: strings,
              number: _saved?.number,
              onClose: widget.onClose,
              showPoweredBy: _controller.showPoweredBy,
            ),
          )
        : _signingIn
        ? _sheet(
            SizedBox(
              height: math.min(sheetHeight, 420),
              child: TesterSignInView(
                controller: _controller,
                strings: strings,
                onDone: (_) => setState(() => _signingIn = false),
              ),
            ),
          )
        : switch (tab) {
            _Tab.ownFeedback => _sheet(
              SizedBox(
                height: sheetHeight,
                child: OwnFeedbackView(
                  controller: _controller,
                  strings: strings,
                  items: _ownFeedback,
                  screenshot: _screenshot,
                  recording: _recordingForOwn ? widget.recording : null,
                  onRecord: widget.onRecord == null ? null : () => _record(forOwnFeedback: true),
                  onRemoveRecording: widget.onRemoveRecording,
                  annotationColor: widget.theme.annotationColor,
                  onRead: () => setState(() {}),
                ),
              ),
            ),
            _Tab.ideas => _sheet(
              SizedBox(
                height: sheetHeight,
                child: IdeasView(
                  controller: _controller,
                  strings: strings,
                  ideas: _ideas,
                  onSuggest: () => setState(() {
                    _tab = _Tab.send;
                    if (_saved == null && _controller.types.contains(FeedbackType.idea)) {
                      _type = FeedbackType.idea;
                    }
                  }),
                ),
              ),
            ),
            _Tab.send => _chat(context, size, wide: wide),
          };

    final floating = _floatingTheme(Theme.of(context));
    return Stack(
      children: [
        // Catches every tap, so nothing in the app is pressed by mistake while reporting. Scrolling
        // still reaches the app.
        Positioned.fill(
          child: ScrollThrough(
            hitTestApp: widget.hitTestApp,
            child: GestureDetector(
              key: const ValueKey('seaproof-veil'),
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: _dismissKeyboard,
              child: _Veil(clear: _pointing, color: widget.theme.barrierColor),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _PinsPainter(pins: shown, hover: _hover, width: size.width),
            ),
          ),
        ),
        if (_hover case final hover? when pinLabel(hover, strings.pinRoles) != null)
          Positioned(
            left: math.max(0, hover.box.left - pinPadding),
            top: hover.box.top > 36 ? hover.box.top - pinPadding - 30 : hover.box.bottom + pinPadding + 6,
            child: IgnorePointer(child: _PickLabel(text: pinLabel(hover, strings.pinRoles)!)),
          ),
        // Notes not sent yet can be dragged aside, so they cover nothing.
        for (final pin in shown)
          if (_canMoveNote(pin))
            if (noteRect(pin, width: size.width) case final rect?)
              Positioned.fromRect(
                rect: rect,
                child: Tooltip(
                  message: strings.moveNote,
                  excludeFromSemantics: true,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: GestureDetector(
                      key: ValueKey('seaproof-note-${pin.number}'),
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: (d) => _dragNote(pin.number, d.delta, size),
                      onPanEnd: (_) {
                        final moved = _pins.firstWhere((p) => p.number == pin.number);
                        unawaited(_moveNote(moved, moved.notePosition ?? rect.topLeft));
                      },
                    ),
                  ),
                ),
              ),
        if (_pointing)
          Positioned.fill(
            child: MouseRegion(
              cursor: SystemMouseCursors.precise,
              onHover: (e) => setState(() => _hover = _elementAt(e.localPosition)),
              onExit: (_) => setState(() => _hover = null),
              // A tap places the pin; a drag scrolls the app instead.
              child: ScrollThrough(
                hitTestApp: widget.hitTestApp,
                onScroll: () => setState(() => _hover = null),
                child: GestureDetector(
                  key: const ValueKey('seaproof-pick'),
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTapDown: (d) => setState(() => _hover = _elementAt(d.localPosition)),
                  onTapCancel: () => setState(() => _hover = null),
                  onTapUp: (d) => _pick(d.localPosition),
                ),
              ),
            ),
          ),
        if (noting != null)
          _NoteField(
            key: ValueKey('seaproof-note-field-${noting.number}'),
            pin: noting,
            area: size,
            strings: strings,
            onDone: (note, position) => unawaited(_finishPin(note, position)),
          ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Theme(
                data: floating,
                child: Builder(builder: (context) => _topBar(context, tabs, tab, wide: wide)),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(wide ? 16 : 8, 72, wide ? 16 : 8, wide ? 16 : 8),
              child: Align(
                alignment: wide ? (onLeft ? Alignment.bottomLeft : Alignment.bottomRight) : Alignment.bottomCenter,
                child: Theme(
                  data: floating,
                  child: Transform.translate(
                    offset: _chatOffset,
                    child: ConstrainedBox(
                      key: _floatKey,
                      constraints: BoxConstraints(maxWidth: wide ? 420 : double.infinity),
                      // The sent card shows "Powered by" itself; the chat carries it underneath (ADR 0037).
                      child: _controller.showPoweredBy && !_finished
                          ? Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Flexible(child: float),
                                const SizedBox(height: 6),
                                Center(
                                  child: Material(
                                    color: floating.colorScheme.surface,
                                    shape: const StadiumBorder(),
                                    clipBehavior: Clip.antiAlias,
                                    child: _PoweredBy(strings: strings),
                                  ),
                                ),
                              ],
                            )
                          : float,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// In a dark app the panel's surfaces are often the app's own background colour, so the
  /// conversation would melt into the app behind it. Lifts them a step, as Material does for
  /// raised surfaces in the dark.
  static ThemeData _floatingTheme(ThemeData theme) {
    if (theme.brightness != Brightness.dark) {
      return theme;
    }
    final scheme = theme.colorScheme;
    final lifted = Color.alphaBlend(scheme.onSurface.withValues(alpha: 0.08), scheme.surface);
    return theme.copyWith(colorScheme: scheme.copyWith(surface: lifted));
  }

  /// A card where the conversation floats. Inset by the width of the conversation's frame, so the
  /// input rows of both line up when switching tabs.
  Widget _sheet(Widget child) => Padding(
    padding: const EdgeInsets.all(1),
    child: Material(
      elevation: 12,
      borderRadius: BorderRadius.circular(widget.theme.borderRadius ?? SeaproofTheme.defaultBorderRadius),
      clipBehavior: Clip.antiAlias,
      child: child,
    ),
  );

  /// Space between the conversation's frame and its content.
  static const double _chatInset = 8;

  void _dragNote(int number, Offset delta, Size area) {
    setState(() {
      _pins = [
        for (final p in _pins)
          if (p.number == number)
            if (noteRect(p, width: area.width) case final rect?)
              p.copyWith(
                notePosition: Offset(
                  (rect.left + delta.dx).clamp(0, math.max(0, area.width - rect.width)),
                  (rect.top + delta.dy).clamp(0, math.max(0, area.height - rect.height)),
                ),
              )
            else
              p
          else
            p,
      ];
    });
  }

  /// Drags the conversation, kept inside the panel.
  void _dragChat(Offset delta) {
    final box = _floatKey.currentContext?.findRenderObject();
    final panel = context.findRenderObject();
    if (box is! RenderBox || panel is! RenderBox) {
      return;
    }
    final rect = box.localToGlobal(Offset.zero, ancestor: panel) & box.size;
    final dx = delta.dx.clamp(-rect.left, panel.size.width - rect.right);
    final dy = delta.dy.clamp(-rect.top, panel.size.height - rect.bottom);
    setState(() {
      _movedOnLeft ??= rect.center.dx < panel.size.width / 2;
      _chatOffset += Offset(dx, dy);
    });
  }

  Widget _topBar(BuildContext context, List<_Tab> tabs, _Tab tab, {required bool wide}) {
    final strings = _strings;
    final theme = Theme.of(context);
    final unread = _ownFeedback.any(_controller.hasUnreadReply);
    final desktop =
        !kIsWeb &&
        const {TargetPlatform.macOS, TargetPlatform.windows, TargetPlatform.linux}.contains(defaultTargetPlatform);
    final showTabs = tabs.length > 1 && !_finished;
    final logo = switch (widget.controller.logo) {
      final bytes? => ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 22, maxWidth: 96),
        child: Image.memory(
          bytes,
          key: const ValueKey('seaproof-logo'),
          excludeFromSemantics: true,
          gaplessPlayback: true,
          // A broken image must never get in the way of feedback.
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
      null => null,
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          // Only real buttons are pills: the tabs and Close. The heading and the test mode tag are a
          // flat label, so nobody tries to press them.
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (showTabs)
                _Pill(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (logo != null) Padding(padding: const EdgeInsets.only(left: 8, right: 4), child: logo),
                      _PillTabs(
                        key: const ValueKey('seaproof-tabs'),
                        tabs: [
                          for (final t in tabs)
                            (
                              value: t,
                              label: switch (t) {
                                _Tab.send => strings.tabSend,
                                _Tab.ideas => strings.tabIdeas,
                                _Tab.ownFeedback => strings.tabOwnFeedback,
                              },
                              dot: t == _Tab.ownFeedback && unread ? strings.newReply : null,
                            ),
                        ],
                        selected: tab,
                        onSelected: (t) {
                          if (_tab == _Tab.ownFeedback && t != _tab && _recordingForOwn && widget.recording != null) {
                            widget.onRemoveRecording?.call();
                          }
                          setState(() => _tab = t);
                        },
                      ),
                    ],
                  ),
                ),
              if (!showTabs || _controller.isTesterMode)
                Material(
                  key: const ValueKey('seaproof-header'),
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!showTabs)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (logo != null) Padding(padding: const EdgeInsets.only(right: 8), child: logo),
                              Semantics(
                                header: true,
                                child: Text(
                                  strings.title,
                                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        if (!showTabs && _controller.isTesterMode) const SizedBox(height: 6),
                        if (_controller.isTesterMode)
                          _TestStrip(
                            label: strings.testMode,
                            environment: _controller.environmentName,
                            tester: _controller.tester,
                            signInLabel: strings.testerSignIn,
                            signOutLabel: strings.testerSignOut,
                            onSignIn: _controller.offersTesterSignIn && !_signingIn && !_busy && !_finished
                                ? () => setState(() => _signingIn = true)
                                : null,
                            onSignOut: _busy ? null : () => unawaited(_signOutTester()),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        if (!_finished)
          Tooltip(
            message: strings.close,
            excludeFromSemantics: true,
            child: _Pill(
              key: const ValueKey('seaproof-close'),
              onTap: widget.onClose,
              semanticLabel: strings.close,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.close, size: 18),
                    const SizedBox(width: 6),
                    Text(strings.close, style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600)),
                    if (wide && (desktop || kIsWeb)) ...[const SizedBox(width: 8), const _Kbd('Esc')],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// The conversation, its extras and the input row, floating over the app.
  Widget _chat(BuildContext context, Size size, {required bool wide}) {
    final strings = _strings;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final greeting = _controller.isTesterMode ? strings.greetingTester : strings.greeting;
    final lastAssistant = _lines.whereType<_AssistantLine>().lastOrNull;
    final stepAside = _pointing || _noting != null;
    final raise = BorderRadius.circular(16);

    Widget card(Widget child) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(color: scheme.surface, elevation: 2, borderRadius: raise, child: child),
    );

    final lines = <Widget>[
      ChatIncomingBubble(text: greeting, raised: true),
      if (_saved == null) ...[
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.only(left: 34),
          child: _TypeChips(
            types: _controller.types,
            selected: _type,
            labels: strings.typeLabels,
            onSelected: _busy
                ? null
                : (type) {
                    setState(() => _type = type);
                    _refreshSuggestions();
                  },
          ),
        ),
        if (_offerDoItNow)
          Padding(
            padding: const EdgeInsets.only(left: 34, top: 6),
            child: _DoItNow(
              label: strings.doItNow,
              hint: strings.doItNowHint,
              value: _doItNow,
              onChanged: _busy ? null : (value) => setState(() => _doItNow = value),
            ),
          ),
      ],
      for (final line in _lines) ...[
        const SizedBox(height: 10),
        switch (line) {
          _AssistantLine() => ChatIncomingBubble(
            text: line.text,
            raised: true,
            actions: identical(line, lastAssistant) && !_busy
                ? [
                    for (final quick in line.quickReplies)
                      _QuickReply(
                        key: ValueKey('seaproof-quick-${quick.name}'),
                        label: switch (quick) {
                          _Quick.point => strings.showWhere,
                          _Quick.pointAgain => strings.pointAgain,
                          _Quick.record => strings.recordScreen,
                          _Quick.done => strings.closeChat,
                        },
                        icon: switch (quick) {
                          _Quick.point || _Quick.pointAgain => Icons.place_outlined,
                          _Quick.record => Icons.videocam_outlined,
                          _Quick.done => null,
                        },
                        primary: quick == _Quick.done,
                        onPressed: () => _onQuick(quick),
                      ),
                  ]
                : const [],
          ),
          _YourText() => ChatOutgoingBubble(raised: true, child: Text(line.text)),
          _YourPin() => ChatOutgoingBubble(
            raised: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _PinBadge(number: line.number, label: '${strings.pin} ${line.number}'),
                const SizedBox(width: 8),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(line.label),
                      if (line.note case final note?) Text(note, style: const TextStyle(fontWeight: FontWeight.w400)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          _YourImage() => ChatImageBubble(
            image: MemoryImage(line.png),
            label: line.label,
            raised: true,
            onTap: _busy
                ? null
                : () {
                    if (line.recording case final recording?) {
                      _playRecording(recording);
                    } else {
                      unawaited(_startAnnotating(sentScreenshot: line.png));
                    }
                  },
          ),
        },
      ],
      if (_busy) ...[const SizedBox(height: 10), const ChatIncomingBubble(text: '…', raised: true)],
    ];

    final extras = <Widget>[
      if (_saved == null && _suggestions.isNotEmpty)
        card(
          Padding(
            padding: const EdgeInsets.all(10),
            child: SuggestionList(
              suggestions: _suggestions,
              voted: _voted,
              strings: strings,
              onLink: (s) => unawaited(_send(linkedTo: s)),
              onVote: (s) => unawaited(_toggleVote(s)),
            ),
          ),
        ),
      if (_error case final error?)
        card(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(error, style: TextStyle(color: scheme.error)),
            ),
          ),
        ),
      if (_pendingShot case final shot?)
        card(
          ChatAttachmentRow(
            key: const ValueKey('seaproof-pending-screenshot'),
            preview: Image.memory(shot, height: 40, width: 56, fit: BoxFit.cover, gaplessPlayback: true),
            title: _shotLabel,
            onTap: _busy ? null : _startAnnotating,
            removeTooltip: strings.removeScreenshot,
            removeKey: const ValueKey('seaproof-remove-screenshot'),
            onRemove: _busy ? null : () => setState(() => _pendingShot = null),
          ),
        ),
      if (_saved == null && _pins.isNotEmpty)
        card(
          ChatAttachmentRow(
            key: const ValueKey('seaproof-pending-pins'),
            preview: const SizedBox(width: 56, height: 40, child: Icon(Icons.place_outlined, color: pinColor)),
            title: '${strings.pins(_pins.length)} · ${strings.sentWithMessage}',
            removeTooltip: strings.removePins,
            removeKey: const ValueKey('seaproof-remove-pins'),
            onRemove: _busy ? null : _removePins,
          ),
        ),
      if (_pastedShot case final image?)
        card(
          KeyedSubtree(
            key: _pastedPreview,
            child: ChatAttachmentRow(
              key: const ValueKey('seaproof-pasted-screenshot'),
              preview: Image.memory(image.bytes, height: 40, width: 56, fit: BoxFit.cover, gaplessPlayback: true),
              title: strings.pastedScreenshot,
              onTap: _busy ? null : () => _startAnnotating(pasted: true),
              removeTooltip: strings.removeScreenshot,
              removeKey: const ValueKey('seaproof-remove-pasted-screenshot'),
              onRemove: _busy ? null : () => setState(() => _pastedShot = null),
            ),
          ),
        ),
      if (_sendRecording case final recording? when _saved == null)
        card(
          ChatAttachmentRow(
            key: const ValueKey('seaproof-pending-recording'),
            preview: Image.memory(
              recording.firstFrame,
              height: 40,
              width: 56,
              fit: BoxFit.cover,
              gaplessPlayback: true,
            ),
            title: strings.recordingLabel(recording.duration),
            leadingAction: Icons.play_arrow_outlined,
            onTap: _busy ? null : () => _playRecording(recording.apng),
            removeTooltip: strings.removeRecording,
            removeKey: const ValueKey('seaproof-remove-recording'),
            onRemove: _busy ? null : widget.onRemoveRecording,
          ),
        ),
    ];

    // Older lines fade, so the eye goes to the newest; hovering brings them back.
    final faded = [
      for (final (index, line) in lines.indexed)
        Opacity(opacity: !_chatHovered && index < lines.length - 8 ? 0.55 : 1, child: line),
    ];

    final grip = Semantics(
      label: strings.moveChat,
      child: Tooltip(
        message: strings.moveChat,
        excludeFromSemantics: true,
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: GestureDetector(
            key: const ValueKey('seaproof-move-chat'),
            behavior: HitTestBehavior.opaque,
            // Follows the finger from where it went down, not from where the drag was recognised.
            dragStartBehavior: DragStartBehavior.down,
            onPanUpdate: (d) => _dragChat(d.delta),
            onDoubleTap: () => setState(() {
              _chatOffset = Offset.zero;
              _movedOnLeft = null;
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Material(
                color: scheme.surface,
                elevation: 2,
                shape: const StadiumBorder(),
                child: const SizedBox(width: 44, height: 20, child: Icon(Icons.drag_indicator, size: 16)),
              ),
            ),
          ),
        ),
      ),
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _chatHovered = true),
      onExit: (_) => setState(() => _chatHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(_chatInset),
        decoration: BoxDecoration(
          // A thin frame when hovered, so there is something to take hold of.
          border: Border.all(color: _chatHovered ? scheme.outline.withValues(alpha: 0.7) : Colors.transparent),
          borderRadius: BorderRadius.circular(28),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // On touch screens there is no hover, so the grip is always there.
            AnimatedOpacity(
              opacity: _chatHovered || !wide ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: Center(child: grip),
            ),
            Flexible(
              child: ShaderMask(
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0xFF000000)],
                  stops: [0, 0.08],
                ).createShader(rect),
                blendMode: BlendMode.dstIn,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: size.height * (wide ? 0.6 : 0.44)),
                  child: ListView(
                    key: const ValueKey('seaproof-conversation'),
                    controller: _scroll,
                    shrinkWrap: true,
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(4, 24, 4, 4),
                    children: stepAside
                        ? [if (_pointing) ChatIncomingBubble(text: _pointingHint, raised: true)]
                        : faded,
                  ),
                ),
              ),
            ),
            if (!stepAside && extras.isNotEmpty)
              Flexible(
                child: ConstrainedBox(
                  key: const ValueKey('seaproof-extras'),
                  constraints: BoxConstraints(maxHeight: size.height * _extrasShare),
                  child: SingleChildScrollView(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: extras),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            if (_pointing) _pointingRow(context) else if (_noting == null) _composer(),
          ],
        ),
      ),
    );
  }

  Widget _pointingRow(BuildContext context) => Material(
    key: const ValueKey('seaproof-pointing'),
    color: Theme.of(context).colorScheme.surface,
    elevation: 6,
    shape: const StadiumBorder(side: BorderSide(color: pinColor, width: 2)),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
      child: Row(
        children: [
          const Icon(Icons.place_outlined, color: pinColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(_strings.pointingNow, style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
          TextButton(
            key: const ValueKey('seaproof-skip-pointing'),
            onPressed: _stopPointing,
            child: Text(_strings.skip),
          ),
        ],
      ),
    ),
  );

  Widget _composer() {
    final strings = _strings;
    final scheme = Theme.of(context).colorScheme;
    final hasEmail = _reporterEmail.isNotEmpty;
    final hint = _saved == null ? strings.descriptionHint : strings.addHint;
    final native = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    const descriptionKey = ValueKey('seaproof-description');
    final editor = native
        ? KeyedSubtree(
            key: descriptionKey,
            child: IosComposer(
              key: _iosComposer,
              controller: _description,
              hint: hint,
              onImage: _pasteScreenshot,
              enabled: !_busy,
              onFocus: _emailFocus.unfocus,
            ),
          )
        : ChatTextField(
            fieldKey: descriptionKey,
            controller: _description,
            hint: hint,
            maxLength: 10000,
            autofocus: true,
            onSubmit: () => unawaited(_send()),
          );

    return Material(
      key: const ValueKey('seaproof-composer'),
      color: scheme.surface,
      elevation: 6,
      borderRadius: BorderRadius.circular(26),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_saved == null && _showEmail)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      key: const ValueKey('seaproof-email'),
                      focusNode: _emailFocus,
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.done,
                      autofillHints: const [AutofillHints.email],
                      decoration: InputDecoration(labelText: strings.emailLabel, isDense: true),
                      onChanged: (_) => setState(() => _emailEdited = true),
                    ),
                    if (!_controller.isTesterMode && hasEmail)
                      CheckboxListTile(
                        key: const ValueKey('seaproof-may-contact'),
                        value: _mayContact,
                        onChanged: (v) => setState(() => _mayContact = v ?? false),
                        title: Text(strings.mayContact),
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                  ],
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Point, draw and record sit behind one plus, so the row stays clean.
                MenuAnchor(
                  menuChildren: [
                    MenuItemButton(
                      key: const ValueKey('seaproof-point'),
                      leadingIcon: const Icon(Icons.place_outlined, color: pinColor),
                      onPressed: _startPointing,
                      child: Text(strings.pointAtIt),
                    ),
                    if (widget.onAway != null)
                      MenuItemButton(
                        key: const ValueKey('seaproof-another-screen'),
                        leadingIcon: const Icon(Icons.layers_outlined),
                        onPressed: _goToAnotherScreen,
                        child: Text(strings.anotherScreen),
                      ),
                    if (_screenshot != null)
                      MenuItemButton(
                        key: const ValueKey('seaproof-mark'),
                        leadingIcon: const Icon(Icons.draw_outlined),
                        onPressed: () => unawaited(_startAnnotating()),
                        child: Text(strings.drawOnScreenshot),
                      ),
                    if (widget.onRecord != null)
                      MenuItemButton(
                        key: const ValueKey('seaproof-record'),
                        leadingIcon: const Icon(Icons.videocam_outlined),
                        onPressed: _record,
                        child: Text(strings.recordScreen),
                      ),
                  ],
                  builder: (context, menu, _) => IconButton(
                    key: const ValueKey('seaproof-plus'),
                    icon: AnimatedRotation(
                      turns: menu.isOpen ? 0.125 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: const Icon(Icons.add),
                    ),
                    tooltip: strings.addToReport,
                    onPressed: _busy ? null : () => menu.isOpen ? menu.close() : menu.open(),
                  ),
                ),
                Expanded(child: editor),
                if (_saved == null)
                  IconButton(
                    key: const ValueKey('seaproof-toggle-email'),
                    isSelected: _showEmail || hasEmail,
                    icon: Badge(isLabelVisible: hasEmail, child: const Icon(Icons.alternate_email)),
                    tooltip: hasEmail ? strings.editEmail : strings.addEmail,
                    onPressed: _busy ? null : _toggleEmail,
                  ),
                IconButton.filled(
                  key: const ValueKey('seaproof-send'),
                  icon: const Icon(Icons.arrow_upward),
                  tooltip: _busy ? strings.sending : strings.send,
                  onPressed: _busy ? null : () => unawaited(_send()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

enum _Added { screenshot, recording }

/// Testers see which environment they report from, and who they are signed in as.
class _TestStrip extends StatelessWidget {
  const _TestStrip({
    required this.label,
    required this.environment,
    required this.tester,
    required this.signInLabel,
    required this.signOutLabel,
    required this.onSignIn,
    required this.onSignOut,
  });

  final String label;
  final String? environment;
  final SeaproofTester? tester;
  final String signInLabel;
  final String signOutLabel;
  final VoidCallback? onSignIn;
  final VoidCallback? onSignOut;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final link = TextStyle(
      color: theme.colorScheme.primary,
      fontSize: 12,
      fontWeight: FontWeight.w600,
      decoration: TextDecoration.underline,
      decorationColor: theme.colorScheme.primary,
    );
    return Wrap(
      key: const ValueKey('seaproof-test-strip'),
      spacing: 10,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        // A small tag, not a button: it says which environment the report goes to.
        DecoratedBox(
          decoration: BoxDecoration(
            color: SeaproofTokens.ink,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: const Color(0x1FE8F0F5)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.circle, size: 8, color: Color(0xFFFF8A3D)),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: const TextStyle(color: Color(0xFFE8F0F5), fontSize: 11, fontWeight: FontWeight.w600),
                ),
                if (environment case final environment?) ...[
                  const SizedBox(width: 6),
                  Text(environment, style: const TextStyle(color: Color(0xFF9DB2C2), fontSize: 11)),
                ],
              ],
            ),
          ),
        ),
        if (tester case final tester?) ...[
          Text(
            '${tester.name ?? tester.email} · ${tester.group}',
            key: const ValueKey('seaproof-tester-name'),
            style: muted,
          ),
          _StripAction(
            key: const ValueKey('seaproof-tester-sign-out'),
            label: signOutLabel,
            style: link,
            onPressed: onSignOut,
          ),
        ] else if (onSignIn != null)
          _StripAction(
            key: const ValueKey('seaproof-tester-sign-in-button'),
            label: signInLabel,
            style: link,
            onPressed: onSignIn,
          ),
      ],
    );
  }
}

class _StripAction extends StatelessWidget {
  const _StripAction({super.key, required this.label, required this.style, required this.onPressed});

  final String label;
  final TextStyle style;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      onTap: onPressed,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Text(label, style: style),
      ),
    ),
  );
}

/// A signed-in tester asks for the fast track: a small, clear change may skip triage.
class _DoItNow extends StatelessWidget {
  const _DoItNow({required this.label, required this.hint, required this.value, required this.onChanged});

  final String label;
  final String hint;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Row(
        children: [
          Switch(
            key: const ValueKey('seaproof-do-it-now'),
            value: value,
            onChanged: onChanged,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                Text(hint, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickReply extends StatelessWidget {
  const _QuickReply({
    super.key,
    required this.label,
    required this.icon,
    required this.primary,
    required this.onPressed,
  });

  final String label;
  final IconData? icon;
  final bool primary;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final shape = const StadiumBorder();
    final child = Text(label);
    if (primary) {
      return FilledButton(
        style: FilledButton.styleFrom(shape: shape),
        onPressed: onPressed,
        child: child,
      );
    }
    return icon == null
        ? OutlinedButton(
            style: OutlinedButton.styleFrom(shape: shape),
            onPressed: onPressed,
            child: child,
          )
        : OutlinedButton.icon(
            style: OutlinedButton.styleFrom(shape: shape),
            onPressed: onPressed,
            icon: Icon(icon, size: 16),
            label: child,
          );
  }
}

/// The kinds of feedback as chips, each with its own colour and icon.
class _TypeChips extends StatelessWidget {
  const _TypeChips({required this.types, required this.selected, required this.labels, required this.onSelected});

  final List<FeedbackType> types;
  final FeedbackType selected;
  final Map<FeedbackType, String> labels;
  final ValueChanged<FeedbackType>? onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final type in types)
          Builder(
            builder: (context) {
              final colors = SeaproofTokens.typeColors(type, theme.brightness);
              final isSelected = type == selected;
              return Semantics(
                selected: isSelected,
                inMutuallyExclusiveGroup: true,
                child: Material(
                  key: ValueKey('seaproof-type-${type.name}'),
                  // The tint is see-through in the dark; on the surface it stays solid over the app.
                  color: isSelected
                      ? Color.alphaBlend(colors.tint, theme.colorScheme.surface)
                      : theme.colorScheme.surface,
                  shape: StadiumBorder(
                    side: isSelected
                        ? BorderSide(color: colors.tone, width: 1.5)
                        : BorderSide(color: theme.colorScheme.outlineVariant),
                  ),
                  child: InkWell(
                    customBorder: const StadiumBorder(),
                    onTap: onSelected == null ? null : () => onSelected!(type),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 40),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(SeaproofTokens.typeIcon(type), size: 16, color: colors.tone),
                            const SizedBox(width: 6),
                            Text(
                              labels[type]!,
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: colors.tone,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

class _Sent extends StatelessWidget {
  const _Sent({required this.strings, required this.number, required this.onClose, required this.showPoweredBy});

  final SeaproofStrings strings;
  final int? number;
  final VoidCallback onClose;
  final bool showPoweredBy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 96,
            height: 96,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, shape: BoxShape.circle),
            child: const SeaproofMark(),
          ),
          const SizedBox(height: 20),
          Text(strings.thanks, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Text(
            strings.thanksDetail,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          if (number case final number?) ...[
            const SizedBox(height: 14),
            DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Text('#$number', style: theme.textTheme.labelLarge?.copyWith(fontFamily: 'monospace')),
              ),
            ),
          ],
          const SizedBox(height: 20),
          TextButton(onPressed: onClose, child: Text(strings.close)),
          if (showPoweredBy) ...[const SizedBox(height: 12), _PoweredBy(strings: strings)],
        ],
      ),
    );
  }
}

/// Dims and softens the paused app, so what Seaproof shows over it stays readable whatever the
/// app looks like. While pointing it clears, so the user sees what they point at.
class _Veil extends StatelessWidget {
  const _Veil({required this.clear, required this.color});

  final bool clear;

  /// The app's own barrier colour, which replaces the dimming.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tint =
        color ??
        switch ((clear, dark)) {
          (true, false) => const Color(0x0F06202F),
          (true, true) => const Color(0x1F000000),
          (false, false) => const Color(0x5206202F),
          (false, true) => const Color(0xA6000000),
        };
    final duration = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: clear ? 0 : 6),
      duration: duration,
      builder: (context, sigma, child) => ClipRect(
        child: BackdropFilter(
          enabled: sigma > 0.1,
          filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          child: child,
        ),
      ),
      child: AnimatedContainer(duration: duration, color: tint),
    );
  }
}

/// A raised pill over the paused app, optionally tappable.
class _Pill extends StatelessWidget {
  const _Pill({super.key, required this.child, this.onTap, this.semanticLabel});

  final Widget child;
  final VoidCallback? onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Center(widthFactor: 1, child: child),
      ),
    );
    return Material(
      color: scheme.surface,
      elevation: 3,
      shape: StadiumBorder(side: BorderSide(color: scheme.outlineVariant)),
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? content
          : Semantics(
              button: true,
              label: semanticLabel,
              excludeSemantics: semanticLabel != null,
              child: InkWell(onTap: onTap, child: content),
            ),
    );
  }
}

/// A key hint, such as Esc.
class _Kbd extends StatelessWidget {
  const _Kbd(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(color: scheme.outlineVariant),
            top: BorderSide(color: scheme.outlineVariant),
            right: BorderSide(color: scheme.outlineVariant),
            bottom: BorderSide(color: scheme.outlineVariant, width: 2),
          ),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          child: Text(text, style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
        ),
      ),
    );
  }
}

/// The tabs as segments in the top pill.
class _PillTabs extends StatelessWidget {
  const _PillTabs({super.key, required this.tabs, required this.selected, required this.onSelected});

  final List<({_Tab value, String label, String? dot})> tabs;
  final _Tab selected;
  final ValueChanged<_Tab> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final tab in tabs)
          Semantics(
            selected: tab.value == selected,
            button: true,
            child: Material(
              color: tab.value == selected ? scheme.surfaceContainerHighest : Colors.transparent,
              shape: const StadiumBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => onSelected(tab.value),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 36),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          tab.label,
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: tab.value == selected ? scheme.onSurface : scheme.onSurfaceVariant,
                          ),
                        ),
                        if (tab.dot case final dot?) ...[
                          const SizedBox(width: 6),
                          Semantics(
                            label: dot,
                            child: const Icon(Icons.circle, size: 8, color: SeaproofTokens.signal),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// A pin's number, as on the screen and the screenshot.
class _PinBadge extends StatelessWidget {
  const _PinBadge({required this.number, required this.label});

  final int number;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    excludeSemantics: true,
    child: Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: const BoxDecoration(color: pinColor, shape: BoxShape.circle),
      child: Text(
        '$number',
        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
      ),
    ),
  );
}

/// What is under the pointer, named as the pin will be.
class _PickLabel extends StatelessWidget {
  const _PickLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: pinColor, borderRadius: BorderRadius.circular(8)),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
        ),
      ),
    ),
  );
}

/// The pins on the screen, drawn like on the screenshot, and the outline under the pointer.
class _PinsPainter extends CustomPainter {
  _PinsPainter({required this.pins, required this.hover, required this.width});

  final List<Pin> pins;
  final PointedElement? hover;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    paintPins(canvas, pins, width: width);
    if (hover case final hover?) {
      final box = hover.box.inflate(pinPadding);
      canvas
        ..drawRRect(
          RRect.fromRectAndRadius(box.inflate(4), const Radius.circular(12)),
          Paint()..color = pinColor.withValues(alpha: 0.18),
        )
        ..drawRRect(
          RRect.fromRectAndRadius(box, const Radius.circular(8)),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = pinColor,
        );
    }
  }

  @override
  bool shouldRepaint(_PinsPainter old) => old.pins != pins || old.hover != hover || old.width != width;
}

/// A small field at a new pin: what is wrong here. Enter keeps it, Esc or Skip goes on without.
/// The grip moves it, and where it is let go is where the note is drawn.
class _NoteField extends StatefulWidget {
  const _NoteField({super.key, required this.pin, required this.area, required this.strings, required this.onDone});

  final Pin pin;
  final Size area;
  final SeaproofStrings strings;
  final void Function(String? note, Offset? position) onDone;

  @override
  State<_NoteField> createState() => _NoteFieldState();
}

class _NoteFieldState extends State<_NoteField> {
  final TextEditingController _text = TextEditingController();
  Offset? _position;

  static const double _height = 48;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  double get _width => math.min(300, widget.area.width - 16);

  /// Beside the number; on a narrow screen, where neither side fits, below the pin.
  Offset get _initial {
    final badge = widget.pin.badge;
    final top = math.max(8.0, badge.dy - _height / 2);
    if (badge.dx + 18 + _width <= widget.area.width - 8) return Offset(badge.dx + 18, top);
    if (badge.dx - 18 - _width >= 8) return Offset(badge.dx - 18 - _width, top);
    final below = widget.pin.element?.box.bottom ?? widget.pin.point.dy + 20;
    return Offset(8, math.min(below + pinPadding + 10, widget.area.height - _height - 8));
  }

  void _done(String? note) => widget.onDone(note?.trim().isEmpty ?? true ? null : note!.trim(), _position);

  @override
  Widget build(BuildContext context) {
    final position = _position ?? _initial;
    final strings = widget.strings;
    return Positioned(
      left: position.dx,
      top: position.dy,
      width: _width,
      child: Material(
        color: SeaproofTokens.ink,
        elevation: 8,
        borderRadius: BorderRadius.circular(14),
        child: Theme(
          data: ThemeData.dark(),
          child: Row(
            children: [
              Semantics(
                label: strings.moveNote,
                child: MouseRegion(
                  cursor: SystemMouseCursors.grab,
                  child: GestureDetector(
                    key: const ValueKey('seaproof-move-note'),
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (d) => setState(() {
                      final next = (_position ?? _initial) + d.delta;
                      _position = Offset(
                        next.dx.clamp(0, math.max(0, widget.area.width - _width)),
                        next.dy.clamp(0, math.max(0, widget.area.height - _height)),
                      );
                    }),
                    child: const SizedBox(width: 28, height: _height, child: Icon(Icons.drag_indicator, size: 18)),
                  ),
                ),
              ),
              Expanded(
                child: TextField(
                  key: const ValueKey('seaproof-note'),
                  controller: _text,
                  // The field appears because the user just tapped: it is what they act on next.
                  autofocus: true,
                  maxLength: 500,
                  buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
                  textInputAction: TextInputAction.done,
                  onSubmitted: _done,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: strings.noteHint,
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('seaproof-save-note'),
                tooltip: strings.saveNote,
                icon: const Icon(Icons.check, color: Colors.white),
                onPressed: () => _done(_text.text),
              ),
              TextButton(
                key: const ValueKey('seaproof-skip-note'),
                onPressed: () => widget.onDone(null, null),
                child: Text(strings.skip),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small "Powered by seaproof" link at the bottom of the panel, on plans that keep it. The plan
/// decides on the server ([SeaproofController.showPoweredBy]); the app cannot turn it off (ADR 0037).
class _PoweredBy extends StatelessWidget {
  const _PoweredBy({required this.strings});

  /// Where it leads; the parameters tell the site which widget sent the visitor.
  static final Uri url = Uri.parse('https://seaproof.io/?utm_source=widget&utm_medium=powered-by&utm_content=flutter');

  final SeaproofStrings strings;

  Future<void> _open() async {
    try {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    } on Object catch (e) {
      // A link that cannot open must never get in the way of feedback.
      debugPrint('Seaproof: could not open $url ($e).');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final style = (theme.textTheme.labelSmall ?? const TextStyle()).copyWith(
      color: muted,
      fontSize: 11,
      fontWeight: FontWeight.w500,
      height: 1.2,
    );
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Semantics(
          link: true,
          hint: strings.opensInBrowser,
          child: InkWell(
            key: const ValueKey('seaproof-powered-by'),
            borderRadius: BorderRadius.circular(999),
            onTap: () => unawaited(_open()),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SeaproofMark(size: 16, color: muted, waterOpacity: 0.2),
                  const SizedBox(width: 5),
                  Text.rich(
                    TextSpan(
                      text: '${strings.poweredBy} ',
                      children: [
                        TextSpan(
                          text: 'seaproof',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onSurface,
                            letterSpacing: -0.1,
                          ),
                        ),
                      ],
                    ),
                    style: style,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
