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
}
