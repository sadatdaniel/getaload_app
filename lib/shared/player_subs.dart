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
  bool get off => _off;
  final names = <String>{}; // the files that can be chosen already
  String _item = '';
  final _files = <SubtitleSource>[]; // browser
  final _cues = <String, List<Cue>>{}; // browser, by URL

  /// What can be chosen: (id, name, where it comes from).
  /// Several of one language are numbered: English, English 2.
  List<(String, String, String)> get tracks {
    final seen = <String, int>{};
    String numbered(String name) {
      final n = seen[name] = (seen[name] ?? 0) + 1;
      return n == 1 ? name : '$name $n';
    }

    return _mpv == null
        ? [for (final f in _files) (f.url, numbered(langName(f.language) ?? f.title), f.title)]
        : [
            for (final t in _player.state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no'))
              (
                t.id,
                numbered(langName(t.language ?? '') ?? (t.title?.isNotEmpty == true ? t.title! : 'Track ${t.id}')),
                [t.title, t.codec].where((x) => x?.isNotEmpty == true).join(' · '),
              ),
          ];
  }

  /// [pick] for the first line, by the person: remembered for this video when it is a file.
  Future<void> choose(String id) async {
    await pick(0, id);
    final from = tracks.where((t) => t.$1 == id).firstOrNull?.$3 ?? '';
    await AppSettings.instance.rememberSubtitle(_item, names.where(from.startsWith).firstOrNull);
  }

  /// The one after the one that is shown, round and round; null when there is only one.
  String? get next {
    final all = tracks;
    if (all.length < 2) return null;
    return all[(all.indexWhere((t) => t.$1 == chosen[0]) + 1) % all.length].$1;
  }

  /// Adds the item's subtitle files and switches the best one on: the one the person chose for it before, else a
  /// preferred language, else the first file.
  Future<void> open(Playable item) async {
    chosen.setAll(0, ['no', 'no']);
    _item = item.id;
    names.clear();
    _files.clear();
    _cues.clear();
    final want = [
      ...AppSettings.instance.preferredLanguages.split(','),
      AppSettings.instance.subtitleLanguage,
    ].where((l) => l.isNotEmpty).map(langCode);
    final mine = AppSettings.instance.subtitleOf(item.id)?.split('/').last;
    final best =
        item.subtitles.where((s) => s.title == mine).firstOrNull ??
        want.map((l) => item.subtitles.where((s) => langCode(s.language) == l).firstOrNull).nonNulls.firstOrNull ??
        item.subtitles.firstOrNull;
    for (final s in item.subtitles) {
      await add(s, item.via, show: s == best && !_off);
    }
    notifyListeners();
  }

  Future<void> add(SubtitleSource s, Server? via, {bool show = true}) async {
    names.add(s.title);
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

  /// Takes a file that was deleted out of the list again.
  Future<void> remove(String id) async {
    names.removeWhere((tracks.where((t) => t.$1 == id).firstOrNull?.$3 ?? '').startsWith);
    final off = _off; // deleting one doesn't switch them off for the next file
    if (chosen[0] == id) await pick(0, 'no');
    if (chosen[1] == id) await pick(1, 'no');
    _off = off;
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
