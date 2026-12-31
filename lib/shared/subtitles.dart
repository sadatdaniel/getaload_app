// Subtitle files: reading them (the browser can't show .srt itself), telling which video one belongs to, sending one
// from this device, and the "Find subtitles" window. Searching and downloading happen on the server only.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/problem.dart';
import '../core/settings.dart';
import 'ui.dart';

// ---- reading ----

class Cue {
  final Duration start, end;
  final String text;
  const Cue(this.start, this.end, this.text);
}

/// ponytail: UTF-8, UTF-16 with a mark, else Latin-1. Old files in other encodings (Cyrillic, Arabic) come out wrong
/// in the browser; add an encoding choice if that comes up. The apps' player (mpv) detects them.
String decodeSubtitle(Uint8List b) {
  if (b.length > 1 && (b[0] == 0xFF && b[1] == 0xFE || b[0] == 0xFE && b[1] == 0xFF)) {
    final d = ByteData.sublistView(b);
    final little = b[0] == 0xFF ? Endian.little : Endian.big;
    return String.fromCharCodes([for (var i = 2; i + 1 < b.length; i += 2) d.getUint16(i, little)]);
  }
  try {
    return utf8.decode(b);
  } on FormatException {
    return latin1.decode(b);
  }
}

final _time = RegExp(r'(?:(\d+):)?(\d{1,2}):(\d{2})[.,](\d{1,3})');

Duration _at(Match m) => Duration(
  hours: int.parse(m[1] ?? '0'),
  minutes: int.parse(m[2]!),
  seconds: int.parse(m[3]!),
  milliseconds: int.parse(m[4]!.padRight(3, '0')),
);

/// SubRip and WebVTT blocks, and the dialogue lines of ASS/SSA (as plain text), in time order.
List<Cue> parseSubtitles(String s) {
  final out = <Cue>[];
  void add(Iterable<Match> times, String text) {
    final clean = text
        .replaceAll(RegExp(r'<[^>]*>|\{\\[^}]*\}'), '')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .trim();
    if (times.length >= 2 && clean.isNotEmpty) out.add(Cue(_at(times.first), _at(times.elementAt(1)), clean));
  }

  s = s.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  for (final line in s.split('\n').where((l) => l.startsWith('Dialogue:'))) {
    final f = line.split(',');
    if (f.length > 9) add(_time.allMatches('${f[1]} ${f[2]}'), f.skip(9).join(',').replaceAll(RegExp(r'\\[Nn]'), '\n'));
  }
  if (out.isEmpty) {
    for (final block in s.split(RegExp(r'\n[ \t]*\n'))) {
      final lines = block.trim().split('\n');
      final i = lines.indexWhere((l) => l.contains('-->'));
      if (i >= 0) add(_time.allMatches(lines[i]), lines.skip(i + 1).join('\n'));
    }
  }
  return out..sort((a, b) => a.start.compareTo(b.start));
}

String cueText(List<Cue> cues, Duration at) =>
    cues.where((c) => c.start <= at && at < c.end).map((c) => c.text).join('\n');

// ---- which video a file belongs to ----

String stemOf(String name) => name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;

/// What follows the video's name in a subtitle's name ("Film.en.srt" for "Film.mkv" gives "en"), or null when it
/// belongs to another video ("Film 2.srt" and "Show E10.srt" are not for "Film" and "Show E1").
String? subtitleTag(String subtitle, String video) {
  final base = stemOf(video).toLowerCase(), sub = stemOf(subtitle);
  if (!sub.toLowerCase().startsWith(base)) return null;
  final rest = sub.substring(base.length);
  if (rest.isEmpty) return '';
  return RegExp(r'^[._-]').hasMatch(rest) ? rest.substring(1) : null;
}

const _languages = {
  'ar': 'Arabic',
  'bg': 'Bulgarian',
  'bn': 'Bengali',
  'cs': 'Czech',
  'da': 'Danish',
  'de': 'German',
  'el': 'Greek',
  'en': 'English',
  'es': 'Spanish',
  'et': 'Estonian',
  'fa': 'Persian',
  'fi': 'Finnish',
  'fr': 'French',
  'he': 'Hebrew',
  'hi': 'Hindi',
  'hr': 'Croatian',
  'hu': 'Hungarian',
  'id': 'Indonesian',
  'it': 'Italian',
  'ja': 'Japanese',
  'ko': 'Korean',
  'ms': 'Malay',
  'nl': 'Dutch',
  'no': 'Norwegian',
  'pl': 'Polish',
  'pt': 'Portuguese',
  'pt-br': 'Portuguese (Brazil)',
  'ro': 'Romanian',
  'ru': 'Russian',
  'sk': 'Slovak',
  'sl': 'Slovenian',
  'sr': 'Serbian',
  'sv': 'Swedish',
  'th': 'Thai',
  'tr': 'Turkish',
  'uk': 'Ukrainian',
  'ur': 'Urdu',
  'vi': 'Vietnamese',
  'zh': 'Chinese',
};
// Three-letter codes (OpenSubtitles, Matroska) that don't start with their two-letter code.
const _long = {
  'ces': 'cs', 'cze': 'cs', 'deu': 'de', 'ger': 'de', 'dut': 'nl', 'ell': 'el', 'gre': 'el', 'est': 'et', //
  'fas': 'fa', 'per': 'fa', 'chi': 'zh', 'zho': 'zh', 'zht': 'zh', 'ind': 'id', 'msa': 'ms', 'may': 'ms',
  'pob': 'pt-br', 'por': 'pt', 'pol': 'pl', 'ron': 'ro', 'rum': 'ro', 'slk': 'sk', 'slo': 'sk', 'slv': 'sl',
  'spa': 'es', 'srp': 'sr', 'scc': 'sr', 'swe': 'sv', 'tur': 'tr', 'ukr': 'uk', 'jpn': 'ja', 'nob': 'no',
  'ben': 'bn', 'bul': 'bg', 'dan': 'da', 'hrv': 'hr',
};

/// One code per language, whichever way it was written: "eng", "EN" and "English" are all "en".
String langCode(String c) {
  c = c.toLowerCase();
  if (_languages.containsKey(c)) return c;
  for (final MapEntry(:key, :value) in _languages.entries) {
    if (value.toLowerCase() == c) return key;
  }
  return _long[c] ?? (c.length == 3 && _languages.containsKey(c.substring(0, 2)) ? c.substring(0, 2) : c);
}

/// The language in what follows a video's name: "en" of "en.2" (the second English one) and of "forced.en". It stands
/// at the end; further in front "No" can be part of a title.
String languageOf(String tag) => tag
    .split(RegExp(r'[._ ]+'))
    .reversed
    .take(2)
    .firstWhere((p) => _languages.containsKey(langCode(p)), orElse: () => '');

/// "English" for a known code, else null.
String? langName(String c) => _languages[langCode(c)];

// ---- sending one from this device ----

/// Saves a subtitle file on the server, named after [video] or (without) as it is in [dir]. Returns its path.
Future<String> uploadSubtitle(Api api, String name, Uint8List data, {String? video, String? dir}) async {
  final r = await api.call('POST', '/v1/subtitles/upload', {
    'name': name,
    'data': base64Encode(data),
    'video': ?video,
    'dir': ?dir,
  });
  return r['path'];
}

// ---- finding one online ----

/// The "Find subtitles" window for a video on the server. Every one the person takes is saved next to the video, as many
/// as they like. In the player [show] puts one on the picture and [drop] takes a deleted one off it.
Future<void> findSubtitles(
  BuildContext context,
  Api api,
  String video, {
  Future<void> Function(String path)? show,
  Future<void> Function(String path)? drop,
}) => showPopup(
  context,
  'Find subtitles',
  beside: show != null,
  (_) => _Find(api: api, video: video, show: show, drop: drop),
);

class _Find extends StatefulWidget {
  final Api api;
  final String video;
  final Future<void> Function(String path)? show, drop;
  const _Find({required this.api, required this.video, this.show, this.drop});
  @override
  State<_Find> createState() => _FindState();
}

class _FindState extends State<_Find> {
  final _query = TextEditingController();
  List<Map<String, dynamic>> _titles = [], _subs = [];
  Map<String, dynamic>? _title; // the chosen film or series
  Map<String, dynamic> _guess = {};
  bool _busy = true, _change = false;
  String _error = '', _trying = '', _shown = '';
  final _saved = <String, String>{}; // what this window saved: its address online, and its path
  String _lang = AppSettings.instance.subtitleLanguage;

  String get _name => widget.video.split('/').last;

  @override
  void initState() {
    super.initState();
    _search(_name);
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await f();
    } catch (e) {
      _error = e is ApiError && e.status == 404 ? 'Update the server to search for subtitles.' : e.toString();
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _search(String q) => _run(() async {
    _title = null;
    _subs = [];
    final r = await widget.api.call('GET', '/v1/subtitles/titles?q=${Uri.encodeQueryComponent(q)}');
    // Another name for the same file: it is still that episode.
    _guess = {'season': ?_guess['season'], 'episode': ?_guess['episode'], ...r['guess'] as Map<String, dynamic>};
    _titles = (r['titles'] as List).cast();
    if (_query.text.isEmpty) _query.text = [_guess['name'], ?_guess['year'], ?_episode].join(' ');
    if (r['exact'] == true) {
      _change = false;
      await _pick(_titles.first);
    } else {
      _change = true;
      _error = _titles.isEmpty
          ? 'No film or series found. Try a shorter name, or paste its IMDb link.'
          : 'Not sure which one this is. Choose it above; if it is not there, paste its IMDb link.';
    }
  });

  String? get _episode {
    final s = _guess['season'], e = _guess['episode'];
    return e == null ? null : 'S${'$s'.padLeft(2, '0')}E${'$e'.padLeft(2, '0')}';
  }

  Future<void> _pick(Map<String, dynamic> t) async {
    _title = t;
    _subs = [];
    var id = t['id'] as String;
    if (t['type'] == 'series') {
      if (_episode == null) {
        _change = true;
        _error = 'Add the episode, for example S01E02.';
        return;
      }
      id += ':${_guess['season']}:${_guess['episode']}';
    }
    final q = Uri(queryParameters: {'type': '${t['type']}', 'id': id, 'filename': _name}).query;
    _subs = (await widget.api.call('GET', '/v1/subtitles?$q') as List).cast();
    if (_subs.isEmpty) _error = 'No subtitles for this title yet.';
  }

  Future<void> _try(String url, Future<void> Function() f) async {
    setState(() {
      _trying = url;
      _error = '';
    });
    try {
      await f();
    } catch (e) {
      _error = explain(e).text;
    }
    if (mounted) setState(() => _trying = '');
  }

  // Saves it, if it isn't yet, and shows it in the player.
  Future<void> _use(Map<String, dynamic> s) => _try(s['url'], () async {
    final url = s['url'] as String;
    if (_saved[url] == null) {
      final r = await widget.api.call('POST', '/v1/subtitles/save', {
        'url': url,
        'video': widget.video,
        'lang': langCode(s['lang'] ?? ''),
      });
      _saved[url] = r['path'];
      Api.filesChanged.value++;
    }
    await widget.show?.call(_saved[url]!);
    _shown = url;
  });

  Future<void> _delete(String url) => _try(url, () async {
    await widget.drop?.call(_saved[url]!);
    if (_shown == url) _shown = '';
    await widget.api.delete(_saved[url]!, forever: true); // only ever one this window saved itself
    _saved.remove(url);
    Api.filesChanged.value++;
  });

  Widget _result(Map<String, dynamic> s, int number) {
    final url = s['url'] as String, saved = _saved.containsKey(url), playing = widget.show != null;
    final on = saved && url == _shown && playing;
    return SettingsRow(
      title: (s['label'] as String?) ?? '${langName(_lang) ?? _lang} $number',
      subtitle: on
          ? 'On the video now. Wrong timing? Use another one; you keep them all.'
          : saved
          ? 'Saved next to the video'
          : s['subtitleFileName'] ?? s['addon'],
      trailing: saved && (on || !playing)
          ? IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Delete this one',
              onPressed: _trying.isEmpty ? () => _delete(url) : null,
            )
          : TextButton(
              onPressed: _trying.isEmpty ? () => _use(s) : null,
              child: Text(
                url == _trying
                    ? 'Loading…'
                    : playing
                    ? 'Use'
                    : 'Save',
              ),
            ),
    );
  }

  String _label(Map<String, dynamic> t) => [t['name'], if (t['year'] != null) '(${t['year']})'].join(' ');

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final langs = {_lang, for (final s in _subs) langCode(s['lang'] ?? '')}.toList()
      ..sort((a, b) => (langName(a) ?? a).compareTo(langName(b) ?? b));
    final shown = _subs.where((s) => langCode(s['lang'] ?? '') == _lang).toList();
    final t = _title;
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 8),
      child: SettingsGroup(
        children: [
          SettingsRow(
            title: t == null ? _name : [_label(t), if (t['type'] == 'series') ?_episode].join(' · '),
            subtitle: t == null ? null : 'Recognised from the file name',
            trailing: TextButton(
              onPressed: () => setState(() => _change = !_change),
              child: Text(_change ? 'Close' : 'Change'),
            ),
            below: !_change
                ? null
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FieldWithButton(
                        field: TextField(
                          controller: _query,
                          autofocus: true,
                          decoration: const InputDecoration(hintText: 'Film, series and S01E02, or IMDb link'),
                          onSubmitted: _search,
                        ),
                        button: FilledButton(onPressed: () => _search(_query.text), child: const Text('Search')),
                      ),
                      for (final o in _titles)
                        ListTile(
                          dense: true,
                          selected: o == t,
                          leading: Icon(o['type'] == 'series' ? Icons.tv : Icons.movie_outlined, size: 18),
                          title: Text(_label(o)),
                          onTap: () => _run(() async {
                            _change = false;
                            await _pick(o);
                          }),
                        ),
                    ],
                  ),
          ),
          if (_subs.isNotEmpty)
            SettingsRow(
              title: 'Language',
              trailing: Builder(
                builder: (b) => TextButton.icon(
                  iconAlignment: IconAlignment.end,
                  icon: const Icon(Icons.expand_more, size: 18),
                  label: Text(langName(_lang) ?? _lang),
                  onPressed: () => showContextMenu(context, anchorOf(b), [
                    for (final l in langs)
                      MenuAction(
                        langName(l) ?? l,
                        checked: l == _lang,
                        onTap: () => setState(() => AppSettings.instance.subtitleLanguage = _lang = l),
                      ),
                  ]),
                ),
              ),
            ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(_error, style: TextStyle(color: cs.onSurfaceVariant)),
            ),
          if (!_busy && _subs.isNotEmpty && shown.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'None in ${langName(_lang) ?? _lang}. Choose another language above.',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
          if (!_busy)
            for (final (i, s) in shown.indexed) _result(s, i + 1),
        ],
      ),
    );
  }
}
