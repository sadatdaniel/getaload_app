import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/core/problem.dart';

void main() {
  test('errors say what happened and what helps, and keep the original', () {
    for (final (raw, text, fix) in [
      (
        "ERROR: [example] demo: Sign in to confirm you're not a bot. Use --cookies-from-browser or --cookies",
        'This site wants you to be signed in.',
        Fix.signInToSite,
      ),
      ('server answered 403', 'The site refused. It may want you to be signed in.', Fix.signInToSite),
      ('server answered 503', 'The site is busy or has a problem (503).', null),
      ('giving up after 5 retries: server answered 404', "It isn't there any more.", null),
      ('giving up after 5 retries: unexpected EOF', 'The connection to the site broke off.', null),
      (
        'Get "https://x.test/a": dial tcp: lookup x.test: no such host',
        "This address doesn't exist, or the site is down.",
        null,
      ),
      (
        'waiting for disk space: needs 812 MiB, 300 MiB free',
        'Waiting for space on the server: needs 812 MiB, 300 MiB is free.',
        null,
      ),
      ('the gdrive provider is switched off', 'Google Drive is switched off on this server.', null),
      (
        'Cannot reach https://home.test (XMLHttpRequest error). Is this origin in server.cors?',
        "Can't reach your server.",
        null,
      ),
      ('internal error: runtime error: index out of range', "That didn't work.", null),
      ('', "That didn't work.", null),
    ]) {
      final p = explain(raw);
      expect((p.text, p.fix, p.details), (text, fix, raw), reason: raw);
    }
  });

  test('what the server already says plainly stays as it is', () {
    final p = explain('this torrent is already downloading in another account on this server');
    expect((p.text, p.details), ('This torrent is already downloading in another account on this server', ''));
  });
}
