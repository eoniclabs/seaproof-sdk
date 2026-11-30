import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seaproof/src/pointing.dart';

const roles = {
  PinRole.button: 'Button',
  PinRole.link: 'Link',
  PinRole.field: 'Field',
  PinRole.heading: 'Heading',
  PinRole.image: 'Image',
  PinRole.checkbox: 'Checkbox',
  PinRole.option: 'Option',
  PinRole.toggle: 'Switch',
  PinRole.slider: 'Slider',
};

void main() {
  PointedElement? pointAt(WidgetTester tester, Offset position, {bool Function(Rect)? isMasked}) {
    final root =
        tester.binding.rootPipelineOwner.semanticsOwner?.rootSemanticsNode ??
        tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!;
    return elementAt(
      position,
      root: root,
      devicePixelRatio: tester.view.devicePixelRatio,
      screen: tester.view.physicalSize / tester.view.devicePixelRatio,
      toLocal: (r) => r,
      isMasked: isMasked,
    );
  }

  Future<void> pumpPage(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Checkout', key: ValueKey('title')),
            ElevatedButton(key: const ValueKey('pay'), onPressed: () {}, child: const Text('Pay 349 kr')),
            const SizedBox(
              width: 300,
              child: TextField(
                key: ValueKey('email'),
                decoration: InputDecoration(labelText: 'Email'),
              ),
            ),
            const SizedBox(
              width: 300,
              child: TextField(
                key: ValueKey('password'),
                obscureText: true,
                decoration: InputDecoration(labelText: 'Password'),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  testWidgets('names the element under the point as a person would', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpPage(tester);
    await tester.enterText(find.byKey(const ValueKey('email')), 'jane@example.com');
    await tester.pump();

    final pay = pointAt(tester, tester.getCenter(find.byKey(const ValueKey('pay'))))!;
    expect(pinLabel(pay, roles), 'Button "Pay 349 kr"');
    expect((pay.box.center - tester.getCenter(find.byKey(const ValueKey('pay')))).distance, lessThan(8));

    final email = pointAt(tester, tester.getCenter(find.byKey(const ValueKey('email'))))!;
    expect(pinLabel(email, roles), 'Field "Email"', reason: 'what the field is called, never what was typed');

    final password = pointAt(tester, tester.getCenter(find.byKey(const ValueKey('password'))))!;
    expect(password.name, isNull);

    final masked = pointAt(tester, tester.getCenter(find.byKey(const ValueKey('pay'))), isMasked: (_) => true)!;
    expect(masked.name, isNull);
    handle.dispose();
  });

  testWidgets('skips Seaproof itself and treats a large container as no element', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            Semantics(label: 'Whole page', container: true, child: const SizedBox.expand()),
            Positioned(
              left: 0,
              top: 0,
              width: 100,
              height: 100,
              child: Semantics(
                identifier: seaproofSemanticsIdentifier,
                container: true,
                label: 'Veil',
                child: const SizedBox.expand(),
              ),
            ),
          ],
        ),
      ),
    );
    expect(pointAt(tester, const Offset(50, 50)), isNull);
    handle.dispose();
  });

  test('writes one line per pin, with the note', () {
    const button = PointedElement(box: Rect.fromLTWH(0, 0, 10, 10), role: PinRole.button, name: 'Pay');
    expect(
      pinMessage(
        const [
          Pin(number: 1, point: Offset.zero, element: button),
          Pin(number: 2, point: Offset(5, 5), note: ' Charges twice '),
        ],
        roles: roles,
        pin: 'Pin',
        spot: 'a spot on the screen',
      ),
      'Pin 1: Button "Pay"\nPin 2: a spot on the screen: "Charges twice"',
    );
  });

  testWidgets('draws the pins into the screenshot at its scale', (tester) async {
    await tester.runAsync(() async {
      final recorder = PictureRecorder();
      Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 200, 100), Paint()..color = Colors.white);
      final image = await recorder.endRecording().toImage(200, 100);
      final png = (await image.toByteData(format: ImageByteFormat.png))!.buffer.asUint8List();
      final marked = await drawPins(png, const [
        Pin(number: 1, point: Offset(20, 20), note: 'Here', notePosition: Offset(40, 30)),
      ], scale: 2);
      final codec = await instantiateImageCodec(marked);
      final frame = await codec.getNextFrame();
      expect(frame.image.width, 200);
      final pixels = (await frame.image.toByteData())!;
      // The number's circle around (20, 20) × 2, below the digit, is the signal colour.
      final offset = (58 * 200 + 40) * 4;
      expect([pixels.getUint8(offset), pixels.getUint8(offset + 1), pixels.getUint8(offset + 2)], [0xE8, 0x59, 0x0C]);
    });
  });
}
