// Files on Android: those on the server, and those on the phone.
import 'package:flutter/material.dart';

import '../shared/files.dart';
import '../state/files.dart';
import '../state/place.dart';
import 'phone_files.dart';

class AndroidFiles extends StatelessWidget {
  final Files files;
  final Place place;
  final bool bare;
  const AndroidFiles({super.key, required this.files, required this.place, required this.bare});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([place, files]),
    builder: (context, _) {
      final phone = place.section == 'phone';
      return Column(
        children: [
          if (phone || files.here.top)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('On the server'), icon: Icon(Icons.dns_outlined)),
                  ButtonSegment(value: true, label: Text('On this phone'), icon: Icon(Icons.phone_android)),
                ],
                selected: {phone},
                onSelectionChanged: (v) => place.go([v.first ? 'phone' : 'files']),
              ),
            ),
          // Both stay alive, each with its scroll position.
          Expanded(
            child: IndexedStack(
              index: phone ? 1 : 0,
              children: [
                FilesPage(files: files, place: place, bare: bare),
                const PhoneFiles(),
              ],
            ),
          ),
        ],
      );
    },
  );
}
