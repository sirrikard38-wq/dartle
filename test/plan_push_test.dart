import 'dart:io';

import 'package:dartle/dartle.dart';
import 'package:test/test.dart';

/// The Plan's push notifications: who is reminded at noon and what they are
/// told, a training agreed told once to everyone, on the team's clock.
void main() {
  test("each member's push address is kept and shared, and a new one on a phone wins", () {
    final p = PlanBook();
    final riko = p.add('Riko', uid: 'a');
    final base = PlanBook.fromJson(p.toJson());
    final mine = PlanBook.fromJson(p.toJson())..member(riko.id)!.push = 'token-1';
    expect(PlanBook.fromJson(mine.toJson()).member(riko.id)!.push, 'token-1');
    expect(PlanBook.merged(base, mine, base).member(riko.id)!.push, 'token-1');
    expect(PlanBook.fromJson(p.toJson()).member(riko.id)!.push, isNull);
  });

  test("Croatian time: one hour ahead in winter, two in summer, changing at 01:00 UTC on the last Sundays", () {
    expect(zagrebTime(DateTime.utc(2026, 12, 5, 11)), DateTime(2026, 12, 5, 12));
    expect(zagrebTime(DateTime.utc(2026, 7, 1, 10)), DateTime(2026, 7, 1, 12));
    // 2026: summer time from 29 March, back on 25 October.
    expect(zagrebTime(DateTime.utc(2026, 3, 29, 0, 59)).hour, 1);
    expect(zagrebTime(DateTime.utc(2026, 3, 29, 1)).hour, 3);
    expect(zagrebTime(DateTime.utc(2026, 10, 25, 0, 59)).hour, 2);
    expect(zagrebTime(DateTime.utc(2026, 10, 25, 1)).hour, 2);
  });

  test('the reminder from noon (never late at night); new trainings told in the day only', () {
    expect(remindNow(DateTime(2026, 12, 5, 11, 59)), isFalse);
    expect(remindNow(DateTime(2026, 12, 5, 12, 7)), isTrue);
    expect(remindNow(DateTime(2026, 12, 5, 21)), isFalse);
    expect(announceNow(DateTime(2026, 12, 5, 7, 59)), isFalse);
    expect(announceNow(DateTime(2026, 12, 5, 21, 59)), isTrue);
    expect(announceNow(DateTime(2026, 12, 5, 22)), isFalse);
  });

  test('reminded: those who owe an answer and whose phone can be told, with what they owe', () {
    final p = PlanBook();
    final riko = p.add('Riko', uid: 'a')..push = 't-riko';
    p.add('Tin', uid: 'b'); // no notifications turned on: nothing to send to
    final ana = p.add('Ana', uid: 'c')..push = 't-ana';
    final now = DateTime(2026, 12, 3, 12); // Thursday
    p.matches.add(PlanMatch(id: 'm', date: '2026-12-05', time: '18:00'));
    p.vote('m:m', ana.id, PlanVote.yes);
    final notices = planReminders(p, 'Quattro', now);
    expect([for (final n in notices) n.token], ['t-riko', 't-ana']);
    expect(notices.first.title, 'Plan · Quattro');
    expect(notices.first.body, 'Hej Riko, čeka se tvoj glas za trening i utakmicu. 🎯');
    expect(notices.last.body, 'Hej Ana, čeka se tvoj glas za trening. 🎯');
    riko.quiet = true;
    expect([for (final n in planReminders(p, 'Quattro', now)) n.token], ['t-ana']);
  });

  test('a training agreed is told to everyone whose phone can be told, once', () {
    final p = PlanBook();
    p.add('Riko', uid: 'a').push = 't-riko';
    p.add('Tin', uid: 'b').push = 't-tin';
    final monday = DateTime(2026, 11, 30, 12);
    p.addOnce(DateTime(2026, 12, 3), '20:00', 'Quattro, doma');
    final (:notices, :terms) = planAnnouncements(p, 'Ekipa', monday);
    expect(terms, hasLength(1));
    expect([for (final n in notices) n.token], ['t-riko', 't-tin']);
    expect(notices.first.body, 'Trening je dogovoren: četvrtak 3.12. u 20:00 · Quattro, doma');
    terms.forEach(p.markAnnounced);
    expect(planAnnouncements(p, 'Ekipa', monday).notices, isEmpty);
  });

  test('the job runs every 30 minutes on GitHub, with the key kept there only', () {
    final job = File('.github/workflows/push.yml').readAsStringSync();
    expect(job, contains("cron: '7,37 * * * *'"));
    expect(job, contains(r'FIREBASE_SERVICE_ACCOUNT: ${{ secrets.FIREBASE_SERVICE_ACCOUNT }}'));
    final tool = File('tool/push.dart').readAsStringSync();
    expect(tool, contains("headers: {'if-match': tag},"), reason: 'marks told only on the book as it is online');
    // The phone side: the service worker shows what comes.
    final sw = File('web/sw.js').readAsStringSync();
    expect(sw, contains("self.addEventListener('push', (event) => {"));
    expect(sw, contains("self.addEventListener('notificationclick', (event) => {"));
  });

  test('a tap on a notification opens what it is about', () {
    final now = DateTime(2026, 12, 7, 12, 30); // a Monday
    final book = PlanBook()
      ..members.add(PlanMember(id: 'a', name: 'Marko', uid: 'u1', push: 'tok'))
      ..matches.add(PlanMatch(id: 'm1', date: '2026-12-09', time: '20:00'));
    // Owed a match (and the poll): the match first, as on the screen.
    expect(planReminders(book, 'Klub', now).single.at, 'm:m1');
    book.vote('m:m1', 'a', PlanVote.yes);
    expect(planReminders(book, 'Klub', now).single.at, 'poll');
    expect(planNoticeLink('https://x/dartle/', 'abc', 'm:m1'), 'https://x/dartle/?open=plan&p=abc&at=m%3Am1');
    expect(planNoticeLink('https://x/dartle/', 'abc', ''), 'https://x/dartle/?open=plan&p=abc');
    expect(File('tool/push.dart').readAsStringSync(), contains("'link': planNoticeLink(appLink, address, notice.at),"));
    // An app already open is told where to go; else it opens at the link.
    final sw = File('web/sw.js').readAsStringSync();
    expect(sw, contains('client.postMessage({ dartleOpen: link });'));
    expect(sw, contains('return self.clients.openWindow(link);'));
    final app = File('lib/ui/app.dart').readAsStringSync();
    expect(app, contains("if (data is Map && data['dartleOpen'] is String) _openFromLink(data['dartleOpen'] as String);"));
    expect(app, contains('if (fromNotice) _openFromLink(link);'));
    final plan = File('lib/ui/plan_screen.dart').readAsStringSync();
    expect(plan, contains("attrs: {'data-i': '\$index', 'data-at': term.key},"));
    expect(plan, contains("attrs: {'data-at': 'poll'}"));
    expect(plan, contains('planKind.key(e.password) == address'));
  });

  test('a week with no training: only that it is called off, this week or the next, once', () {
    final p = PlanBook();
    p.add('Riko', uid: 'a').push = 't-riko';
    final now = DateTime(2026, 12, 7, 9); // a Monday
    p.addOnce(DateTime(2026, 12, 9), '20:00', 'Quattro');
    p.setNoTraining(DateTime(2026, 12, 7), true);
    // No "agreed" for that week, no reminder of its poll.
    expect(planAnnouncements(p, 'Ekipa', now).notices, isEmpty);
    expect(p.unanswered(p.members.first.id, now).training, isFalse);
    final off = planCancellations(p, 'Ekipa', now);
    expect(off.notices.single.body, 'Ovaj tjedan nema treninga - otkazan je. 🛋️');
    p.announced.addAll(off.told);
    expect(planCancellations(p, 'Ekipa', now).notices, isEmpty);
    p.setNoTraining(DateTime(2026, 12, 14), true);
    expect(planCancellations(p, 'Ekipa', now).notices.single.body, startsWith('Idući tjedan nema treninga'));
  });

  test('Thursdays: a match with fewer than 4 yes - a joke to those not coming yet, once, a tap opening it', () {
    final p = PlanBook();
    final ids = [for (final n in ['Riko', 'Tin', 'Ana', 'Ivo', 'Leo']) (p.add(n, uid: n)..push = 't-$n').id];
    p.matches.add(PlanMatch(id: 'm', date: '2026-12-05', time: '18:00'));
    p.vote('m:m', ids[0], PlanVote.yes);
    p.vote('m:m', ids[1], PlanVote.yes);
    expect(planShortHanded(p, 'Ekipa', DateTime(2026, 12, 2, 12)).notices, isEmpty, reason: 'a Wednesday');
    final thursday = DateTime(2026, 12, 3, 12);
    final short = planShortHanded(p, 'Ekipa', thursday);
    expect([for (final n in short.notices) n.token], ['t-Ana', 't-Ivo', 't-Leo']);
    expect(short.notices.first.body, contains('u subotu 5.12. ima nas samo 2 - fali 2 igrača.'));
    expect(short.notices.first.at, 'm:m');
    p.announced.addAll(short.told);
    expect(planShortHanded(p, 'Ekipa', thursday).notices, isEmpty);
    // Four yes: nobody told.
    final q = PlanBook.fromJson(p.toJson())..announced.clear();
    for (final id in ids.take(4)) {
      q.vote('m:m', id, PlanVote.yes);
    }
    expect(planShortHanded(q, 'Ekipa', thursday).notices, isEmpty);
    expect(File('tool/push.dart').readAsStringSync(),
        contains('final short = remindNow(now) ? planShortHanded(plan.book, plan.name, now)'));
  });

  test('a club password changed: everyone else told who changed it, once - never the password', () {
    final p = PlanBook(password: 'secret-new');
    final ids = [for (final n in ['Riko', 'Tin', 'Ana']) (p.add(n, uid: n)..push = 't-$n').id];
    expect(planPasswordChanges(p, 'Ekipa', DateTime(2026, 12, 7, 10, 30)).told, isEmpty);
    // Changed by Riko at 10:00 in Croatia (09:00 UTC).
    final at = DateTime.utc(2026, 12, 7, 9).millisecondsSinceEpoch;
    p.passwordBy = PlanMark(ids[0], at);
    final told = planPasswordChanges(p, 'Ekipa', DateTime(2026, 12, 7, 10, 30));
    expect([for (final n in told.notices) n.token], ['t-Tin', 't-Ana']);
    expect(told.notices.first.body, startsWith('Riko: šifra kluba je promijenjena.'));
    expect(told.notices.first.body, isNot(contains('secret-new')));
    expect(told.told, ['pw:$at']);
    p.announced.addAll(told.told);
    expect(planPasswordChanges(p, 'Ekipa', DateTime(2026, 12, 7, 11)).notices, isEmpty);
    // Kept through the phone's book and a merge; more than a day old: nobody woken.
    final again = PlanBook.fromJson(p.toJson())..announced.clear();
    expect(again.passwordBy!.value, ids[0]);
    final late = planPasswordChanges(again, 'Ekipa', DateTime(2026, 12, 8, 11));
    expect(late.notices, isEmpty);
    expect(late.told, ['pw:$at']);
    final base = PlanBook();
    expect(PlanBook.merged(base, again, base).passwordBy!.at, at);
    final push = File('tool/push.dart').readAsStringSync();
    expect(push, contains('...password.told,'));
    expect(push, contains('...short.notices, ...password.notices]'));
  });

  test('"I\'m late": everyone else coming to that training is told, once; older than 3 hours, nobody', () {
    final p = PlanBook();
    final riko = p.add('Riko', uid: 'a')..push = 't-riko';
    final tin = p.add('Tin', uid: 'b')..push = 't-tin';
    final ana = p.add('Ana', uid: 'c')..push = 't-ana';
    p.add('Ivo', uid: 'd').push = 't-ivo'; // not coming: not told
    p.addOnce(DateTime(2026, 12, 8), '19:00', '');
    final term = p.terms(DateTime(2026, 12, 8), DateTime(2026, 12, 8, 23)).single;
    for (final m in [riko, tin, ana]) {
      p.vote(term.key, m.id, PlanVote.yes);
    }
    // Riko late at 18:40 in Croatia (17:40 UTC).
    final at = DateTime.utc(2026, 12, 8, 17, 40).millisecondsSinceEpoch;
    (p.votes[PlanBook.lateKey(term.key)] ??= {})[riko.id] = PlanMark('y', at);
    expect(p.isLate(term.key, riko.id), isTrue);
    final now = DateTime(2026, 12, 8, 18, 50);
    final told = planLate(p, 'Ekipa', now);
    expect([for (final n in told.notices) n.token], ['t-tin', 't-ana']);
    expect(told.notices.first.body, 'Riko kasni na trening danas u 19:00. ⏰');
    expect(told.notices.first.at, term.key);
    expect(told.told, [PlanBook.lateId(term.key, riko.id, at)]);
    p.announced.addAll(told.told);
    expect(planLate(p, 'Ekipa', now).told, isEmpty);
    // Kept through the phone's book and a merge; pressed long ago: only marked.
    final again = PlanBook.fromJson(p.toJson())..announced.clear();
    expect(again.isLate(term.key, riko.id), isTrue);
    final old = planLate(again, 'Ekipa', DateTime(2026, 12, 8, 22, 50));
    expect(old.notices, isEmpty);
    expect(old.told, hasLength(1));
    final base = PlanBook();
    expect(PlanBook.merged(base, again, base).isLate(term.key, riko.id), isTrue);
    // Taken back: nobody told.
    again.setLate(term.key, riko.id, false);
    expect(planLate(again, 'Ekipa', now).told, isEmpty);
    final push = File('tool/push.dart').readAsStringSync();
    expect(push, contains('final late = planLate(plan.book, plan.name, now);'));
    expect(push, contains('if (!await _markTold(client, database, plan.key, late.told)) continue;'));
  });

  test("each run leaves a short public summary - numbers only, never a name or an address", () {
    final push = File('tool/push.dart').readAsStringSync();
    expect(push, contains("_say('notice', _summary());"));
    expect(push, contains("void _say(String level, String text) => stdout.writeln('::\$level title=Plan notifications::\$text');"));
    // What goes in it: counts and Firebase's reasons, nothing else.
    for (final line in push.split('\n').where((l) => l.contains('_done.add(') || l.contains("_say('"))) {
      expect(line, isNot(contains('.name')));
      expect(line, isNot(contains('testTo}')));
      expect(line, isNot(contains('token')));
      expect(line, isNot(contains('plan.key')));
    }
    expect(push, contains("_failed[why] = (_failed[why] ?? 0) + 1;"));
  });

  test('the phone\'s address is looked at again each time the app is opened (an old one leads nowhere)', () {
    final push = File('lib/ui/push.dart').readAsStringSync();
    expect(push, contains('Future<String?> pushRefresh() => _refreshed ??= _refresh();'));
    expect(push, contains('if (_onThisComputer || !pushAllowed) return pushToken();'));
    // Allowed already (asked before, or in the phone's settings): on by themselves, no question.
    expect(push, contains("(!_onThisComputer && _canPush && web.Notification.permission == 'granted');"));
    final plan = File('lib/ui/plan_screen.dart').readAsStringSync();
    // On the menu (the Plans' buttons) and in a Plan opened.
    expect(plan, contains('if (list.isNotEmpty && pushAllowed) _pushNow(player);'));
    expect(plan, contains('if (pushAllowed) _pushNow(_player);'));
    expect(plan, contains('if (token != null) planSetPush(token, player);'));
  });

  test('once on each phone the address is made anew (Firebase hands back a dead one for up to a week)', () {
    final push = File('lib/ui/push.dart').readAsStringSync();
    expect(push, contains("const String pushRenewedKey = 'dartle.push-renewed.v1';"));
    expect(push, contains('final token = await _firebaseToken(renew: renew);'));
    expect(push, contains("if (renew) web.window.localStorage.setItem(pushRenewedKey, '1');"));
    // Asked first (Firebase then knows the app's service worker), dropped, made anew.
    final drop = push.indexOf("'deleteToken'.toJS");
    expect(drop, greaterThan(push.indexOf("if (renew) {\n    try {")));
    expect(push.indexOf("'getToken'.toJS, options", push.indexOf('if (renew) {')), lessThan(drop));
    expect(push.lastIndexOf("'getToken'.toJS, options"), greaterThan(drop));
  });

  test('notifications are turned on in the club\'s box only (ticked = they really come); joining asks at once', () {
    final plan = File('lib/ui/plan_screen.dart').readAsStringSync();
    // No button in the Plan any more.
    expect(plan, isNot(contains('_pushLine')));
    expect(plan, isNot(contains("tr('Turn on notifications')")));
    expect(File('web/styles.css').readAsStringSync(), isNot(contains('.plan-push')));
    // The tick: on only while they come; ticked, asked inside the tap; can't, back with why.
    expect(plan, contains("_check(tr('Notifications'), !mine.quiet && pushState() == PushState.on, (on) {"));
    expect(plan, contains('if (!on) return quiet(true);'));
    expect(plan, contains("cannot(tr('Notifications cannot come to this app: use Dartle in Chrome.'));"));
    expect(plan, contains('(check.querySelector(\'input\') as web.HTMLInputElement?)?.checked = false;'));
    // Joining the club: asked in the last tap.
    expect(File('lib/ui/club_screen.dart').readAsStringSync(),
        contains('  void done() {\n    // Notifications asked for at once, still inside the last tap.\n    if (plan != null) planPushOnJoin(ctx.game.playerName);'));
    expect(File('lib/ui/push.dart').readAsStringSync(), contains('_refreshed = Future.value(token);'));
  });
}
