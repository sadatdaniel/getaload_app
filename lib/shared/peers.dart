// The peers and trackers of a running torrent, as the server sees them. The app only asks its own
// server: it never connects to peers, trackers or the DHT itself.
import 'dart:async';

import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/api.dart';
import 'ui.dart';

class Peers extends StatefulWidget {
  final Api api;
  final String id;
  const Peers({super.key, required this.api, required this.id});
  @override
  State<Peers> createState() => _PeersState();
}

class _PeersState extends State<Peers> {
  List<Map<String, dynamic>>? _peers;
  String _error = '';
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final ps = ((await widget.api.call('GET', '/v1/jobs/${widget.id}/peers')) as List? ?? [])
          .cast<Map<String, dynamic>>();
      // The ones that actually send data first.
      ps.sort((a, b) => ((b['received'] ?? 0) as num).compareTo((a['received'] ?? 0) as num));
      if (mounted) {
        setState(() {
          _peers = ps;
          _error = '';
        });
      }
    } catch (e) {
      // The server answers only while the torrent runs (paused, finished or removed: no peers).
      if (mounted) setState(() => _error = 'Peers show while the torrent is running.');
    }
  }

  static const _sources = {
    'Tr': 'from a tracker',
    'I': 'connected to us',
    'Hg': 'from the DHT',
    'Ha': 'from the DHT',
    'X': 'from another peer',
    'M': 'from the magnet link',
    'C': 'connected through a peer',
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ps = _peers;
    if (ps == null && _error.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(32),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    String summary;
    if (_error.isNotEmpty) {
      summary = _error;
    } else if (ps!.isEmpty) {
      summary = 'No peers connected yet.';
    } else {
      final sending = ps.where((p) => ((p['downRate'] ?? 0) as num) > 0).length;
      final idle = ps.where((p) => ((p['progress'] ?? 0) as num) >= 1 && ((p['downRate'] ?? 0) as num) == 0).length;
      summary = '${ps.length} connected, $sending sending to you right now.';
      if (sending == 0 && idle > 0) {
        summary +=
            ' $idle ${idle == 1 ? 'has' : 'have'} the whole download but ${idle == 1 ? 'sends' : 'send'} nothing: '
            'they may be busy or limit their uploads. An open incoming port usually helps.';
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(summary, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
        ),
        if (ps != null && ps.isNotEmpty && _error.isEmpty)
          SettingsGroup(
            children: [
              for (final p in ps)
                SettingsRow(
                  title: (p['client'] as String?)?.isNotEmpty == true ? p['client'] : 'Unknown client',
                  subtitle: [
                    '${p['addr']}',
                    'has ${(((p['progress'] ?? 0) as num) * 100).floor()}%',
                    ?_sources[p['source']],
                  ].join(' · '),
                  trailing: Text(
                    '${((p['downRate'] ?? 0) as num) > 0 ? '${fmtBytes(p['downRate'])}/s' : 'Not sending'}\n'
                    '${fmtBytes(p['received'] ?? 0)} received'
                    '${((p['sent'] ?? 0) as num) > 0 ? '\n${fmtBytes(p['sent'])} sent' : ''}',
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// The trackers the server asks for peers, with a way to change them.
class Trackers extends StatefulWidget {
  final Api api;
  final String id;
  const Trackers({super.key, required this.api, required this.id});
  @override
  State<Trackers> createState() => _TrackersState();
}

class _TrackersState extends State<Trackers> with Says {
  List<List<String>>? _tiers;
  bool _asked = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    List<List<String>>? tiers;
    try {
      final l = await widget.api.call('GET', '/v1/jobs/${widget.id}/trackers') as List? ?? [];
      tiers = [for (final t in l) (t as List).cast<String>()];
    } catch (_) {} // the server answers only while the torrent runs
    if (mounted) {
      setState(() {
        _tiers = tiers;
        _asked = true;
      });
    }
  }

  Future<void> _edit() async {
    final text = TextEditingController(text: _tiers!.map((t) => t.join('\n')).join('\n\n'));
    final ok = await showPanel<bool>(
      context,
      (c) => Panel(
        title: 'Trackers',
        content: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: TextField(
            controller: text,
            minLines: 6,
            maxLines: 12,
            keyboardType: TextInputType.multiline,
            decoration: const InputDecoration(
              helperText:
                  'One address per line. An empty line starts a group that is only asked when the one above fails.',
              helperMaxLines: 3,
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.call('PUT', '/v1/jobs/${widget.id}/trackers', [
        for (final group in text.text.split(RegExp(r'\n\s*\n')))
          if (splitLinks(group) case final t when t.isNotEmpty) t,
      ]);
    } catch (e) {
      tell(e);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant), tiers = _tiers;
    if (tiers == null) return Text(_asked ? 'Trackers show while the torrent is running.' : 'Asking…', style: muted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (tiers.isEmpty) Text('It has none.', style: muted),
        for (final t in tiers)
          for (final u in t)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: SelectableText(u, style: const TextStyle(fontSize: 13)),
            ),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: _edit, child: const Text('Edit…')),
      ],
    );
  }
}
