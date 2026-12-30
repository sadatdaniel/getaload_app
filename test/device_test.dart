import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/core/device.dart';

void main() {
  test('browsers are named after what people call them', () {
    const win = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)', kit = 'AppleWebKit/537.36 (KHTML, like Gecko)';
    for (final (agent, name) in [
      ('$win; rv:140.0) Gecko/20100101 Firefox/140.0', 'Firefox on Windows'),
      ('$win $kit Chrome/140.0.0.0 Safari/537.36', 'Chrome on Windows'),
      ('$win $kit Chrome/140.0.0.0 Safari/537.36 Edg/140.0.0.0', 'Edge on Windows'),
      (
        'Mozilla/5.0 (Linux; Android 10; K) $kit SamsungBrowser/28.0 Chrome/130.0 Mobile',
        'Samsung Internet on Android',
      ),
      ('Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) Version/18.0 Safari/604.1', 'Safari on iPhone'),
      ('Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) CriOS/140.0 Safari/604.1', 'Chrome on iPhone'),
      ('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Version/18.0 Safari/605.1.15', 'Safari on Mac'),
      ('something new', 'Browser'),
    ]) {
      expect(browserName(agent), name);
    }
  });

  test('a device shows without its id, and when it was last used', () {
    expect(deviceTitle('Firefox on Windows 3f9a'), 'Firefox on Windows');
    expect(deviceTitle('Living room'), 'Living room');
    final now = DateTime(2026, 12, 30, 0, 10);
    String ago(DateTime t) => daysAgo(t.millisecondsSinceEpoch ~/ 1000, now);
    expect(ago(DateTime(2026, 12, 30, 0, 5)), 'today');
    expect(ago(DateTime(2026, 12, 29, 23, 50)), 'yesterday');
    expect(ago(DateTime(2026, 12, 1, 8)), '29 days ago');
  });
}
