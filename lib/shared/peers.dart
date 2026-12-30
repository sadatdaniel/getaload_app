// The peers of a running torrent, as the server sees them (GET /v1/jobs/{id}/peers). The app only asks its own
// server: it never connects to peers, trackers or the DHT itself.
import 'dart:async';

import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/api.dart';
import 'ui.dart';

Future<void> showPeers(BuildContext context, Api api, String id) =>
    showPopup(context, 'Peers', (_) => _Peers(api: api, id: id));

class _Peers extends StatefulWidget {
  final Api api;
  final String id;
  const _Peers({required this.api, required this.id});
  @override
  State<_Peers> createState() => _PeersState();
}

class _PeersState extends State<_Peers> {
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
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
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
      ),
    );
  }
}
