import 'dart:io';

import 'package:test/test.dart';

/// The menu: each club under its name - a heading over its Plan and its
/// Felgalizacija, whose buttons say only "Plan" and "Felgalizacija".
void main() {
  final menu = File('lib/ui/menu_screen.dart').readAsStringSync();

  test('the clubs in groups by their password, the name as a heading', () {
    expect(menu, contains('..._clubGroups(ctx, [...buildPlanButtons(ctx), ...buildFelgaButtons(ctx)]),'));
    expect(menu, contains('groups.putIfAbsent(item.club, () => []).add(item);'));
    expect(menu, contains('clubHead(ctx,'));
  });

  test("the club's name: pressed, a new name for both parts; its +: password, change, notifications", () {
    final club = File('lib/ui/club_screen.dart').readAsStringSync();
    final head = club.substring(club.indexOf('web.HTMLElement clubHead('));
    // The name renames the Plan and the Felgalizacija together.
    expect(head, contains("cls: 'menu-club-title',"));
    expect(head, contains('if (plan() case final p?) planRename(p.id, typed);'));
    expect(head, contains('if (felga() case final f?) felgaRename(f.id, typed);'));
    // The +: the password (pressed: copied, and the log says who), a new
    // one, and this phone's notifications.
    expect(head, contains('felgaCopyText(now);\n      felgaNoteCopied(now);'));
    expect(head, contains("tr('Change password')"));
    expect(head, contains('planNotifications(p, ctx.game.playerName, ctx)'));
    // Never the password in the page's focus keys.
    expect(head, isNot(contains(r"'club-box-$password'")));
    // The name in the very middle, the + right by it.
    final css = File('web/styles.css').readAsStringSync();
    expect(css, contains('grid-template-columns: 22px minmax(0, max-content) 22px; justify-content: center;'));
    // No settings left on the Plan or the Felgalizacija page.
    final plan = File('lib/ui/plan_screen.dart').readAsStringSync();
    final felga = File('lib/ui/felga_screen.dart').readAsStringSync();
    expect(plan, isNot(contains("tr('settings')")));
    expect(felga, isNot(contains("tr('settings')")));
    expect(plan, isNot(contains('_top(ctx, entry)')));
    // The Felgalizacija keeps only "felga cost", the cost and its +.
    expect(felga, contains("el('div', cls: 'felga-pass-line felga-cost-line', children: [costWord, costNow, costPlus]),"));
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

  test("the club's name and its + both open the box (an X closes it); Change password asked first, the others told", () {
    final club = File('lib/ui/club_screen.dart').readAsStringSync();
    final head = club.substring(club.indexOf('web.HTMLElement clubHead('));
    // The name opens and closes the box as the + does.
    expect(head, contains('final opening = _boxOpen != password;\n        showBox(opening);\n        turn(opening);'));
    expect(head, contains('open: _boxOpen == password,'));
    expect(head, contains('onToggle: (open) => showBox(open),'));
    expect(head, contains("felgaAsk(tr('Change the password of the club?'), () async {"));
    expect(head, contains("note: tr('It changes for every member of the club.')"));
    expect(head, contains('if (p != null) planToldPasswordChanged(p.id, ctx.game.playerName);'));
    // In the box, top to bottom: password, Change password, Change club name
    // (its line right under it), notifications, then a little apart the names of other phones.
    final order = ['      shown,\n', '      change,\n', '      renameWord,\n', '      renameBox,\n', '      if (notes != null)', '      if (back != null) back,'];
    final at = [for (final o in order) head.indexOf(o)];
    expect(at, everyElement(greaterThan(0)));
    for (var i = 1; i < at.length; i++) {
      expect(at[i], greaterThan(at[i - 1]), reason: order[i]);
    }
    expect(head, contains("button(tr('Change club name'),"));
    // Room between the password, Change password and notifications.
    final css = File('web/styles.css').readAsStringSync();
    expect(css, contains('.menu-club-settings .felga-password { display: block; margin: 4px 0 10px; }'));
    expect(css, contains('.menu-club-settings .felga-change-pass { margin: 0 0 10px; }'));
    expect(css, contains('.menu-club-settings .menu-club-back { margin-top: 14px; text-decoration: underline; }'));
  });
}
