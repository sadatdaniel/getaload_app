// Adding downloads: links (one or many, pasted together), and .torrent files picked or dropped (one or many).
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/settings.dart';
import '../state/downloads.dart';
import '../state/place.dart';
import 'torrent_files.dart';
import 'ui.dart';
import 'video_options.dart';

/// Options sent with each torrent (and saved as the default when "Don't ask again" is ticked).
class AddOptions {
  bool stream, extract, drive, deleteLocal, stopSeeding;
  AddOptions({
    this.stream = false,
    this.extract = false,
    this.drive = false,
    this.deleteLocal = false,
    this.stopSeeding = false,
  });

  Map<String, dynamic> toJson() => {
    'stream': stream,
    'extract': extract,
    'drive': drive,
    'deleteLocal': deleteLocal,
    'stopSeeding': stopSeeding,
  };
  factory AddOptions.fromJson(Map<String, dynamic> j) => AddOptions(
    stream: j['stream'] ?? false,
    extract: j['extract'] ?? false,
    drive: j['drive'] ?? false,
    deleteLocal: j['deleteLocal'] ?? false,
    stopSeeding: j['stopSeeding'] ?? false,
  );

  /// Fields of the server's AddRequest.
  Map<String, dynamic> request() => {
    if (stream) 'mode': 'stream',
    if (extract || drive) 'post': {'extract': extract, 'drive': drive, 'deleteLocal': drive && deleteLocal},
    if (stopSeeding) 'seed': {'policy': 'stop'},
  };
}

String _summary(List<String> failed, int of) => failed.isEmpty
    ? ''
    : of == 1
    ? failed.first
    : '${failed.length} of $of not added: ${failed.first}';

/// The field for links. One line on the web; in the Android sheet ([sheet]) one below the other, with [links] already
/// in it when another app shared them. [onDone] when everything in it was added.
class AddBox extends StatefulWidget {
  final Downloads downloads;
  final Place place;
  final bool sheet;
  final String links;
  final VoidCallback? onDone;
  const AddBox({
    super.key,
    required this.downloads,
    required this.place,
    this.sheet = false,
    this.links = '',
    this.onDone,
  });
  @override
  State<AddBox> createState() => AddBoxState();
}

class AddBoxState extends State<AddBox> with Says {
  late final _link = TextEditingController(text: widget.links);
  final _focus = FocusNode();
  bool _busy = false;
  String _problem = ''; // under the field, about the links still in it
  bool _twice = false; // the links in the field are already in the downloads: offer to download them again
  String _known = ''; // the download that is already there

  @override
  void initState() {
    super.initState();
    // Shared by another app: a video page shows its options at once. Nothing is downloaded before the person says so.
    if (AppSettings.instance.videoAsk && _single(splitLinks(widget.links)) != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _addLinks(onlyVideo: true));
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _link.dispose();
    super.dispose();
  }

  void _clearProblem() {
    if (_problem.isEmpty) return;
    setState(() {
      _problem = _known = '';
      _twice = false;
    });
  }

  // Reads the clipboard only when asked (a background check shows "pasted from clipboard" notices on phones and
  // asks for permission in some browsers). Keeps the links in it; other text is left out.
  Future<void> paste() async {
    String text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    } catch (_) {
      return tell('The browser did not allow reading the clipboard. Paste into the field instead (Ctrl+V).');
    }
    final links = splitLinks(text).where(isDownloadLink).toList();
    if (links.isEmpty) return tell('The clipboard has no link.');
    _link.text = links.join('\n');
    if (!widget.sheet) _focus.requestFocus(); // pasted anywhere on the page: Enter adds it
    _clearProblem();
  }

  static String? _single(List<String> links) =>
      links.length == 1 && links.first.startsWith(RegExp(r'https?://')) ? links.first : null;

  // Takes what was added out of the field. What failed stays, with the reason under it, and so does what was typed or
  // pasted meanwhile.
  Future<void> _sendLinks(List<String> links, [Map<String, dynamic> extra = const {}]) async {
    setState(() => _busy = true);
    final failed = await widget.downloads.add([
      for (final l in links) {'source': l, ...extra},
    ]);
    if (!mounted) return;
    final added = {
      for (final (i, l) in links.indexed)
        if (!failed.containsKey(i)) l,
    };
    setState(() {
      _busy = false;
      _link.text = splitLinks(_link.text).where((l) => !added.contains(l)).join('\n');
      _problem = _summary([for (final f in failed.values) f.text], links.length);
      _known = failed.values.map((f) => f.known).where((id) => id.isNotEmpty).firstOrNull ?? '';
    });
    if (failed.isEmpty && _link.text.isEmpty) widget.onDone?.call();
  }

  Future<void> _addLinks({bool again = false, bool onlyVideo = false}) async {
    final links = splitLinks(_link.text).toSet().toList();
    if (links.isEmpty || _busy) return; // Enter twice
    // Magnets are left to the server: it knows a torrent again whatever its link looks like.
    final have = {for (final d in widget.downloads.list ?? <Download>[]) d.source: d.id}
      ..removeWhere((s, _) => s.startsWith('magnet:'));
    final twice = again ? <String>[] : links.where(have.containsKey).toList();
    _clearProblem();
    if (twice.isNotEmpty) {
      final rest = links.where((l) => !have.containsKey(l)).toList();
      if (rest.isNotEmpty) await _sendLinks(rest);
      if (!mounted) return;
      return setState(() {
        _problem = [if (_problem.isNotEmpty) _problem, Downloads.already].join(' ');
        _known = have[twice.first]!;
        _twice = true;
      });
    }
    // One web link: ask the server what it is first; a video page gets the options dialog (video or audio,
    // quality, format, subtitles). Several links at once are added as they are.
    if (_single(links) case final url?) {
      setState(() => _busy = true);
      Map<String, dynamic>? probe;
      try {
        probe = await widget.downloads.api.call('POST', '/v1/probe', {'url': url});
      } catch (_) {} // the download itself will say what is wrong
      if (!mounted) return;
      setState(() => _busy = false);
      final media = probe?['video'];
      if (probe?['kind'] == 'video' && media is Map<String, dynamic>) {
        final s = AppSettings.instance;
        final extra = s.videoAsk ? await askVideoOptions(context, media) : videoRequest(s.videoDefaults);
        if (extra == null || !mounted) return; // cancelled: keep the link in the box
        return _sendLinks(links, extra);
      }
    }
    if (!onlyVideo) await _sendLinks(links);
  }

  Future<void> _browse() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['torrent'],
    ); // pickFiles allows several; pickFile is the single one
    if (picked.isEmpty) return;
    final files = [for (final f in picked) (f.name, await f.readAsBytes())];
    if (mounted && await addTorrents(context, widget.downloads, files)) widget.onDone?.call();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // The torrent button moves into the field; large text needs more room.
      final small = box.maxWidth < MediaQuery.textScalerOf(context).scale(560);
      const tall = Size(0, 48);
      final field = TextField(
        controller: _link,
        focusNode: _focus,
        autofocus: widget.sheet && widget.links.isEmpty,
        minLines: 1,
        maxLines: 4,
        keyboardType: TextInputType.url,
        decoration: InputDecoration(
          hintText: small ? 'Paste a link' : 'Paste a link, a video page or a magnet',
          hintMaxLines: 1,
          prefixIcon: const Icon(Icons.link),
          suffixIcon: widget.sheet
              ? IconButton(
                  onPressed: _busy ? null : paste,
                  icon: const Icon(Icons.content_paste),
                  tooltip: 'Paste link',
                )
              : small
              ? IconButton(
                  onPressed: _busy ? null : _browse,
                  icon: const Icon(Icons.upload_file),
                  tooltip: 'Torrent file…',
                )
              : null,
          helperText: _busy ? 'Checking the link…' : null,
          errorText: _problem.isEmpty ? null : _problem,
          errorMaxLines: 4,
        ),
        onChanged: (_) => _clearProblem(),
        onSubmitted: (_) => _addLinks(),
      );
      final add = FilledButton(
        onPressed: _busy ? null : _addLinks,
        style: FilledButton.styleFrom(minimumSize: tall),
        child: const Text('Download'),
      );
      final torrent = OutlinedButton(
        onPressed: _busy ? null : _browse,
        style: OutlinedButton.styleFrom(minimumSize: tall),
        child: const Text('Torrent file…'),
      );
      final help = [
        if (_known.isNotEmpty)
          TextButton(
            onPressed: () {
              widget.onDone?.call();
              widget.place.go(['downloads', _known]);
            },
            child: const Text('Show'),
          ),
        if (_twice)
          TextButton(onPressed: _busy ? null : () => _addLinks(again: true), child: const Text('Download again')),
      ];
      if (widget.sheet) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            field,
            if (help.isNotEmpty) Wrap(children: help),
            const SizedBox(height: 12),
            add,
            const SizedBox(height: 8),
            torrent,
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: field),
              if (!small) ...[const SizedBox(width: 8), torrent],
              const SizedBox(width: 8),
              add,
            ],
          ),
          if (help.isNotEmpty) Wrap(children: help),
        ],
      );
    },
  );
}

/// Adds .torrent files from the picker, a drop or another app. [ask] always shows the options first. False when nothing
/// was added.
Future<bool> addTorrents(
  BuildContext context,
  Downloads downloads,
  List<(String, Uint8List)> files, {
  bool ask = false,
}) async {
  final ts = files.where((f) => f.$1.toLowerCase().endsWith('.torrent') && f.$2.isNotEmpty).toList();
  if (ts.isEmpty) {
    say(context, 'Only .torrent files can be added here. Links go in the field.');
    return false;
  }
  final s = AppSettings.instance;
  var opts = AddOptions.fromJson(s.torrentDefaults);
  var skip = <int>[];
  if (s.torrentAsk || ask) {
    Map<String, dynamic>? inside;
    if (ts.length == 1) {
      try {
        inside = await downloads.api.call('POST', '/v1/probe', {'torrent': base64Encode(ts.first.$2)});
      } on ApiError catch (e) {
        if (e.status == 400) {
          if (context.mounted) say(context, e);
          return false;
        }
      } catch (_) {} // an older server can't look inside: the dialog works without
    }
    if (!context.mounted) return false;
    final picked = await showPanel<(AddOptions, List<int>)>(
      context,
      (_) => _TorrentDialog(names: [for (final t in ts) t.$1], inside: inside, initial: opts, downloads: downloads),
    );
    if (picked == null) return false;
    (opts, skip) = picked;
  }
  final failed = await downloads.add([
    for (final (_, bytes) in ts) {'torrent': base64Encode(bytes), ...opts.request(), if (skip.isNotEmpty) 'skip': skip},
  ]);
  if (failed.isNotEmpty && context.mounted) say(context, _summary([for (final f in failed.values) f.text], ts.length));
  return failed.length < ts.length;
}

/// What is inside comes first, then how to download it.
class _TorrentDialog extends StatefulWidget {
  final List<String> names;
  final Map<String, dynamic>? inside; // the server's answer about a single torrent
  final AddOptions initial;
  final Downloads downloads;
  const _TorrentDialog({required this.names, required this.inside, required this.initial, required this.downloads});
  @override
  State<_TorrentDialog> createState() => _TorrentDialogState();
}

class _TorrentDialogState extends State<_TorrentDialog> {
  late final AddOptions o = AddOptions.fromJson(widget.initial.toJson());
  late final _files = TorrentFile.list(widget.inside?['files']);
  bool _dontAsk = false, _more = false;
  bool _drive = false; // connected, so copying there can be offered

  @override
  void initState() {
    super.initState();
    widget.downloads.api
        .call('GET', '/v1/me/drive')
        .then(
          (d) => mounted ? setState(() => _drive = d['connected'] == true && d['status'] == 'ready') : null,
          onError: (_) => null,
        );
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.names.length, tt = Theme.of(context).textTheme;
    final wanted = _files.where((f) => f.wanted), size = wanted.fold<num>(0, (s, f) => s + f.size);
    final video = _files.isEmpty || wanted.any((f) => FileEntry(name: f.path, path: f.path).isVideo);
    Widget sw(String title, String sub, bool v, ValueChanged<bool> f) => SwitchListTile(
      title: Text(title),
      subtitle: Text(sub),
      value: v,
      onChanged: (x) => setState(() => f(x)),
      dense: true,
    );
    final items = <Widget>[
      if (_files.length > 1)
        AllFilesRow(
          _files,
          onChanged: (v) => setState(() {
            for (final f in _files) {
              f.wanted = v;
            }
          }),
        ),
      if (_files.length > 1)
        for (final f in _files) TorrentFileRow(f, onChanged: (v) => setState(() => f.wanted = v))
      else if (_files.isEmpty)
        for (final name in widget.names)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 20),
            child: Row(
              children: [
                const Icon(Icons.hub_outlined, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.bodySmall),
                ),
              ],
            ),
          ),
    ];
    return Panel(
      title: widget.inside?['name'] ?? (n == 1 ? 'Add this torrent?' : 'Add $n torrents?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Only the rows on screen are built: a torrent can have thousands of files.
          if (items.isNotEmpty)
            Flexible(
              child: ListView.builder(shrinkWrap: true, itemCount: items.length, itemBuilder: (_, i) => items[i]),
            ),
          if (items.isNotEmpty) const Divider(height: 1),
          Flexible(
            flex: _more ? 2 : 1,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (video)
                    sw(
                      'Play while downloading',
                      'Fetches the beginning first. The whole download can take longer.',
                      o.stream,
                      (v) => o.stream = v,
                    ),
                  ListTile(
                    dense: true,
                    title: const Text('More options'),
                    trailing: Icon(_more ? Icons.expand_less : Icons.expand_more),
                    onTap: () => setState(() => _more = !_more),
                  ),
                  if (_more) ...[
                    sw('Unpack archives', 'zip, rar and 7z files, when done', o.extract, (v) => o.extract = v),
                    if (_drive) ...[
                      sw('Copy to Google Drive', 'When done', o.drive, (v) => o.drive = v),
                      if (o.drive)
                        sw(
                          'Then delete from the server',
                          'Only after the copy is verified',
                          o.deleteLocal,
                          (v) => o.deleteLocal = v,
                        ),
                    ],
                    sw(
                      'Stop sharing when done',
                      'Otherwise the server decides how long it is shared',
                      o.stopSeeding,
                      (v) => o.stopSeeding = v,
                    ),
                    CheckboxListTile(
                      value: _dontAsk,
                      onChanged: (v) => setState(() => _dontAsk = v ?? false),
                      title: const Text("Don't ask again"),
                      subtitle: const Text('Whole torrents with these options. You can change this in Settings.'),
                      controlAffinity: ListTileControlAffinity.leading,
                      dense: true,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _files.isNotEmpty && wanted.isEmpty
              ? null
              : () {
                  final s = AppSettings.instance;
                  s.torrentDefaults = o.toJson();
                  if (_dontAsk) s.torrentAsk = false;
                  if (!_drive) o.drive = false; // remembered from when it was connected
                  Navigator.pop(context, (
                    o,
                    [
                      for (final f in _files)
                        if (!f.wanted) f.index,
                    ],
                  ));
                },
          child: Text(_files.isNotEmpty ? 'Download ${fmtBytes(size)}' : (n == 1 ? 'Download' : 'Download all ($n)')),
        ),
      ],
    );
  }
}
