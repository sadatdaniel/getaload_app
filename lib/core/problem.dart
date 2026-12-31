// What went wrong, in words that help: one table for the whole app. The technical text stays available as details.

import 'format.dart';

/// What helps, when it is something the person can do in the app.
enum Fix { signInToSite, connectDrive }

class Problem {
  final String text;
  final Fix? fix;
  final String details; // the original text; empty when [text] already says it all
  const Problem(this.text, {this.fix, this.details = ''});
}

const _signedOut = 'This site wants you to be signed in.';

// The first one that matches counts, so the specific ones come first.
final _known = <(RegExp, String, Fix?)>[
  (
    RegExp(r'waiting for disk space: needs (\d+) MiB, (\d+) MiB free'),
    r'Waiting for space on the server: needs $1, $2 is free.',
    null,
  ),
  (RegExp(r'waiting for disk space|no space left', caseSensitive: false), 'The server is running out of space.', null),
  (
    RegExp(
      r"confirm you.re not a bot|sign in to|log ?in required|login required|members.only|private video|--cookies",
      caseSensitive: false,
    ),
    _signedOut,
    Fix.signInToSite,
  ),
  (
    RegExp(r'(?:server answered|HTTP Error) (?:401|403)|forbidden', caseSensitive: false),
    'The site refused. It may want you to be signed in.',
    Fix.signInToSite,
  ),
  (
    RegExp(
      r'(?:server answered|HTTP Error) (?:404|410)|video unavailable|no longer available|has been removed',
      caseSensitive: false,
    ),
    "It isn't there any more.",
    null,
  ),
  (RegExp(r'(?:server answered|HTTP Error) (429|5\d\d)'), r'The site is busy or has a problem ($1).', null),
  (
    RegExp(r'not available in your country|geo.?restrict', caseSensitive: false),
    "The site doesn't offer this in the server's country.",
    null,
  ),
  (
    RegExp(r'prohibited IP|not a permitted destination'),
    "This address is on a private network. The server doesn't open those.",
    null,
  ),
  (
    RegExp(r'no such host|name resolution|lookup .* on ', caseSensitive: false),
    "This address doesn't exist, or the site is down.",
    null,
  ),
  (RegExp(r'gdrive provider is switched off'), 'Google Drive is switched off on this server.', null),
  (
    RegExp(r'gdrive|google.*(?:token|not connected)|invalid_grant', caseSensitive: false),
    "Google Drive isn't connected.",
    Fix.connectDrive,
  ),
  (RegExp(r'no peers found'), 'Nobody is sharing this torrent right now.', null),
  (
    RegExp(r'unsupported (?:source|url)', caseSensitive: false),
    "This can't be downloaded. Use a web link, a magnet link or a .torrent file.",
    null,
  ),
  (RegExp(r'the file on the server changed'), 'The file changed on the site meanwhile. Add the link again.', null),
  (
    RegExp(r'yt-dlp could not be installed|video downloads are not available'),
    "This server can't download from video sites right now.",
    null,
  ),
  (RegExp(r'^Cannot reach https?://|^https?://\S+ did not answer$|^Failed to fetch'), "Can't reach your server.", null),
  (
    RegExp(
      r'timed? ?out|connection (?:refused|reset|closed)|stopped sending|unexpected EOF|giving up after|TLS handshake',
      caseSensitive: false,
    ),
    'The connection to the site broke off.',
    null,
  ),
];

// Text written for people who run servers, not for the person downloading.
final _technical = RegExp(
  r'^ERROR|https?://|dial |yt-dlp|ffmpeg|rclone|exit status|internal error|Exception|\w+Error\b|HTTP \d{3}|[{}<>]',
);

Problem explain(Object error) {
  final raw = '$error'.trim();
  for (final (pattern, text, fix) in _known) {
    final m = pattern.firstMatch(raw);
    if (m == null) continue;
    String value(Match g) {
      final v = m[int.parse(g[1]!)]!;
      return pattern.pattern.contains('MiB') ? fmtBytes(int.parse(v) << 20) : v; // sizes, in the units of the app
    }

    return Problem(text.replaceAllMapped(RegExp(r'\$(\d)'), value), fix: fix, details: raw);
  }
  if (raw.isEmpty || _technical.hasMatch(raw)) return Problem("That didn't work.", details: raw);
  return Problem(raw[0].toUpperCase() + raw.substring(1)); // the server's own sentences are written for people
}
