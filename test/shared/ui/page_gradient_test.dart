import 'package:alisten/shared/ui/page_gradient.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _gradient = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Color(0x80000000), Color(0xE0000000)],
);

void main() {
  Future<void> pump(
    WidgetTester tester, {
    Gradient gradient = _gradient,
    Size size = const Size(200, 300),
    Widget? sibling,
  }) {
    tester.view
      ..physicalSize = size * 2
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    return tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          fit: StackFit.expand,
          children: [
            PageGradient(gradient: gradient),
            ?sibling,
          ],
        ),
      ),
    );
  }

  Finder still() => find.descendant(
    of: find.byType(PageGradient),
    matching: find.byWidgetPredicate(
      (widget) => widget.runtimeType.toString() == '_StillGradient',
    ),
  );
  final desktop = TargetPlatformVariant.desktop();

  testWidgets('draws one image in device pixels instead of the gradient', (
    tester,
  ) async {
    await pump(tester);

    expect(
      still(),
      paints..drawImageRect(
        source: const Rect.fromLTWH(0, 0, 400, 600),
        destination: const Rect.fromLTWH(0, 0, 200, 300),
      ),
    );
    expect(still(), isNot(paints..rect()));
  }, variant: desktop);

  testWidgets('keeps the image while only the page around it repaints', (
    tester,
  ) async {
    final count = ValueNotifier(0);
    addTearDown(count.dispose);
    await pump(
      tester,
      sibling: ValueListenableBuilder(
        valueListenable: count,
        builder: (context, value, _) => Text('$value'),
      ),
    );
    final first = _imageOf(tester);

    count.value++;
    await tester.pump();

    expect(_imageOf(tester), same(first));
  }, variant: desktop);

  testWidgets('draws a new image when the gradient or the size changes', (
    tester,
  ) async {
    await pump(tester);
    final first = _imageOf(tester);

    await pump(
      tester,
      gradient: const LinearGradient(
        colors: [Color(0x80FFFFFF), Color(0xE0FFFFFF)],
      ),
    );
    final second = _imageOf(tester);
    expect(second, isNot(same(first)));

    await pump(tester, size: const Size(300, 300));
    expect(_imageOf(tester), isNot(same(second)));
    expect(
      still(),
      paints..drawImageRect(source: const Rect.fromLTWH(0, 0, 600, 600)),
    );
  }, variant: desktop);

  testWidgets('phones paint the gradient directly', (tester) async {
    await pump(tester);

    expect(still(), findsNothing);
    expect(
      find.byType(PageGradient),
      paints..rect(rect: const Rect.fromLTWH(0, 0, 200, 300)),
    );
    expect(find.byType(PageGradient), isNot(paints..drawImageRect()));
  }, variant: TargetPlatformVariant.mobile());

  testWidgets('takes taps like the painted box it replaces', (tester) async {
    await pump(tester);

    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      result,
      const Offset(100, 100),
      tester.view.viewId,
    );

    expect(
      result.path.any((entry) => entry.target == tester.renderObject(still())),
      isTrue,
    );
  }, variant: desktop);
}

Object? _imageOf(WidgetTester tester) {
  Object? image;
  final canvas = TestRecordingCanvas();
  tester
      .renderObject(find.byType(PageGradient))
      .paint(TestRecordingPaintingContext(canvas), Offset.zero);
  for (final call in canvas.invocations) {
    if (call.invocation.memberName == #drawImageRect) {
      image = call.invocation.positionalArguments.first;
    }
  }
  return image;
}
