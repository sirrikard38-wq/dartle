import 'dart:io';

import 'package:dartle/dartle.dart';
import 'package:test/test.dart';

/// Countdown in the menu and on its page: between Start and Favorites; look
/// C (the time a ring round the segment), "Hit" under the middle of the ring
/// with the undo beside it, a 10 second break with the numbers, and "New
/// time" and "New segment" at the foot.
void main() {
  final screen = File('lib/ui/countdown_screen.dart').readAsStringSync();
  final css = File('web/styles.css').readAsStringSync();

  test('between Start and Favorites in the menu', () {
    final menu = File('lib/ui/menu_screen.dart').readAsStringSync();
    expect(menu, contains('        start,\n        countdown,\n        favorites,'));
    expect(File('lib/ui/app.dart').readAsStringSync(), contains('MenuPage.countdown => buildCountdownScreen(_ctx),'));
  });

  test('the break with the numbers is 10 seconds, the segment big on it', () {
    expect(CountdownClock.breakSeconds, 10);
    expect(screen, contains("el('p', cls: 'cd-rest-target', text: round.label),"));
    expect(css, contains('.cd-rest-target { font-size: 3rem;'));
  });

  test('"Hit" under the middle of the ring; the undo beside it, outside its width', () {
    expect(css, contains('.cd-hit-row .cd-undo { position: absolute; left: calc(100% + 8px); top: 0; }'));
    expect(screen, contains("tr('Undo a hit')"));
    expect(screen, contains('if (_hits > 0) setHits(_hits - 1);'));
  });

  test('"New time" and "New segment" each ask only their own part', () {
    expect(screen, contains("button(tr('New time')"));
    expect(screen, contains("button(tr('New segment')"));
    // The kinds: never none.
    expect(screen, contains('if (on && _kindsSet!.length == 1) return; // never none'));
  });

  test('a round played goes in the archive; leaving the page ends it, unkept', () {
    final finish = screen.substring(screen.indexOf('void _finish()'));
    expect(finish, contains('_write(countdownArchiveKey, archive.toJson());'));
    expect(screen, contains("if (web.document.querySelector('.screen.countdown') == null) {"));
  });
}
