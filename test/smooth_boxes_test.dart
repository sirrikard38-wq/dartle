import 'dart:io';

import 'package:test/test.dart';

/// Boxes that must not make the page jump (2026-12-08, the user's words).
void main() {
  final css = File('web/styles.css').readAsStringSync();

  test('a line with its dart (felga cost, a club\'s new name): the dart is inside the row, so they glide in together', () {
    // The dart sits 10px + 40px right of the line; the row has that room on each side.
    expect(css, contains('.felga-rename { display: flex; justify-content: center; padding: 12px 52px 4px; }'));
    expect(css, contains('.menu-club-settings .menu-club-rename .felga-rename { padding: 0 35px 10px 52px; }'));
    expect(css, contains('left: calc(100% + 10px); top: 50%; width: 40px;'));
  });

  test('Best so far is always two lines tall (more only when needed): This week and Next week the same', () {
    expect(css, contains('min-height: calc(2 * 1.35em); display: flex; align-items: center; justify-content: center;'));
    expect(css, contains('.plan-best-line {\n  margin: 0; font-size: 1.1rem; line-height: 1.35;'));
  });

  test('History: the day as wide as the longest, so Training and Match start one under the other', () {
    expect(css, contains('.plan-history-day { font-weight: 700; min-width: 8.7em; font-variant-numeric: tabular-nums; }'));
  });

  test('the club box: every line ends under the password\'s right edge; "Notifications" with a capital', () {
    expect(css, contains('.menu-club-settings { display: grid; grid-template-columns: max-content; justify-content: center;'));
    expect(css, contains('.menu-club-settings > * { contain: inline-size; justify-self: stretch; display: flex; justify-content: flex-end; white-space: nowrap; }'));
    expect(css, contains('.menu-club-settings .plan-remind-line .plan-check input { margin-right: 0; }'));
    expect(css, contains('.menu-club-settings > .menu-club-rename { align-items: flex-end; }'));
    expect(File('lib/ui/plan_screen.dart').readAsStringSync(), contains("_check(tr('Notifications'), "));
  });
}
