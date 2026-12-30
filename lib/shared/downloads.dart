import 'package:flutter/material.dart';

import '../core/api.dart';
import '../state/place.dart';
import 'jobs.dart';
import 'phone.dart';

/// The download queue on the server, and (on Android) what was saved to this phone.
class DownloadsView extends StatefulWidget {
  final Server server;
  final Place place;
  const DownloadsView({super.key, required this.server, required this.place});
  @override
  State<DownloadsView> createState() => _DownloadsViewState();
}

class _DownloadsViewState extends State<DownloadsView> {
  bool _phone = false;

  @override
  Widget build(BuildContext context) {
    final queue = JobsView(server: widget.server, place: widget.place);
    if (!Api.canDownload) return queue;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('On the server'), icon: Icon(Icons.dns_outlined)),
              ButtonSegment(value: true, label: Text('On this phone'), icon: Icon(Icons.phone_android)),
            ],
            selected: {_phone},
            onSelectionChanged: (v) => setState(() => _phone = v.first),
          ),
        ),
        Expanded(
          child: IndexedStack(index: _phone ? 1 : 0, children: [queue, const PhoneView()]),
        ),
      ],
    );
  }
}
