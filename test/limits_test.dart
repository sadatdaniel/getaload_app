// Settings, Network: the speed limits, against a small server on this computer.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/core/api.dart';
import 'package:getaload/core/servers.dart';
import 'package:getaload/shared/server_screen.dart';

void main() {
  testWidgets('a limit in MB/s, or none; the other one stays; only with server control', (t) async {
    HttpOverrides.global = null; // real requests, to this computer only
    FlutterSecureStorage.setMockInitialValues({});
    var limits = {'down': 2500000, 'up': 0};
    final by = <String?>[];
    final server = (await t.runAsync(() => HttpServer.bind('127.0.0.1', 0)))!;
    server.listen((r) async {
      final body = await utf8.decoder.bind(r).join();
      if (r.uri.path == '/v1/limits') {
        if (r.method == 'PUT') {
          limits = (jsonDecode(body) as Map).cast<String, int>();
          by.add(r.headers.value('authorization'));
        }
        r.response.write(jsonEncode(limits));
      } else {
        r.response.statusCode = 404;
      }
      await r.response.close();
    });
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 60));
      }
    }

    final me = Server(url: 'http://127.0.0.1:${server.port}', token: 't', name: 'Home', user: 'Maya', adminKey: 'key');
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ServerScreen(servers: Servers(), server: me, only: 'network'),
          ),
        ),
      ),
    );
    await settle();
    expect(find.textContaining('At most 2.5 MB/s.'), findsOneWidget);
    expect(find.textContaining('No limit.'), findsOneWidget);

    await t.tap(find.text('Downloads'));
    await settle();
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '2.5');
    await t.enterText(find.byType(TextField), 'fast');
    await t.tap(find.text('Save'));
    await t.pump();
    expect(find.text('A number, such as 5 or 2.5'), findsOneWidget);
    await t.enterText(find.byType(TextField), '10,5');
    await t.tap(find.text('Save'));
    await settle();
    expect(limits, {'down': 10500000, 'up': 0});
    expect(by, ['Bearer key'], reason: 'the admin key, not the sign-in');

    await t.tap(find.text('Uploads'));
    await settle();
    await t.enterText(find.byType(TextField), '1');
    await t.testTextInput.receiveAction(TextInputAction.done); // Enter
    await settle();
    expect(limits, {'down': 10500000, 'up': 1000000});
    await t.tap(find.text('Downloads'));
    await settle();
    await t.enterText(find.byType(TextField), '');
    await t.tap(find.text('Save'));
    await settle();
    expect(limits, {'down': 0, 'up': 1000000});
    await t.pumpWidget(const SizedBox());
    await t.runAsync(() => server.close(force: true));
  });
}
