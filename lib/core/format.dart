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

/// "today 14:10", "yesterday 9:05", "28 Dec", "3 Jan 2025"
String when(DateTime t, [DateTime? now]) {
  now ??= DateTime.now();
  final days = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(t.year, t.month, t.day)).inDays;
  if (days <= 1) return '${days == 1 ? 'yesterday' : 'today'} ${t.hour}:${'${t.minute}'.padLeft(2, '0')}';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${t.day} ${months[t.month - 1]}${t.year == now.year ? '' : ' ${t.year}'}';
}

String fmtBytes(num n) {
  const u = ['B', 'KiB', 'MiB', 'GiB', 'TiB'];
  var i = 0;
  var v = n.toDouble();
  while (v >= 1024 && i < u.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(i == 0 ? 0 : 1)} ${u[i]}';
}
