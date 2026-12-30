import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/core/app_update.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('newer versions', () {
    expect(isNewer('0.2.1', '0.2.0'), isTrue);
    expect(isNewer('0.10.0', '0.9.9'), isTrue); // numbers, not text
    expect(isNewer('0.2.0', '0.2.0'), isFalse);
    expect(isNewer('0.1.9', '0.2.0'), isFalse);
    expect(isNewer('0.2.0', 'dev'), isTrue); // a local build takes any release
  });

  test('checksum of one APK', () {
    const sums = 'aaa111  getaload-0.2.0-arm64-v8a.apk\nBBB222  getaload-0.2.0-armeabi-v7a.apk\n';
    expect(checksumFor(sums, 'getaload-0.2.0-armeabi-v7a.apk'), 'bbb222');
    expect(checksumFor(sums, 'getaload-0.2.0-x86_64.apk'), '');
  });

  group('the latest release', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const base = 'https://github.com/sadatdaniel/getaload_app/releases/download/v0.9.0';
    // What GitHub answers for a release with these files (names as the release workflow makes them).
    Future<AppRelease?> look(List<String> files, {String sums = '', int status = 200, String abi = 'arm64-v8a'}) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('getaload/system'),
        (c) async => c.method == 'abi' ? abi : null,
      );
      return http.runWithClient(
        latestRelease,
        () => MockClient((r) async {
          if (r.url.path.endsWith('checksums.txt')) return http.Response(sums, 200);
          expect(r.url.toString(), 'https://api.github.com/repos/sadatdaniel/getaload_app/releases/latest');
          return http.Response(
            jsonEncode({
              'tag_name': 'v0.9.0',
              'body': 'New things',
              'assets': [
                for (final f in files) {'name': f, 'browser_download_url': '$base/$f'},
              ],
            }),
            status,
          );
        }),
      );
    }

    const files = ['checksums.txt', 'getaload-0.9.0-arm64-v8a.apk', 'getaload-0.9.0-armeabi-v7a.apk'];
    const sums = 'aa11  getaload-0.9.0-arm64-v8a.apk\nbb22  getaload-0.9.0-armeabi-v7a.apk\n';

    test('offers the APK for this phone with its checksum', () async {
      final r = (await look(files, sums: sums))!;
      expect([r.version, r.apkUrl, r.sha256], ['0.9.0', '$base/getaload-0.9.0-arm64-v8a.apk', 'aa11']);
      expect((await look(files, sums: sums, abi: 'armeabi-v7a'))!.sha256, 'bb22');
    });

    test('offers nothing without a fitting APK, a checksum or a release', () async {
      expect(await look(files, sums: sums, abi: 'riscv64'), isNull);
      expect(await look(files.sublist(1), sums: sums), isNull);
      expect(await look(files, status: 404), isNull);
      expect(look(files, sums: 'cc33  something-else.apk'), throwsException);
      expect(look(files, status: 500), throwsException);
    });
  });
}
