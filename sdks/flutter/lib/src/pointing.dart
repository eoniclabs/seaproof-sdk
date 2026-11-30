import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/semantics.dart';

/// What kind of element a pin points at, as a person would name it.
enum PinRole {
  /// Something to press.
  button,

  /// A link.
  link,

  /// A text field.
  field,

  /// A heading.
  heading,

  /// A picture or icon.
  image,

  /// A checkbox.
  checkbox,

  /// One of several options, such as a radio button.
  option,

  /// An on/off switch.
  toggle,

  /// A slider.
  slider,
}

/// What the user pointed at: the element's box and how to name it.
@immutable
class PointedElement {
  /// Creates a pointed element.
  const PointedElement({required this.box, this.role, this.name});

  /// The element's box, in the host's logical pixels.
  final Rect box;

  /// Its role, or null when it has none that is clear.
  final PinRole? role;

  /// Its accessible name, or null when it has none or is masked. Typed values are never read.
  final String? name;
}

/// One pin, numbered from 1 in the order it was placed.
@immutable
class Pin {
  /// Creates a pin.
  const Pin({required this.number, required this.point, this.element, this.note, this.notePosition});

  /// Its number, from 1.
  final int number;

  /// Where the user tapped, in the host's logical pixels.
  final Offset point;

  /// The element there, or null for a spot on the screen.
  final PointedElement? element;

  /// What the user wrote at the pin, if anything.
  final String? note;

  /// Where the user moved the note so it covers nothing: its top-left corner. Null beside the number.
  final Offset? notePosition;

  /// A copy with the note, or its position, changed.
  Pin copyWith({String? note, Offset? notePosition}) => Pin(
    number: number,
    point: point,
    element: element,
    note: note ?? this.note,
    notePosition: notePosition ?? this.notePosition,
  );

  /// Where the pin's number sits: on the outline's top-right corner, or on the spot itself.
  Offset get badge => switch (element?.box) {
    final box? => Offset(box.right + pinPadding, box.top - pinPadding),
    null => point,
  };
}

/// Space between an element and its outline.
const double pinPadding = 4;

/// Above this share of the screen, an element is a layout container, not what the user means.
const double _maxShare = 0.4;
const int _maxName = 60;

/// The semantics identifier of Seaproof's own widgets, which pointing skips.
const String seaproofSemanticsIdentifier = 'seaproof';

/// The element at [position] (global logical pixels) in the semantics tree under [root].
///
/// [toLocal] turns a global rectangle into the host's coordinates. Seaproof's own widgets are
/// skipped, an element covering more than 40 % of [screen] counts as none, and [isMasked] and
/// obscured (password) fields give an element without a name. Values typed into fields are never
/// read, only what the field is called.
PointedElement? elementAt(
  Offset position, {
  required SemanticsNode root,
  required double devicePixelRatio,
  required Size screen,
  required Rect Function(Rect global) toLocal,
  bool Function(Rect local)? isMasked,
}) {
  final found = _visit(root, Matrix4.identity(), position, devicePixelRatio);
  if (found == null) {
    return null;
  }

  final (node, globalBox) = found;
  final box = toLocal(globalBox);
  final area = screen.width * screen.height;
  if (box.isEmpty || (area > 0 && box.width * box.height / area > _maxShare)) {
    return null;
  }

  final data = node.getSemanticsData();
  final flags = data.flagsCollection;
  final masked = flags.isObscured || (isMasked?.call(box) ?? false);
  final label = data.label.trim().isNotEmpty ? data.label : data.tooltip;
  return PointedElement(box: box, role: _roleOf(flags), name: masked || label.trim().isEmpty ? null : _clip(label));
}

/// The deepest meaningful node under the point, with its box in global logical pixels.
(SemanticsNode, Rect)? _visit(SemanticsNode node, Matrix4 parent, Offset position, double ratio) {
  final transform = node.transform == null ? parent : parent.multiplied(node.transform!);
  final physical = MatrixUtils.transformRect(transform, node.rect);
  final rect = Rect.fromLTRB(
    physical.left / ratio,
    physical.top / ratio,
    physical.right / ratio,
    physical.bottom / ratio,
  );
  final data = node.getSemanticsData();
  if (data.identifier == seaproofSemanticsIdentifier || data.flagsCollection.isHidden) {
    return null;
  }

  // The root may be smaller than the screen in tests; its children are still searched.
  if (!rect.contains(position) && node.parent != null) {
    return null;
  }

  final children = <SemanticsNode>[];
  node.visitChildren((child) {
    children.add(child);
    return true;
  });
  // Later children paint on top, so they are what the user sees.
  for (final child in children.reversed) {
    if (_visit(child, transform, position, ratio) case final found?) {
      return found;
    }
  }

  return node.parent != null && _meaningful(data) ? (node, rect) : null;
}

bool _meaningful(SemanticsData data) {
  final flags = data.flagsCollection;
  return data.label.trim().isNotEmpty ||
      data.tooltip.trim().isNotEmpty ||
      flags.isButton ||
      flags.isLink ||
      flags.isTextField ||
      flags.isImage ||
      flags.isSlider ||
      data.hasAction(SemanticsAction.tap);
}

PinRole? _roleOf(SemanticsFlags flags) {
  if (flags.isTextField) return PinRole.field;
  if (flags.isLink) return PinRole.link;
  if (flags.isSlider) return PinRole.slider;
  if (flags.isChecked != ui.CheckedState.none) {
    return flags.isInMutuallyExclusiveGroup ? PinRole.option : PinRole.checkbox;
  }
  if (flags.isToggled != ui.Tristate.none) return PinRole.toggle;
  if (flags.isButton) return PinRole.button;
  if (flags.isHeader) return PinRole.heading;
  if (flags.isImage) return PinRole.image;
  return null;
}

String _clip(String text) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return flat.length > _maxName ? '${flat.substring(0, _maxName - 1)}…' : flat;
}

/// `Button "Pay 349 kr"`, `Image`, `"Shipping"` or null, with [roles] in the user's language.
String? pinLabel(PointedElement? element, Map<PinRole, String> roles) {
  if (element == null) {
    return null;
  }
  final role = element.role == null ? null : roles[element.role];
  final name = element.name;
  if (role != null && name != null) return '$role "$name"';
  return role ?? (name == null ? null : '"$name"');
}

/// The text that tells the team what the pins point at, one line per pin, with what was written there.
/// [pin] is the word for a pin ("Pin") and [spot] what a pin on no element points at.
String pinMessage(List<Pin> pins, {required Map<PinRole, String> roles, required String pin, required String spot}) => [
  for (final p in pins)
    '$pin ${p.number}: ${pinLabel(p.element, roles) ?? spot}'
        '${p.note?.trim().isNotEmpty ?? false ? ': "${p.note!.trim()}"' : ''}',
].join('\n');

/// The point of [rect] closest to [point]: where a line from a pin meets its note.
Offset nearestPoint(Offset point, Rect rect) =>
    Offset(point.dx.clamp(rect.left, rect.right), point.dy.clamp(rect.top, rect.bottom));

/// The Seaproof signal colour of pins and outlines.
const Color pinColor = Color(0xFFE8590C);
const Color _noteInk = Color(0xFF0A1F2E);

/// Draws numbered pins, an outline around each element, and the notes into [png], a screenshot
/// of the host. [scale] is image pixels per logical pixel. The result has the screenshot's size.
Future<Uint8List> drawPins(Uint8List png, List<Pin> pins, {required double scale}) async {
  final codec = await ui.instantiateImageCodec(png);
  final frame = await codec.getNextFrame();
  codec.dispose();
  final image = frame.image;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..drawImage(image, Offset.zero, Paint());
  paintPins(canvas, pins, scale: scale, width: image.width.toDouble());
  final picture = recorder.endRecording();
  final result = await picture.toImage(image.width, image.height);
  picture.dispose();
  image.dispose();
  final bytes = await result.toByteData(format: ui.ImageByteFormat.png);
  result.dispose();
  return bytes!.buffer.asUint8List();
}

/// Paints [pins] at [scale]: outlines, numbers and notes. Shared by the screenshot and the screen.
/// [width] keeps notes inside the picture.
void paintPins(Canvas canvas, List<Pin> pins, {double scale = 1, double? width, bool drawNotes = true}) {
  final stroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = math.max(3, 3 * scale)
    ..color = pinColor;
  final radius = 12 * scale;
  for (final pin in pins) {
    final center = pin.badge * scale;
    if (pin.element case final element?) {
      final pad = pinPadding * scale;
      final box = Rect.fromLTRB(
        element.box.left * scale - pad,
        element.box.top * scale - pad,
        element.box.right * scale + pad,
        element.box.bottom * scale + pad,
      );
      canvas.drawRRect(RRect.fromRectAndRadius(box, Radius.circular(8 * scale)), stroke);
    } else {
      canvas.drawCircle(center, radius * 1.6, stroke);
    }
    canvas.drawCircle(center, radius, Paint()..color = pinColor);
    final number = TextPainter(
      text: TextSpan(
        text: '${pin.number}',
        style: TextStyle(color: const Color(0xFFFFFFFF), fontSize: 13 * scale, fontWeight: FontWeight.w700),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    number.paint(canvas, center - Offset(number.width / 2, number.height / 2));
    number.dispose();
    if (drawNotes) {
      _paintNote(canvas, pin, scale, width ?? double.infinity);
    }
  }
}

/// Where [pin]'s note is drawn, at [scale] in a picture [width] wide; null without a note.
Rect? noteRect(Pin pin, {double scale = 1, double width = double.infinity}) {
  final layout = _noteLayout(pin, scale, width);
  layout?.text.dispose();
  return layout?.box;
}

({TextPainter text, Rect box})? _noteLayout(Pin pin, double scale, double width) {
  final note = pin.note?.trim() ?? '';
  if (note.isEmpty) {
    return null;
  }
  final pad = 8 * scale;
  final text = TextPainter(
    text: TextSpan(
      text: note,
      style: TextStyle(color: const Color(0xFFFFFFFF), fontSize: 13 * scale, fontWeight: FontWeight.w600, height: 1.35),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 4,
    ellipsis: '…',
  )..layout(maxWidth: 240 * scale);
  final size = Size(text.width + pad * 2, text.height + pad * 2);
  final center = pin.badge * scale;
  final radius = 12 * scale;
  final gap = 6 * scale;
  final Offset topLeft;
  if (pin.notePosition case final moved?) {
    topLeft = moved * scale;
  } else {
    final right = center.dx + radius + gap;
    final left = right + size.width <= width ? right : math.max(0.0, center.dx - radius - gap - size.width);
    topLeft = Offset(left, math.max(0, center.dy - size.height / 2));
  }
  return (text: text, box: topLeft & size);
}

void _paintNote(Canvas canvas, Pin pin, double scale, double width) {
  final layout = _noteLayout(pin, scale, width);
  if (layout == null) {
    return;
  }
  final (:text, :box) = layout;
  final center = pin.badge * scale;
  final radius = 12 * scale;
  if (pin.notePosition != null) {
    // A moved note keeps a line to its pin, from the edge of the number's circle.
    final end = nearestPoint(center, box);
    final direction = end - center;
    final start = direction.distance == 0 ? center : center + direction / direction.distance * radius;
    canvas.drawLine(
      start,
      end,
      Paint()
        ..color = _noteInk
        ..strokeWidth = math.max(2, 2 * scale),
    );
  }
  canvas.drawRRect(RRect.fromRectAndRadius(box, Radius.circular(8 * scale)), Paint()..color = _noteInk);
  text.paint(canvas, box.topLeft + Offset(8 * scale, 8 * scale));
  text.dispose();
}
