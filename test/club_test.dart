import 'dart:io';

import 'package:test/test.dart';

/// A club: a Plan and a Felgalizacija with one password. The menu's + makes
/// or joins a club (never one alone), a password changed in either is changed
/// in both, and a Plan not in a club yet can take a Felgalizacija's password.
void main() {
  final club = File('lib/ui/club_screen.dart').readAsStringSync();
  final felga = File('lib/ui/felga_screen.dart').readAsStringSync();
  final plan = File('lib/ui/plan_screen.dart').readAsStringSync();

  test('the menu + makes or joins a club', () {
    final menu = File('lib/ui/menu_screen.dart').readAsStringSync();
    expect(menu, contains("tr('New club')"));
    expect(menu, contains("tr('Join club')"));
    expect(menu, contains('MenuAdd.create => clubNewPanel(ctx)'));
    expect(menu, contains('MenuAdd.join => clubJoinPanel(ctx)'));
    expect(menu, isNot(contains('Add Plan')));
    // A new club: its Plan and its Felgalizacija, one password.
    expect(club, contains('planCreate(ctx, typed, password)'));
    expect(club, contains('felgaCreate(ctx, typed, password)'));
    // Joined: both looked for by the one password, asked once who you are.
    expect(club, contains('planFind(ctx, password)'));
    expect(club, contains('felgaFind(ctx, password)'));
    expect(club, contains("tr('Are you one of the members of the club?')"));
  });

  test('a password changed in either part changes the club', () {
    expect(RegExp(r'_changePassword\(ctx, (_open|entry)\.id\)').hasMatch(felga), isFalse);
    expect(RegExp(r'_changePassword\(ctx, entry\.id\)').hasMatch(plan), isFalse);
    expect('clubChangePassword(ctx, felgaId:'.allMatches(felga), hasLength(2)); // changed, someone thrown out
    expect(plan, contains('clubChangePassword(ctx, planId: entry.id)'));
    expect(felga, contains("clubHas(entry.password) ? tr('club password') : tr('password')"));
  });

  test('a Plan not in a club can be linked to a Felgalizacija', () {
    expect(plan, contains('if (clubLinkable(now().password))'));
    expect(club, contains('planChangePassword(ctx, planId, to: felga.password)'));
    final css = File('web/styles.css').readAsStringSync();
    expect(css, contains('.felga-pass-plus.plan-link-room { visibility: hidden; }'));
  });

  test('whoever comes into the Felgalizacija comes into the Plan too, not the other way', () {
    expect(felga, contains('planFollowFelga(_open.password);')); // added here
    expect(felga, contains('planFollowFelga(entry.password);')); // came in from another phone
    expect(plan, contains('_takeClubMembers(entry);'));
    expect(plan, isNot(contains('felgaFollowPlan')));
  });

  test("a Plan of a club whose Felgalizacija is not on the phone brings it, when it knows this phone", () {
    expect(plan, contains('clubFollowFelga(ctx, entry.id,'));
    expect(club, contains('if (!felga.mine && pick == null) return;')); // a stranger joins by the password
    expect(club, contains('!_looked.add(password)')); // looked for once a visit
  });

  test('Join club: a box wide enough for any password, and the welcome dart under it', () {
    expect(club, contains("buildDartStage(label: tr('Join club'), focusKey: 'club-go', stageClass: 'club-join-dart'"));
    expect(club.indexOf('await playDartShot(stage);'), lessThan(club.indexOf('await joinClub(ctx, typed);')));
    final css = File('web/styles.css').readAsStringSync();
    expect(css, contains('align-self: center; width: 22ch;'));
    expect(css, contains('.club-join-dart { --dart-w: 84px; margin-top: 6px; }'));
  });
}
