import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/shared/ui.dart';

void main() {
  setUp(watchPresses);
  Future<void> show(WidgetTester t, Size size, void Function(BuildContext) open) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(onPressed: () => open(c), child: const Text('open')),
          ),
        ),
      ),
    );
  }

  testWidgets('fingers get a sheet with rows of at least 48 px, a mouse the compact menu', (t) async {
    var picked = '';
    await show(t, const Size(400, 800), (c) {
      showContextMenu(c, Offset.zero, title: 'film.mkv', [
        MenuAction('Play', icon: Icons.play_arrow, onTap: () => picked = 'play'),
        const MenuAction.divider(),
        MenuAction('Delete', danger: true, onTap: () => picked = 'delete'),
      ]);
    });
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(t.getSize(find.widgetWithText(ListTile, 'Delete')).height, greaterThanOrEqualTo(48));
    await t.tap(find.text('Delete'));
    await t.pumpAndSettle();
    expect((picked, find.byType(BottomSheet).evaluate().length), ('delete', 0));

    await t.tap(find.text('open'), kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    await t.tap(find.text('Play'), kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(picked, 'play');
  });

  testWidgets('a menu opened as the button goes down (the player) closes with Escape and stays closed', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) => showContextMenu(c, e.position, [const MenuAction('Play')]),
          ),
        ),
      ),
    );
    for (var i = 0; i < 2; i++) {
      await t.tapAt(const Offset(300, 200), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
      await t.pumpAndSettle();
      expect(find.text('Play'), findsOneWidget);
    }
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('Play'), findsNothing);
  });

  testWidgets('the text of a question can be selected and copied', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    await show(t, const Size(1000, 800), (c) => confirm(c, title: 'Sure?', body: const Text('Read me'), action: 'Yes'));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tapAt(t.getCenter(find.text('Read me')), kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    for (final key in [LogicalKeyboardKey.keyA, LogicalKeyboardKey.keyC]) {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(key);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
    }
    expect(copied, 'Read me');
  });

  testWidgets('a panel is a sheet in small windows and a dialog in others; its buttons stay in view', (t) async {
    for (final (size, sheets) in const [(Size(360, 640), 1), (Size(1366, 768), 0), (Size(640, 360), 0)]) {
      await show(t, size, (c) {
        showPanel(
          c,
          (c) => Panel(
            title: 'Many choices',
            content: ListView(children: [for (var i = 0; i < 60; i++) Text('Choice $i')]),
            actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Done'))],
          ),
        );
      });
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNWidgets(sheets), reason: '$size');
      expect(t.getRect(find.text('Done')).bottom, lessThanOrEqualTo(size.height), reason: '$size');
      await t.tap(find.text('Done'));
      await t.pumpAndSettle();
      expect(find.text('Many choices'), findsNothing);
    }
  });
}
