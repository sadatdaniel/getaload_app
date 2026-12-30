import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/shared/ui.dart';

void main() {
  testWidgets('a settings group with one row: heading and row are separate for screen readers', (t) async {
    final handle = t.ensureSemantics();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              SettingsGroup(
                title: 'Server control',
                description: 'What it is for.',
                children: [SettingsRow(title: 'Get server control', subtitle: 'With a code', onTap: () {})],
              ),
            ],
          ),
        ),
      ),
    );
    expect(t.getSemantics(find.text('Get server control')).label, 'Get server control\nWith a code');
    handle.dispose();
  });
}
