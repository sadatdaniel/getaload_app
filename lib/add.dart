// Adding downloads: links (one or many, pasted together), and .torrent files picked or dropped (one or many).
// Torrents get an options dialog (stream, unpack, Drive, seeding) with "Don't ask again".
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'settings.dart';
import 'shared.dart';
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

/// Splits pasted text into links: one per line or separated by spaces.
List<String> splitLinks(String text) =>
    text.split(RegExp(r'\s+')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

class AddPanel extends StatefulWidget {
  final Api api;
  final VoidCallback onAdded;
  final List<Map<String, dynamic>> Function() jobs; // the downloads there are, to notice a link added twice
  const AddPanel({super.key, required this.api, required this.onAdded, required this.jobs});
  @override
  State<AddPanel> createState() => AddPanelState();
}

class AddPanelState extends State<AddPanel> {
  final _link = TextEditingController();
  bool _busy = false;
  String _problem = ''; // under the field, about the links still in it
  bool _twice = false; // the links in the field are already in the downloads: offer to download them again

  @override
  void initState() {
    super.initState();
    shared.addListener(_shared);
    WidgetsBinding.instance.addPostFrameCallback((_) => _shared());
  }

  // Something another app handed over: links go into the box, a .torrent opens its options.
  void _shared() {
    final s = shared.value;
    if (s == null || !mounted) return;
    shared.value = null;
    _clearProblem();
    if (s.torrent case final t?) {
      addTorrents([t], ask: true);
    } else {
      _link.text = s.links;
    }
  }

  @override
  void dispose() {
    shared.removeListener(_shared);
    _link.dispose();
    super.dispose();
  }

  void _clearProblem() {
    if (_problem.isEmpty) return;
    setState(() {
      _problem = '';
      _twice = false;
    });
  }

  void _toast(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  // Reads the clipboard only when asked (a background check shows "pasted from clipboard" notices on phones and
  // asks for permission in some browsers). Keeps the links in it; other text is left out.
  Future<void> paste() async {
    String text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    } catch (_) {
      return _toast('The browser did not allow reading the clipboard. Paste into the field instead (Ctrl+V).');
    }
    final links = splitLinks(text).where(isDownloadLink).toList();
    if (links.isEmpty) return _toast('The clipboard has no link.');
    _link.text = links.join('\n');
    _clearProblem();
  }

  static const _known = 'Already in your downloads.';

  /// Sends one request per item. Returns what went wrong, by the item's place in the list; what was added shows up in
  /// the downloads, so success needs no message.
  Future<Map<int, String>> _send(List<Map<String, dynamic>> bodies) async {
    setState(() => _busy = true);
    final before = {for (final j in widget.jobs()) j['id']};
    final failed = <int, String>{};
    for (final (i, b) in bodies.indexed) {
      try {
        // The server knows a torrent again and answers with the download that is already there.
        final job = await widget.api.call('POST', '/v1/jobs', b);
        if (before.contains(job?['id'])) failed[i] = _known;
      } catch (e) {
        failed[i] = e.toString();
      }
    }
    if (mounted) {
      setState(() => _busy = false);
      widget.onAdded();
    }
    return failed;
  }

  // Takes what was added out of the field. What failed stays, with the reason under it, and so does what was typed or
  // pasted meanwhile.
  Future<void> _sendLinks(List<String> links, [Map<String, dynamic> extra = const {}]) async {
    final failed = await _send([
      for (final l in links) {'source': l, ...extra},
    ]);
    if (!mounted) return;
    final added = {
      for (final (i, l) in links.indexed)
        if (!failed.containsKey(i)) l,
    };
    setState(() {
      _link.text = splitLinks(_link.text).where((l) => !added.contains(l)).join('\n');
      _problem = _summary(failed.values.toList(), links.length);
    });
  }

  String _summary(List<String> failed, int of) => failed.isEmpty
      ? ''
      : of == 1
      ? failed.first
      : '${failed.length} of $of not added: ${failed.first}';

  Future<void> _addLinks({bool again = false}) async {
    final links = splitLinks(_link.text).toSet().toList();
    if (links.isEmpty || _busy) return; // Enter twice
    // Magnets are left to the server: it knows a torrent again whatever its link looks like.
    final have = {for (final j in widget.jobs()) j['source']}..removeWhere((s) => '$s'.startsWith('magnet:'));
    final twice = again ? <String>[] : links.where(have.contains).toList();
    _clearProblem();
    if (twice.isNotEmpty) {
      final rest = links.where((l) => !have.contains(l)).toList();
      if (rest.isNotEmpty) await _sendLinks(rest);
      if (!mounted) return;
      return setState(() {
        _problem = [if (_problem.isNotEmpty) _problem, _known].join(' ');
        _twice = true;
      });
    }
    // One web link: ask the server what it is first; a video page gets the options dialog (video or audio,
    // quality, format, subtitles). Several links at once are added as they are.
    if (links.length == 1 && links.first.startsWith(RegExp(r'https?://'))) {
      setState(() => _busy = true);
      Map<String, dynamic>? probe;
      try {
        probe = await widget.api.call('POST', '/v1/probe', {'url': links.first});
      } catch (_) {} // the download itself will say what is wrong
      if (!mounted) return;
      setState(() => _busy = false);
      final media = probe?['video'];
      if (probe?['kind'] == 'video' && media is Map<String, dynamic>) {
        final s = AppSettings.instance;
        final extra = s.videoAsk ? await askVideoOptions(context, media) : videoRequest(s.videoDefaults);
        if (extra == null) return; // cancelled: keep the link in the box
        return _sendLinks(links, extra);
      }
    }
    await _sendLinks(links);
  }

  /// Entry point for torrents from the picker, a drop or another app. [ask] always shows the options first.
  Future<void> addTorrents(List<(String, Uint8List)> files, {bool ask = false}) async {
    final ts = files.where((f) => f.$1.toLowerCase().endsWith('.torrent') && f.$2.isNotEmpty).toList();
    if (ts.isEmpty) {
      _toast('Only .torrent files can be added here. Links go in the box above.');
      return;
    }
    final s = AppSettings.instance;
    var opts = AddOptions.fromJson(s.torrentDefaults);
    if (s.torrentAsk || ask) {
      final picked = await showDialog<AddOptions>(
        context: context,
        builder: (_) => _TorrentDialog(names: [for (final t in ts) t.$1], initial: opts),
      );
      if (picked == null) return;
      opts = picked;
    }
    final failed = await _send([
      for (final (_, bytes) in ts) {'torrent': base64Encode(bytes), ...opts.request()},
    ]);
    if (failed.isNotEmpty) _toast(_summary(failed.values.toList(), ts.length));
  }

  Future<void> _browse() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['torrent'],
    ); // pickFiles allows several; pickFile is the single one
    if (picked.isEmpty) return;
    await addTorrents([for (final f in picked) (f.name, await f.readAsBytes())]);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Card(
      semanticContainer: false, // the field by itself, not the whole card, for screen readers
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Add a download', style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(
              'A link, a video page or a magnet. Paste several at once, one per line.',
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            FieldWithButton(
              field: TextField(
                controller: _link,
                minLines: 1,
                maxLines: 4,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  hintText: 'Paste a link or magnet',
                  prefixIcon: const Icon(Icons.link),
                  helperText: _busy ? 'Checking the link…' : null,
                  errorText: _problem.isEmpty ? null : _problem,
                  errorMaxLines: 4,
                ),
                onChanged: (_) => _clearProblem(),
                onSubmitted: (_) => _addLinks(),
              ),
              before: OutlinedButton.icon(
                onPressed: _busy ? null : paste,
                icon: const Icon(Icons.content_paste),
                label: const Text('Paste link'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
              ),
              button: FilledButton.icon(
                onPressed: _busy ? null : _addLinks,
                icon: const Icon(Icons.download),
                label: const Text('Download'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
              ),
            ),
            if (_twice)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _busy ? null : () => _addLinks(again: true),
                  child: const Text('Download again'),
                ),
              ),
            const SizedBox(height: 12),
            _DropZone(onTap: _busy ? null : _browse, busy: _busy),
          ],
        ),
      ),
    );
  }
}

class _DropZone extends StatelessWidget {
  final VoidCallback? onTap;
  final bool busy;
  const _DropZone({required this.onTap, required this.busy});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: CustomPaint(
        painter: _Dashed(cs.outlineVariant),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              busy
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(Icons.upload_file, color: cs.primary),
              const SizedBox(width: 10),
              Flexible(
                child: Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: 'Drop .torrent files anywhere here, or '),
                      TextSpan(
                        text: 'browse',
                        style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Dashed extends CustomPainter {
  final Color color;
  _Dashed(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(12)));
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 10) {
        canvas.drawPath(m.extractPath(d, d + 5), p);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashed old) => old.color != color;
}

class _TorrentDialog extends StatefulWidget {
  final List<String> names;
  final AddOptions initial;
  const _TorrentDialog({required this.names, required this.initial});
  @override
  State<_TorrentDialog> createState() => _TorrentDialogState();
}

class _TorrentDialogState extends State<_TorrentDialog> {
  late final AddOptions o = AddOptions.fromJson(widget.initial.toJson());
  bool _dontAsk = false;

  @override
  Widget build(BuildContext context) {
    final n = widget.names.length;
    final tt = Theme.of(context).textTheme;
    Widget sw(String title, String sub, bool v, ValueChanged<bool> f) => SwitchListTile(
      title: Text(title),
      subtitle: Text(sub),
      value: v,
      onChanged: (x) => setState(() => f(x)),
      dense: true,
    );
    return AlertDialog(
      title: Text(n == 1 ? 'Add this torrent?' : 'Add $n torrents?'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                constraints: const BoxConstraints(maxHeight: 140),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final name in widget.names)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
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
                  ],
                ),
              ),
              const Divider(height: 24),
              sw('Play while downloading', 'Fetch pieces in order (stream mode)', o.stream, (v) => o.stream = v),
              sw('Unpack archives', 'Extract zip/rar/7z when done', o.extract, (v) => o.extract = v),
              sw('Copy to Google Drive', 'Upload when done', o.drive, (v) => o.drive = v),
              if (o.drive)
                sw(
                  'Then delete from the server',
                  'Only after the upload is verified',
                  o.deleteLocal,
                  (v) => o.deleteLocal = v,
                ),
              sw(
                'Stop seeding when done',
                'Otherwise the server\'s seeding policy applies',
                o.stopSeeding,
                (v) => o.stopSeeding = v,
              ),
              CheckboxListTile(
                value: _dontAsk,
                onChanged: (v) => setState(() => _dontAsk = v ?? false),
                title: const Text("Don't ask again"),
                subtitle: const Text('Use these options next time. You can change this in Settings.'),
                controlAffinity: ListTileControlAffinity.leading,
                dense: true,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final s = AppSettings.instance;
            s.torrentDefaults = o.toJson();
            if (_dontAsk) s.torrentAsk = false;
            Navigator.pop(context, o);
          },
          child: Text(n == 1 ? 'Download' : 'Download all ($n)'),
        ),
      ],
    );
  }
}
