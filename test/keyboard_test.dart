// The keyboard on the website: the ring, "/" and "?".
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/shared/focus_ring.dart';
import 'package:getaload/shared/search_field.dart';
import 'package:getaload/state/place.dart';
import 'package:getaload/web/shortcuts.dart';

void main() {
  final navigator = GlobalKey<NavigatorState>();
  String? query;

  Future<void> show(WidgetTester t, {int tab = 0}) => t.pumpWidget(
    MaterialApp(
      navigatorKey: navigator,
      builder: (_, child) => FocusRing(
        child: WebShortcuts(navigator: navigator, place: Place(), files: null, child: child!),
      ),
      home: Scaffold(
        body: IndexedStack(
          index: tab,
          children: [
            ListView(
              children: [
                TextButton(onPressed: () {}, child: const Text('one')),
                for (var i = 0; i < 40; i++) SizedBox(height: 40, child: Text('row $i')),
              ],
            ),
            Column(
              children: [
                SearchField(value: query, hint: 'Search', onChanged: (q) => query = q),
                TextButton(onPressed: () {}, child: const Text('two')),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  Finder ring() => find.descendant(of: find.byType(FocusRing), matching: find.byType(Positioned));

  testWidgets('Tab draws a ring that follows; the mouse takes it away', (t) async {
    await show(t);
    expect(ring(), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    final button = t.getRect(find.byType(TextButton).first), at = t.getRect(ring());
    expect(at.overlaps(button) && at.width <= button.width + 6, isTrue, reason: '$at around $button');
    t.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(20);
    await t.pumpAndSettle();
    expect(t.getRect(ring()).bottom, at.bottom - 20);
    t.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(300);
    await t.pumpAndSettle();
    expect(ring(), findsNothing, reason: 'its button is out of view');
    t.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
    await t.pumpAndSettle();
    expect(ring(), findsOneWidget);
    await t.tapAt(const Offset(400, 300));
    await t.pumpAndSettle();
    expect(ring(), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('"/" goes to the search on screen, and is a letter while someone types', (t) async {
    query = null;
    Future<void> slash() => t.sendKeyEvent(LogicalKeyboardKey.slash, character: '/');
    bool typing() => t.widget<EditableText>(find.byType(EditableText, skipOffstage: false)).focusNode.hasFocus;
    await show(t);
    await slash();
    await t.pump();
    expect(typing(), isFalse, reason: 'the search is on another page');
    await show(t, tab: 1);
    await slash();
    await t.pump();
    expect(typing(), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.slash, character: '?');
    await t.pumpAndSettle();
    expect(find.text('Keyboard shortcuts'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the list of keys fits small windows and large text', (t) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    for (final size in const [Size(320, 568), Size(640, 340), Size(1366, 768)]) {
      t.view.physicalSize = size;
      await show(t, tab: 1);
      await t.sendKeyEvent(LogicalKeyboardKey.slash, character: '?');
      await t.pumpAndSettle();
      expect(find.text('Keyboard shortcuts'), findsOneWidget);
      expect(t.takeException(), isNull, reason: '$size');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('"?" lists the keys, once; "/" stays out of the window behind it', (t) async {
    await show(t, tab: 1);
    for (var i = 0; i < 2; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.slash, character: '?');
      await t.pumpAndSettle();
      expect(find.text('Keyboard shortcuts'), findsOneWidget);
    }
    await t.sendKeyEvent(LogicalKeyboardKey.slash, character: '/');
    await t.pump();
    expect(t.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isFalse);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('Keyboard shortcuts'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.slash, character: '?');
    await t.pumpAndSettle();
    expect(find.text('Keyboard shortcuts'), findsOneWidget, reason: 'it opens again');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
