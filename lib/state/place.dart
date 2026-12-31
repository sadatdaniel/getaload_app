// Where the person is: a section and what is open inside it, e.g. files / Series / Season 1. The web shows it as the
// address (Back, Forward, refresh, bookmarks); on Android, Back walks up in it.
import 'package:flutter/foundation.dart';

class Place extends ChangeNotifier {
  /// "phone" is Android's second page of Files: what is on the phone itself.
  static const sections = {'downloads', 'files', 'phone', 'media', 'discover', 'settings'};

  /// Stands between an archive and what is inside it: files / Backup / photos.zip / ! / 2026.
  static const inArchive = '!';

  List<String> _at = const ['downloads'];
  final _last = <String, List<String>>{};

  List<String> get at => _at;
  String get section => _at.first;

  /// What is open inside a section, also while another one is shown.
  List<String> inside(String section) => (_last[section] ?? [section]).sublist(1);

  void go(List<String> to) {
    to = to.isEmpty || !sections.contains(to.first) ? const ['downloads'] : List.unmodifiable(to);
    _last[to.first] = to;
    if (listEquals(to, _at)) return;
    _at = to;
    notifyListeners();
  }

  /// The entry Files points at when it shows the folder it is in; Files takes it.
  String? found;

  /// Shows a file or folder, like "/Series/one.mkv", where it is.
  void find(String path) {
    final to = ['files', ...path.split('/').where((s) => s.isNotEmpty)]..removeLast();
    found = path;
    if (listEquals(to, _at)) return notifyListeners();
    go(to);
  }

  /// Where a tap on a section leads: to where the person was in it, or to its start when it is already shown.
  List<String> to(String section) => section == this.section ? [section] : _last[section] ?? [section];

  /// One step up: out of a folder or a page, then to Downloads. False at the very top.
  bool back() {
    if (section == 'media' && _at.length > 1) {
      go(const ['media']); // a folder there is one step from the start, however deep it lies
    } else if (_at.length > 1) {
      final up = _at.sublist(0, _at.length - 1);
      go(_at.last == inArchive ? up.sublist(0, up.length - 1) : up);
    } else if (section != 'downloads') {
      go(const ['downloads']);
    } else {
      return false;
    }
    return true;
  }

  /// After signing out: the names of someone's folders are part of it.
  void forget() {
    _last.clear();
    go(const []);
  }

  static List<String> parse(Uri u) => u.pathSegments.where((s) => s.isNotEmpty).toList();
  static Uri address(List<String> at) => Uri(pathSegments: ['', ...at]);
}
