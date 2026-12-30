// The player's subtitles, the same for both ways of playing: in the apps mpv reads and times them; in the browser we
// read the files ourselves (browsers only know WebVTT, and media_kit's web player never shows even that).
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart' hide Playable, Playlist;

import '../core/api.dart';
import 'media.dart';
import '../core/proxy.dart' if (dart.library.js_interop) '../core/proxy_web.dart';
import '../core/settings.dart';
import 'subtitles.dart';

class PlayerSubs extends ChangeNotifier {
  final Player _player;
  final dynamic _mpv; // null in the browser
  PlayerSubs(this._player, this._mpv);

  /// The chosen track of subtitle 1 and 2 ('no' = off), and how many seconds later each is shown.
  final chosen = ['no', 'no'];
  final delay = [0.0, 0.0];
  bool _off = false; // the person switched subtitles off: the next file doesn't switch them on again
  final _files = <SubtitleSource>[]; // browser
  final _cues = <String, List<Cue>>{}; // browser, by URL

  /// What can be chosen: (id, name, where it comes from).
  List<(String, String, String)> get tracks => _mpv == null
      ? [for (final f in _files) (f.url, langName(f.language) ?? f.title, f.title)]
      : [
          for (final t in _player.state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no'))
            (
              t.id,
              langName(t.language ?? '') ?? (t.title?.isNotEmpty == true ? t.title! : 'Track ${t.id}'),
              [t.title, t.codec].where((x) => x?.isNotEmpty == true).join(' · '),
            ),
        ];

  /// Adds the item's subtitle files and switches the best one on: a preferred language first, else the first file.
  Future<void> open(Playable item) async {
    chosen.setAll(0, ['no', 'no']);
    _files.clear();
    _cues.clear();
    final want = [
      ...AppSettings.instance.preferredLanguages.split(','),
      AppSettings.instance.subtitleLanguage,
    ].where((l) => l.isNotEmpty).map(langCode);
    final best =
        want.map((l) => item.subtitles.where((s) => langCode(s.language) == l).firstOrNull).nonNulls.firstOrNull ??
        item.subtitles.firstOrNull;
    for (final s in item.subtitles) {
      await add(s, item.via, show: s == best && !_off);
    }
    notifyListeners();
  }

  Future<void> add(SubtitleSource s, Server? via, {bool show = true}) async {
    if (_mpv != null) {
      final u = await LocalProxy.instance.wrap(s.url, via);
      await _mpv.command(['sub-add', u, show ? 'select' : 'auto', s.title, s.language]);
      await refresh();
    } else {
      _files.add(s);
      if (show) await pick(0, s.url);
    }
    notifyListeners();
  }

  /// Takes a file out of the list again (it was replaced by another one).
  Future<void> remove(String id) async {
    await _mpv?.command(['sub-remove', id]);
    _files.removeWhere((f) => f.url == id);
    notifyListeners();
  }

  /// mpv may have chosen a track by itself (one inside the video).
  Future<void> refresh() async {
    if (_mpv != null) chosen[0] = await _mpv.getProperty('sid') as String;
  }

  Future<void> pick(int n, String id) async {
    if (n == 0) _off = id == 'no';
    if (id != 'no' && chosen[1 - n] == id) await pick(1 - n, 'no'); // one track can't be both lines
    if (_mpv != null) {
      await _mpv.setProperty(n == 0 ? 'sid' : 'secondary-sid', id);
    } else if (id != 'no' && _cues[id] == null) {
      final f = _files.firstWhere((f) => f.url == id);
      _cues[id] = parseSubtitles(decodeSubtitle(await http.readBytes(Uri.parse(f.url))));
      if (_cues[id]!.isEmpty) throw ApiError(0, '${f.title} has no subtitles the browser can show.');
    }
    chosen[n] = id;
    notifyListeners();
  }

  Future<void> shift(int n, double seconds) async {
    delay[n] += seconds;
    await _mpv?.setProperty(n == 0 ? 'sub-delay' : 'secondary-sub-delay', '${delay[n]}');
    notifyListeners();
  }

  /// Browser only: both lines at this moment.
  List<String> linesAt(Duration at) => [
    for (final n in [0, 1])
      cueText(_cues[chosen[n]] ?? const [], at - Duration(milliseconds: (delay[n] * 1000).round())),
  ];
}
