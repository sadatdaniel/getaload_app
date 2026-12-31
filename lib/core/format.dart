// Sizes and times in words.

/// "about 5 min left", or null when it can't be told (size unknown, or nothing arriving).
String? timeLeft(num bytes, num perSecond) {
  if (bytes <= 0 || perSecond < 1) return null;
  final m = (bytes / perSecond / 60).round();
  if (m < 1) return 'less than a minute left';
  if (m < 60) return 'about $m min left';
  if (m >= 24 * 60) return 'more than a day left';
  return 'about ${m ~/ 60} h${m % 60 == 0 ? '' : ' ${m % 60} min'} left';
}

/// "34 min", "1 h 20 min"
String minutes(Duration d) {
  final m = (d.inSeconds / 60).round();
  return m < 60 ? '${m < 1 ? 1 : m} min' : '${m ~/ 60} h${m % 60 == 0 ? '' : ' ${m % 60} min'}';
}

String capital(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// "today 14:10", "yesterday 9:05", "28 Dec", "3 Jan 2025"
String when(DateTime t, [DateTime? now]) {
  now ??= DateTime.now();
  final days = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(t.year, t.month, t.day)).inDays;
  if (days <= 1) return '${days == 1 ? 'yesterday' : 'today'} ${t.hour}:${'${t.minute}'.padLeft(2, '0')}';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${t.day} ${months[t.month - 1]}${t.year == now.year ? '' : ' ${t.year}'}';
}

/// "1.4 GB", "512 MB": thousands, as on phones, disks and Macs.
String fmtBytes(num n) {
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  var i = 0;
  var v = n.toDouble();
  while (v >= 999.5 && i < u.length - 1) {
    v /= 1000;
    i++;
  }
  return '${v.toStringAsFixed(i == 0 || v >= 99.95 ? 0 : 1)} ${u[i]}';
}
