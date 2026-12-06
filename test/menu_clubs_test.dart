import 'dart:io';

import 'package:test/test.dart';

/// The menu: each club under its name - a heading over its Plan and its
/// Felgalizacija, whose buttons say only "Plan" and "Felgalizacija".
void main() {
  final menu = File('lib/ui/menu_screen.dart').readAsStringSync();

  test('the clubs in groups by their password, the name as a heading', () {
    expect(menu, contains('..._clubGroups([...buildPlanButtons(ctx), ...buildFelgaButtons(ctx)]),'));
    expect(menu, contains('groups.putIfAbsent(item.club, () => []).add(item);'));
    expect(menu, contains("el('p', cls: 'menu-club-title',"));
  });

  test('the buttons say only Plan and Felgalizacija', () {
    expect(File('lib/ui/plan_screen.dart').readAsStringSync(), contains("..append(_planLines(''));"));
    expect(File('lib/ui/felga_screen.dart').readAsStringSync(), contains("..append(_felgaLines(''));"));
  });

  test('"Hi, name" looks like the name of a club: as white, as big', () {
    final css = File('web/styles.css').readAsStringSync();
    final hi = RegExp(r'\.screen\.menu \.greeting \{\n[^}]*\}').firstMatch(css)!.group(0)!;
    final club = RegExp(r'\.menu-club-title \{\n[^}]*\}').firstMatch(css)!.group(0)!;
    for (final part in ['color: var(--fg);', 'font-size: 1.15rem;', 'font-weight: 800;', 'letter-spacing: 0.12em;', 'text-transform: uppercase;']) {
      expect(hi, contains(part));
      expect(club, contains(part));
    }
  });
}
