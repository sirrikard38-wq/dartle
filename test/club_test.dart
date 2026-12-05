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
    expect(club, contains('if (!felga.mine && pick == null && (mine.isEmpty || mine.any(felga.barred.contains))) return;'));
    expect(club, contains('!_looked.add(password)')); // looked for once a visit
  });

  test('Join club: a box wide enough for any password, and the welcome dart under it', () {
    expect(club, contains("buildDartStage(label: tr('Join club'), focusKey: 'club-go', stageClass: 'club-join-dart'"));
    expect(club.indexOf('await playDartShot(stage);'), lessThan(club.indexOf("missed.textContent = tr('Missed code');")));
    final css = File('web/styles.css').readAsStringSync();
    expect(css, contains('align-self: center; width: 22ch;'));
    expect(css, contains('.club-join-dart { --dart-w: 84px; margin: 6px 0 8px; }'));
  });

  test("anyone in the club's Plan gets its Felgalizacija, unless thrown out of it or gone", () {
    expect(felga, contains("if (l.what == 'remove') (l.args['member'] ?? '').trim().toLowerCase() else if (l.what == 'leave')"));
    expect(felga, contains('if (m.uid != null && m.uid != me) m.name.trim().toLowerCase(),'));
    // Leaving the Felgalizacija of a club keeps its password (one club still).
    expect(felga, contains('if (planList().any((p) => p.password == entry.password)) return done();'));
  });

  test('a wrong club password: the dart misses the circle by half a centimetre, "Missed code"', () {
    expect(club, contains("stage.classList.toggle('missed', !found);"));
    expect(club, contains("missed.textContent = tr('Missed code'); // the keyboard stays, to type it again"));
    expect(club.indexOf('await aim(false);'), greaterThan(0));
    expect(club.indexOf('await aim?.call(true);'), lessThan(club.indexOf("tr('Are you one of the members of the Plan?')")));
    final css = File('web/styles.css').readAsStringSync();
    expect(css, contains('.club-join-dart.missed.shooting .dart-go { transform: translate(0.5cm, 0.5cm); }'));
    expect(css, isNot(contains('.club-join-dart.missed .target-spot')));
    expect(css, contains('.club-missed { min-height: 1.4em;'));
  });

  test('"manage club" in small grey letters under the menu +', () {
    final menu = File('lib/ui/menu_screen.dart').readAsStringSync();
    expect(menu, contains("button(tr('manage club'), cls: 'menu-plus-word'"));
    expect(menu.indexOf('        plus,'), lessThan(menu.indexOf("tr('manage club')")));
    final css = File('web/styles.css').readAsStringSync();
    expect(css, contains('justify-self: center; margin-top: -12px; padding: 2px 6px; border: 0; background: none; color: var(--muted);'));
  });

  test("a match's answers each show how many gave it, right of the word", () {
    expect(plan, contains("..append(el('span', cls: 'plan-pick-count', text: '\${given(vote)}'))"));
    final css = File('web/styles.css').readAsStringSync();
    expect(css, contains('.plan-vote.on .plan-pick-count { background: var(--ink); color: var(--white); }'));
  });

  test('in a club the x throws out of the whole club: its Plan and Felgalizacija, and a new club password', () {
    expect(club, contains('felgaThrowOut(password, name: name, uid: uid);'));
    expect(club, contains('planThrowOut(password, name: name, uid: uid);'));
    expect(club.indexOf('planThrowOut(password, name: name, uid: uid);'),
        lessThan(club.indexOf('final next = await clubChangePassword(ctx, planId: planId, felgaId: felgaId);')),
        reason: 'thrown out before the new password goes in the books');
    expect(felga, contains('final inClub = clubHas(_open.password);'));
    expect(felga, contains("tr('Throw {name} out of the club', {'name': member.name})"));
    expect(felga, contains('clubThrowOut(ctx, _open.password, name: member.name, uid: member.uid, felgaId: _open.id);'));
    expect(plan, contains("tr('Throw {name} out of the club', {'name': m.name})"));
    expect(plan, contains('clubThrowOut(ctx, passwordNow(), name: m.name, uid: m.uid, planId: entry.id);'));
    // Never brought back into the Plan from the Felgalizacija.
    expect(plan, contains('book.fromFelga'));
  });

  test('Join club: the keyboard stays up while the dart flies, and goes only after a hit', () {
    final go = club.substring(club.indexOf('Future<void> go() async {'), club.indexOf("stage = buildDartStage(label: tr('Join club')"));
    expect(go.indexOf('password.blur();'), greaterThan(go.indexOf('await playDartShot(stage);')),
        reason: 'the page must not slide down under the dart in flight');
    expect(club, contains("(stage.querySelector('.dart-go') as web.HTMLElement).onMouseDown.listen((event) => event.preventDefault());"));
    expect(go, contains('_bringIntoSight(missed);'));
  });

  test("the password of a club this phone is already in: the dart hits, then a joke, no joining", () {
    final join = club.substring(club.indexOf('Future<void> joinClub('));
    expect(join.indexOf('_alreadyMember(ctx, password);'), greaterThan(join.indexOf('await aim?.call(true);')));
    expect(club, contains("tr('Hey {name}, you are already a member of this club! Less drinking, more darts!', {'name': name})"));
    expect(club, isNot(contains('Club already added.')));
  });
}
