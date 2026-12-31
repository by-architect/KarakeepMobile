import 'package:flutter_test/flutter_test.dart';
import 'package:linkstow/features/bookmarks/presentation/widgets/reel_scroll.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('only a fresh swipe at a stable edge changes bookmarks', (
    tester,
  ) async {
    ScrollEdges edges = (top: true, bottom: false);
    final moves = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ReelScroll(
          edgesAt: (_) async => edges,
          onSwipe: moves.add,
          child: const ColoredBox(color: Colors.black),
        ),
      ),
    );
    final page = find.byType(ReelScroll);
    await tester.drag(page, const Offset(0, 120));
    await tester.pump();
    expect(moves, [-1]);

    final scroll = await tester.startGesture(tester.getCenter(page));
    await scroll.moveBy(const Offset(0, -120));
    edges = (top: false, bottom: true);
    await scroll.up();
    await tester.pump();
    expect(moves, [-1]);

    await tester.drag(page, const Offset(0, -120));
    await tester.pump();
    expect(moves, [-1, 1]);

    final append = await tester.startGesture(tester.getCenter(page));
    await append.moveBy(const Offset(0, -120));
    edges = (top: false, bottom: false);
    await append.up();
    await tester.pump();
    expect(moves, [-1, 1]);

    edges = (top: true, bottom: true);
    await tester.drag(page, const Offset(0, 25));
    await tester.drag(page, const Offset(180, 80));
    final left = await tester.startGesture(tester.getCenter(page));
    final right = await tester.startGesture(
      tester.getCenter(page) + const Offset(40, 0),
    );
    await left.moveBy(const Offset(0, -120));
    await left.up();
    await right.up();
    await tester.pump();
    expect(moves, [-1, 1]);
  });
}
