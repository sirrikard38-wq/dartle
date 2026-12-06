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
}
