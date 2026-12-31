import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/shared/select.dart';
import 'package:getaload/shared/ui.dart';
import 'package:getaload/state/selection.dart';

void main() {
  setUp(watchPresses);
  late Selection sel;
  late List<String> opened, menus, moved;
  var deleted = 0;

  Future<void> show(WidgetTester t) async {
    sel = Selection();
    opened = [];
    menus = [];
    moved = [];
    deleted = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              final ids = [for (var i = 0; i < 5; i++) 'f$i'];
              sel.show(ids);
              return SelectArea(
                selection: sel,
                columns: () => 1,
                onOpen: opened.add,
                shortcuts: {const SingleActivator(LogicalKeyboardKey.delete): () => deleted++},
                child: ListView(
                  children: [
                    const TextField(),
                    for (final id in ids)
                      DragTarget<String>(
                        onAcceptWithDetails: (d) => moved.add('${sel.chosen.join(',')}>$id'),
                        builder: (_, _, _) => SelectTile(
                          selection: sel,
                          id: id,
                          onOpen: () => opened.add(id),
                          onMenu: (at) {
                            menus.add(id);
                            showContextMenu(context, at, [const MenuAction('x')]);
                          },
                          dragLabel: () => id,
                          child: SizedBox(height: 60, width: 300, child: Text(id)),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Future<TestGesture> mouse(WidgetTester t) async {
    final g = await t.createGesture(kind: PointerDeviceKind.mouse);
    await g.addPointer(location: Offset.zero);
    addTearDown(g.removePointer);
    return g;
  }

  Future<void> click(WidgetTester t, TestGesture g, String id) async {
    await g.moveTo(t.getCenter(find.text(id)));
    await t.pump();
    await g.down(t.getCenter(find.text(id)));
    await g.up();
    await t.pump();
  }

  testWidgets('mouse: click selects, Shift and Ctrl add, double-click opens', (t) async {
    await show(t);
    final g = await mouse(t);
    await click(t, g, 'f1');
    expect(
      [sel.chosen, opened],
      [
        {'f1'},
        isEmpty,
      ],
    );
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await click(t, g, 'f3');
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(sel.chosen, {'f1', 'f2', 'f3'});
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await click(t, g, 'f2');
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(sel.chosen, {'f1', 'f3'});
    await click(t, g, 'f0');
    await click(t, g, 'f0');
    expect(opened, ['f0']);
  });

  testWidgets('touch: a tap opens, nothing is selected', (t) async {
    await show(t);
    await t.tap(find.text('f1'));
    expect(
      [opened, sel.chosen],
      [
        ['f1'],
        isEmpty,
      ],
    );
  });

  testWidgets('touch: a long press starts choosing, then taps add and remove until nothing is left', (t) async {
    await show(t);
    await t.longPress(find.text('f1'));
    await t.pump();
    expect(
      [sel.chosen, sel.picking, menus],
      [
        {'f1'},
        true,
        isEmpty,
      ],
    );
    await t.tap(find.text('f3'));
    await t.longPress(find.text('f3')); // another long press keeps it
    await t.pump();
    expect(
      [sel.chosen, opened],
      [
        {'f1', 'f3'},
        isEmpty,
      ],
    );
    await t.tap(find.text('f1'));
    await t.tap(find.text('f3'));
    await t.pump();
    expect([sel.chosen, sel.picking], [isEmpty, false]);
    await t.tap(find.text('f2'));
    expect(opened, ['f2']);
  });

  testWidgets('keyboard: arrows, Enter and the shortcuts, but not while typing', (t) async {
    await show(t);
    final g = await mouse(t);
    await click(t, g, 'f1');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    expect(
      [sel.chosen, opened, deleted],
      [
        {'f2'},
        ['f2'],
        1,
      ],
    );
    await t.tap(find.byType(TextField));
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(
      [opened, deleted],
      [
        ['f2'],
        1,
      ],
    );
  });

  testWidgets('dragging with the mouse takes the selection along', (t) async {
    await show(t);
    final g = await mouse(t);
    sel.all();
    sel.choose('f4', toggle: true);
    await g.moveTo(t.getCenter(find.text('f0')));
    await g.down(t.getCenter(find.text('f0')));
    await t.pump(const Duration(seconds: 1)); // holding the button is not a long press
    expect(menus, isEmpty);
    await g.moveBy(const Offset(0, 30));
    await t.pump();
    await g.moveTo(t.getCenter(find.text('f4')));
    await t.pump();
    await g.up();
    await t.pump();
    expect(moved, ['f0,f1,f2,f3>f4']);
  });

  testWidgets('a right click elsewhere while a menu is open opens the menu there', (t) async {
    await show(t);
    await t.tap(find.text('f0'), buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    final at = t.getBottomLeft(find.text('f4')) + const Offset(700, -10);
    expect(menus, ['f0']);
    await t.tapAt(at, buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(menus, ['f0', 'f4']);
    expect(find.text('x'), findsOneWidget);
  });
}
