import 'dart:io';

import 'package:dartle/dartle.dart';
import 'package:dartle/src/i18n/croatian.dart';
import 'package:test/test.dart';

void main() {
  PlanBook plan() {
    final p = PlanBook(password: 'P1');
    p.add('Riko', uid: 'a');
    p.add('Tin');
    p.slots
      ..add(PlanSlot(id: 'tue', weekday: DateTime.tuesday, time: '19:00', since: '2026-11-01'))
      ..add(PlanSlot(id: 'thu', weekday: DateTime.thursday, time: '19:30', since: '2026-11-01'));
    p.matches.add(PlanMatch(id: 'm1', date: '2026-12-05', time: '18:00'));
    return p;
  }

  test('the terms of a week: every training of the schedule and the match, soonest first', () {
    // Monday 30.11.2026 to Sunday 6.12.2026.
    final terms = plan().terms(DateTime(2026, 11, 30), DateTime(2026, 12, 6, 23, 59));
    expect(terms.map((t) => t.key), ['t:tue:2026-12-01', 't:thu:2026-12-03', 'm:m1']);
    expect(terms.last.match, isTrue);
    expect(terms.first.start, DateTime(2026, 12, 1, 19));
    // From Wednesday on: Tuesday's training is gone.
    expect(plan().terms(DateTime(2026, 12, 2), DateTime(2026, 12, 8, 23, 59)).map((t) => t.key),
        ['t:thu:2026-12-03', 'm:m1', 't:tue:2026-12-08']);
  });

  test('a training added this week has no days before it', () {
    final p = PlanBook()..slots.add(PlanSlot(id: 'mon', weekday: DateTime.monday, time: '19:00', since: '2026-11-29'));
    expect(p.terms(DateTime(2026, 11, 1), DateTime(2026, 12, 7, 23, 59)).map((t) => t.key), ['t:mon:2026-11-30', 't:mon:2026-12-07']);
  });

  test('votes and who came are saved and read back', () {
    final p = plan();
    final riko = p.members.first, tin = p.members.last;
    p.vote('t:tue:2026-12-01', riko.id, PlanVote.yes);
    p.vote('t:tue:2026-12-01', tin.id, PlanVote.maybe);
    p.vote('m:m1', tin.id, PlanVote.ifNeeded);
    p.confirm('t:tue:2026-12-01', {riko.id});
    p.confirm('m:m1', {riko.id, tin.id});
    final back = PlanBook.fromJson(p.toJson());
    expect(back.voteOf('t:tue:2026-12-01', riko.id), PlanVote.yes);
    expect(back.voteOf('t:tue:2026-12-01', tin.id), PlanVote.maybe);
    expect(back.voteOf('t:thu:2026-12-03', tin.id), isNull);
    expect(back.voteOf('m:m1', tin.id), PlanVote.ifNeeded);
    expect(PlanVote.to(match: true), contains(PlanVote.ifNeeded));
    expect(PlanVote.to(match: false), isNot(contains(PlanVote.ifNeeded)));
    expect(back.attendance(back.member(riko.id)!), (trainings: 1, trainingsOf: 1, matches: 1, matchesOf: 1));
    expect(back.attendance(back.member(tin.id)!), (trainings: 0, trainingsOf: 1, matches: 1, matchesOf: 1));
    expect(back.password, 'P1');
    expect(back.slots.map((s) => '${s.weekday} ${s.time}'), ['2 19:00', '4 19:30']);
  });

  test('two phones at once: every vote kept (the later of the same person), additions and removals', () async {
    final base = plan();
    final riko = base.members.first.id, tin = base.members.last.id;
    final a = PlanBook.fromJson(base.toJson())..vote('m:m1', riko, PlanVote.yes);
    a.slots.removeWhere((s) => s.id == 'thu');
    await Future<void>.delayed(const Duration(milliseconds: 2));
    final b = PlanBook.fromJson(base.toJson())..vote('m:m1', tin, PlanVote.maybe);
    b.add('Mihovil');
    final online = PlanBook.merged(base, b, base); // b first online
    final out = PlanBook.merged(base, a, online);
    expect(out.voteOf('m:m1', riko), PlanVote.yes);
    expect(out.voteOf('m:m1', tin), PlanVote.maybe);
    expect(out.slots.map((s) => s.id), ['tue']);
    expect(out.members.map((m) => m.name), ['Riko', 'Tin', 'Mihovil']);
    // The same person on two phones: the later vote wins.
    final late = PlanBook.fromJson(out.toJson());
    await Future<void>.delayed(const Duration(milliseconds: 2));
    late.vote('m:m1', riko, PlanVote.no);
    expect(PlanBook.merged(out, late, out).voteOf('m:m1', riko), PlanVote.no);
  });

  test('shared online with its own password keys, apart from Felgalizacija', () async {
    final online = StorageFelgaRemote(InMemoryStorageService(), uid: 'x');
    final copy = FelgaCopy(name: 'Ekipa', book: plan().toJson());
    final sent = await putOnline(online, 'P1', copy, address: 'C' * 64, kind: planKind);
    expect(sent.at, 'C' * 64);
    expect((await findFelga(online, 'P1', kind: planKind))!.at, 'C' * 64);
    // The same password does not find it as a Felgalizacija.
    expect(await findFelga(online, 'P1'), isNull);
    expect(planKind.key('P1'), isNot(felgaKey('P1')));
  });

  test('the history: what was, the latest first; one taken out stays out, everywhere, and is not counted', () {
    final p = plan();
    final riko = p.members.first;
    // Sunday 6.12.2026 at 20:00: the trainings from 3.11. on and the match of 5.12.
    final now = DateTime(2026, 12, 6, 20);
    final keys = p.history(now).map((t) => t.key).toList();
    expect(keys.take(3), ['m:m1', 't:thu:2026-12-03', 't:tue:2026-12-01']);
    expect(keys.last, 't:tue:2026-11-03');
    // Confirmed, then the training no longer held: still in the history, on its day.
    p.confirm('t:thu:2026-12-03', {riko.id});
    p.slots.removeWhere((s) => s.id == 'thu');
    final thu = p.history(now).firstWhere((t) => t.key == 't:thu:2026-12-03');
    expect(thu.start, DateTime(2026, 12, 3));
    expect(thu.match, isFalse);
    expect(p.attendance(riko).trainings, 1);
    // Taken out: gone from the history and the counts, also after a merge.
    final base = PlanBook.fromJson(p.toJson());
    final mine = PlanBook.fromJson(p.toJson())..removed.add('t:thu:2026-12-03');
    final theirs = PlanBook.fromJson(p.toJson());
    final merged = PlanBook.fromJson(PlanBook.merged(base, mine, theirs).toJson());
    expect(merged.history(now).map((t) => t.key), isNot(contains('t:thu:2026-12-03')));
    expect(merged.attendance(riko).trainingsOf, 0);
  });

  test('a training and a match keep their address; one changed on a phone is changed on every one', () {
    final p = plan();
    p.slots.first.place = 'Dvorana Gripe, Split';
    p.matches.first.place = 'Caffe Bar Strijela';
    final back = PlanBook.fromJson(p.toJson());
    final tue = back.terms(DateTime(2026, 12, 1), DateTime(2026, 12, 1, 23, 59)).single;
    final match = back.terms(DateTime(2026, 12, 5), DateTime(2026, 12, 5, 23, 59)).single;
    expect(back.placeOf(tue), 'Dvorana Gripe, Split');
    expect(back.placeOf(match), 'Caffe Bar Strijela');
    expect(back.slotOf(tue)?.id, 'tue');
    expect(back.matchOf(match)?.id, 'm1');
    // Changed here (the match a day later, somewhere else): the change goes online.
    final mine = PlanBook.fromJson(p.toJson());
    mine.matches.first
      ..date = '2026-12-06'
      ..place = 'Pub Meta';
    final merged = PlanBook.merged(PlanBook.fromJson(p.toJson()), mine, PlanBook.fromJson(p.toJson()));
    expect(merged.matches.first.date, '2026-12-06');
    expect(merged.matches.first.place, 'Pub Meta');
  });

  test('counts typed over: shown as typed, going on from there, kept and shared', () {
    final base = plan();
    final riko = base.members.first;
    base.confirm('t:tue:2026-12-01', {riko.id});
    final mine = PlanBook.fromJson(base.toJson());
    final r = mine.member(riko.id)!;
    mine.setCount(r, 0, 2); // came to 2 trainings: held raised to 2 too
    expect(mine.attendance(r), (trainings: 2, trainingsOf: 2, matches: 0, matchesOf: 0));
    mine.setCount(r, 1, 5);
    mine.setCount(r, 3, 1);
    mine.setCount(r, 3, 0); // matches held 0: came lowered to 0 too
    expect(mine.attendance(r), (trainings: 2, trainingsOf: 5, matches: 0, matchesOf: 0));
    mine.confirm('t:thu:2026-12-03', {}); // one more held, not come
    expect(mine.attendance(r), (trainings: 2, trainingsOf: 6, matches: 0, matchesOf: 0));
    final back = PlanBook.fromJson(mine.toJson());
    expect(back.attendance(back.member(riko.id)!), (trainings: 2, trainingsOf: 6, matches: 0, matchesOf: 0));
    final out = PlanBook.merged(base, mine, base);
    expect(out.member(riko.id)!.extra, [1, 4, 0, 0]);
  });

  test('the cards soonest first, the matches above; the places in the order this phone put them', () {
    final p = plan();
    p.matches.add(PlanMatch(id: 'm2', date: '2026-12-09', time: '18:00'));
    final next = p.terms(DateTime(2026, 12, 7), DateTime(2026, 12, 13, 23, 59));
    expect(planMatchesFirst(next).map((t) => t.key), ['m:m2', 't:tue:2026-12-08', 't:thu:2026-12-10']);
    // The places: by name until moved; moved, that order; a new one where its name puts it.
    final places = [PlanPlace(id: 'k', name: 'Klub'), PlanPlace(id: 'a', name: 'Arena'), PlanPlace(id: 'd', name: 'Doma')];
    expect(planPlacesInOrder(places, const []).map((x) => x.name), ['Arena', 'Doma', 'Klub']);
    expect(planPlacesInOrder(places, ['k', 'a', 'd']).map((x) => x.name), ['Klub', 'Arena', 'Doma']);
    places.add(PlanPlace(id: 'b', name: 'Bar'));
    expect(planPlacesInOrder(places, ['k', 'a', 'd']).map((x) => x.name), ['Klub', 'Bar', 'Arena', 'Doma']);
    expect(planPlacesInOrder(places, ['gone', 'd']).map((x) => x.name), ['Arena', 'Bar', 'Doma', 'Klub']);
    final screen = File('lib/ui/plan_screen.dart').readAsStringSync();
    expect(screen, contains("TabReorder(placeList, item: '.plan-pick-line', vertical: true"));
    expect(screen, isNot(contains("item: '.plan-term'")));
  });

  test('a card says in how many days it is, or Today', () {
    final now = DateTime(2026, 12, 6, 23, 30);
    expect(planDaysUntil(DateTime(2026, 12, 6, 20), now), 0);
    expect(planDaysUntil(DateTime(2026, 12, 7, 0, 10), now), 1);
    expect(planDaysUntil(DateTime(2026, 12, 9, 19), now), 3);
    expect(planDaysUntil(DateTime(2027, 3, 29, 19), DateTime(2027, 3, 27, 10)), 2); // over the clock change
    expect(croatian['Today'], 'Danas');
    expect(croatian['day|days'], 'dan|dana|dana');
    final screen = File('lib/ui/plan_screen.dart').readAsStringSync();
    expect(screen, contains('..append(_daysLeft(term.start, now))'));
  });

  test("Answers and History: each word over the next, colons in a column, in the middle; a card's boxes glide clipped", () {
    final screen = File('lib/ui/plan_screen.dart').readAsStringSync();
    final css = File('web/styles.css').readAsStringSync();
    // Every list of who - a match's Answers, a training's, When training?'s, the History.
    expect(RegExp(r"cls: 'plan-names plan-name-grid'").allMatches(screen).length, 4); // a training's too
    expect(screen, contains("_addWho(names, tr('No answer'), none, grey: true);"));
    expect(screen, contains("_addWho(pollNames, tr('No answer'), none, grey: true);"));
    expect(screen, contains("_addWho(list, tr('Did not come'), not, grey: true);"));
    expect(css, contains('grid-template-columns: fit-content(55%) minmax(0, max-content); justify-content: center;'));
    expect(css, contains('.plan-history-detail:has(> .plan-name-grid) > .plan-history-when { text-align: center; }'));
    expect(css, contains('.plan-name-grid > .plan-names-word { text-align: right; overflow-wrap: anywhere; }'));
    // The edit box grows (the card's border with it), never lies over what is under it.
    expect(screen, contains('        _openEdit(editBox, editor(term), glide: slideEdit);'));
    // Another card's head pressed: the open one glides shut, not gone at once.
    expect(screen, contains('web.window.requestAnimationFrame(((num _) => _shutEdit(editBox)).toJS);'));
    expect(css, contains('.plan-edit-box.open { grid-template-rows: 1fr; opacity: 1; }'));
    expect(css, contains('.plan-edit-clip { min-height: 0; overflow: hidden; }'));
  });

  test('when training: this week or the next for everyone, days and places picked, saved and shared', () async {
    final base = plan();
    final riko = base.members.first.id, tin = base.members.last.id;
    final wednesday = DateTime(2026, 12, 2, 10);
    final monday = DateTime(2026, 11, 30), next = DateTime(2026, 12, 7);
    expect(planMonday(DateTime(2026, 12, 6, 23)), monday); // Sunday: the week's Monday
    expect(planMonday(DateTime(2027, 1, 1)), DateTime(2026, 12, 28)); // across a year
    // None picked: this week. Next week picked: next week, until it is this one.
    expect(base.pollMonday(wednesday), monday);
    base.setPollWeek(next);
    expect(base.pollMonday(wednesday), next);
    expect(base.pollMonday(DateTime(2026, 12, 9)), next); // now this week
    expect(base.pollMonday(DateTime(2026, 12, 16)), DateTime(2026, 12, 14)); // gone by: this week
    base.places.add(PlanPlace(id: 'h', name: 'Hall'));
    final saved = PlanBook.fromJson(base.toJson());
    expect(saved.pollMonday(wednesday), next);
    expect(saved.places.map((p) => p.name), ['Hall']);
    // Two phones: each one's picks kept, a place added on one, the later week wins.
    final a = PlanBook.fromJson(base.toJson())
      ..pick(PlanBook.pollDayKey(next, DateTime.thursday), riko, true)
      ..pick(PlanBook.pollPlaceKey(next, 'h'), riko, true);
    await Future<void>.delayed(const Duration(milliseconds: 2));
    final b = PlanBook.fromJson(base.toJson())..pick(PlanBook.pollDayKey(next, DateTime.thursday), tin, true);
    b.places.add(PlanPlace(id: 'c', name: 'Club'));
    b.setPollWeek(monday);
    final out = PlanBook.merged(base, a, PlanBook.merged(base, b, base));
    expect(out.pickers(PlanBook.pollDayKey(next, DateTime.thursday)).map((m) => m.name), ['Riko', 'Tin']);
    expect(out.pickers(PlanBook.pollPlaceKey(next, 'h')).map((m) => m.name), ['Riko']);
    expect(out.places.map((p) => p.name), ['Hall', 'Club']);
    expect(out.pollMonday(wednesday), monday);
    // Picked off again: no longer counted; the picks of another week apart.
    await Future<void>.delayed(const Duration(milliseconds: 2));
    out.pick(PlanBook.pollDayKey(next, DateTime.thursday), riko, false);
    expect(out.pickers(PlanBook.pollDayKey(next, DateTime.thursday)).map((m) => m.name), ['Tin']);
    expect(out.pickers(PlanBook.pollDayKey(monday, DateTime.thursday)), isEmpty);
    // The history and the counts know nothing of the picks.
    expect(out.history(DateTime(2026, 12, 20)).any((t) => t.key.startsWith('w:')), isFalse);
  });

  test('the training made from the picks: the day and time picked most, held that day alone', () async {
    final base = plan();
    final riko = base.members.first.id, tin = base.members.last.id;
    final wednesday = DateTime(2026, 12, 2, 10), monday = DateTime(2026, 11, 30);
    // Nothing picked: today, at 19:00.
    expect(base.pollBest(wednesday), (day: DateTime(2026, 12, 2), time: '19:00'));
    base.times.addAll(['18:00', '20:00']);
    base
      ..pick(PlanBook.pollDayKey(monday, DateTime.monday), riko, true) // gone by: never
      ..pick(PlanBook.pollDayKey(monday, DateTime.monday), tin, true)
      ..pick(PlanBook.pollDayKey(monday, DateTime.friday), riko, true)
      ..pick(PlanBook.pollDayKey(monday, DateTime.thursday), tin, true)
      ..pick(PlanBook.pollTimeKey(monday, '20:00'), riko, true);
    // Thursday and Friday one each: the earlier. 20:00 picked most.
    expect(base.pollBest(wednesday), (day: DateTime(2026, 12, 3), time: '20:00'));
    final slot = base.addOnce(DateTime(2026, 12, 3), '20:00', 'Hall');
    final terms = base.terms(DateTime(2026, 11, 30), DateTime(2026, 12, 31));
    expect([for (final t in terms) if (t.key.startsWith('t:${slot.id}')) t.start], [DateTime(2026, 12, 3, 20)]);
    expect(base.placeOf(terms.firstWhere((t) => t.key.startsWith('t:${slot.id}'))), 'Hall');
    // Saved and shared: the one day kept; a time added on two phones, once.
    final saved = PlanBook.fromJson(base.toJson());
    expect(saved.slots.last.only, '2026-12-03');
    final a = PlanBook.fromJson(base.toJson())..times.add('19:30');
    final b = PlanBook.fromJson(base.toJson())..times.addAll(['17:00', '19:30']);
    b.times.remove('18:00');
    final out = PlanBook.merged(base, a, PlanBook.merged(base, b, base));
    expect(out.times, ['17:00', '19:30', '20:00']);
  });

  test('a new match starts on Friday at 19:00, then a week after the last one', () {
    // Sunday 29.11.2026, no match yet: Friday 4.12. at 19:00.
    expect(nextMatch(PlanBook(), DateTime(2026, 11, 29, 10)), (date: '2026-12-04', time: '19:00'));
    // On a Friday: that Friday.
    expect(nextMatch(PlanBook(), DateTime(2026, 12, 4, 9)).date, '2026-12-04');
    // ... but not once 19:00 is gone (it would go straight to the History).
    expect(nextMatch(PlanBook(), DateTime(2026, 12, 4, 19, 58)).date, '2026-12-11');
    final p = PlanBook()..matches.add(PlanMatch(id: 'a', date: '2026-12-04', time: '19:00'));
    // Before it and after it: Friday 11.12.
    expect(nextMatch(p, DateTime(2026, 12, 1)), (date: '2026-12-11', time: '19:00'));
    expect(nextMatch(p, DateTime(2026, 12, 5)), (date: '2026-12-11', time: '19:00'));
    // Weeks later: the next of those Fridays from today on, at its time.
    p.matches.add(PlanMatch(id: 'b', date: '2026-12-11', time: '20:30'));
    expect(nextMatch(p, DateTime(2027, 1, 3)), (date: '2027-01-08', time: '20:30'));
  });

  test('food: only at home, voted for, kept and shared', () {
    // Home: Doma, Domaća, PK Quattro (big or small letters); else they treat us.
    for (final home in ['Doma', 'domaća', ' DOMACA ', 'PK Quattro', 'pk  quattro.', 'Home', 'Quattro, doma', 'Igramo doma!']) {
      expect(planAtHome(home), isTrue, reason: home);
    }
    for (final away in ['Zagreb, Ilica 5', 'Kod Marka', 'Domaćin']) {
      expect(planAtHome(away), isFalse, reason: away);
    }
    expect(planAtHome('  '), isNull);
    final base = PlanBook()
      ..matches.add(PlanMatch(id: 'm1', date: '2026-12-04', time: '19:00', place: 'Doma'))
      ..foods.add(PlanFood(id: 'f1', match: 'm1', name: 'Pizza'));
    final ana = base.add('Ana');
    base.pick(PlanBook.foodKey('f1'), ana.id, true);
    final saved = PlanBook.fromJson(base.toJson());
    expect([for (final f in saved.foodOf('m1')) f.name], ['Pizza']);
    expect(saved.foodOf('other'), isEmpty);
    expect([for (final m in saved.pickers(PlanBook.foodKey('f1'))) m.name], ['Ana']);
    // A food added on two phones at once: both kept.
    final a = PlanBook.fromJson(base.toJson())..foods.add(PlanFood(id: 'f2', match: 'm1', name: 'Burek'));
    final b = PlanBook.fromJson(base.toJson())..foods.add(PlanFood(id: 'f3', match: 'm1', name: 'Ćevapi'));
    final out = PlanBook.merged(base, a, PlanBook.merged(base, b, base));
    expect([for (final f in out.foodOf('m1')) f.name]..sort(), ['Burek', 'Pizza', 'Ćevapi']);
  });

  test("can't this week, no training, and who is reminded at noon", () {
    final p = PlanBook();
    final riko = p.add('Riko', uid: 'a');
    final tin = p.add('Tin', uid: 'b');
    final ana = p.add('Ana'); // no account yet: no phone to tell
    final now = DateTime(2026, 12, 3, 12); // Thursday
    final monday = p.pollMonday(now);
    p.times.add('19:00');

    // Nobody answered: everyone with an account is reminded.
    expect([for (final m in p.toRemind(now)) m.name], ['Riko', 'Tin']);

    // A day picked, then "Can't this week": the day goes; either is an answer.
    p.pick(PlanBook.pollDayKey(monday, DateTime.friday), riko.id, true);
    p.pick(PlanBook.pollTimeKey(monday, '19:00'), riko.id, true);
    expect(p.answeredPoll(monday, riko.id), isTrue);
    p.pick(PlanBook.pollCantKey(monday), riko.id, true);
    expect(p.picked(PlanBook.pollDayKey(monday, DateTime.friday), riko.id), isFalse);
    expect(p.picked(PlanBook.pollTimeKey(monday, '19:00'), riko.id), isFalse);
    expect(p.answeredPoll(monday, riko.id), isTrue);
    // ... and a day picked again takes back "Can't this week".
    p.pick(PlanBook.pollDayKey(monday, DateTime.saturday), riko.id, true);
    expect(p.picked(PlanBook.pollCantKey(monday), riko.id), isFalse);
    expect([for (final m in p.toRemind(now)) m.name], ['Tin']);

    // A match this week Tin has not answered keeps him reminded even with
    // no training; once answered, and with no training, nobody is.
    p.matches.add(PlanMatch(id: 'm', date: '2026-12-05', time: '18:00'));
    p.setNoTraining(monday, true);
    expect(p.unanswered(tin.id, now).training, isFalse);
    expect(p.unanswered(riko.id, now).matches.length, 1);
    p.vote('m:m', riko.id, PlanVote.yes);
    p.vote('m:m', tin.id, PlanVote.no);
    expect(p.toRemind(now), isEmpty);

    // Next week picked on Thursday: still only this week is asked about.
    p.setPollWeek(DateTime(2026, 12, 7));
    expect(p.toRemind(now), isEmpty);
    // From Saturday: next week - the vote shows it, the reminder asks it.
    final saturday = DateTime(2026, 12, 5, 12);
    expect(p.pollMonday(saturday), DateTime(2026, 12, 7));
    expect([for (final m in p.toRemind(saturday)) m.name], ['Riko', 'Tin']);
    tin.quiet = true;
    expect([for (final m in p.toRemind(saturday)) m.name], ['Riko']);
    expect(p.owesAnswer(ana.id, saturday), isTrue); // owes, but no phone

    // Kept, and shared: the later "no training" wins, a quiet member stays quiet.
    final back = PlanBook.fromJson(p.toJson());
    expect(back.member(tin.id)!.quiet, isTrue);
    expect(back.noTrainingIn(monday), isTrue);
    final base = PlanBook.fromJson(p.toJson());
    final mine = PlanBook.fromJson(p.toJson());
    mine.noTraining[planDate(monday)] = PlanMark('n', p.noTraining[planDate(monday)]!.at + 1); // later
    mine.member(riko.id)!.quiet = true;
    final merged = PlanBook.merged(base, mine, PlanBook.fromJson(p.toJson()));
    expect(merged.noTrainingIn(monday), isFalse);
    expect(merged.member(riko.id)!.quiet, isTrue);
  });

  test('reminded till a training of the week is agreed or you answered; from Saturday the next week', () {
    final p = PlanBook();
    final riko = p.add('Riko', uid: 'a');
    final tin = p.add('Tin', uid: 'b');
    final monday = DateTime(2026, 11, 30, 12);
    expect(p.owesAnswer(riko.id, monday), isTrue); // nothing agreed, nothing picked
    p.pick(PlanBook.pollDayKey(DateTime(2026, 11, 30), DateTime.tuesday), tin.id, true);
    expect([for (final m in p.toRemind(monday)) m.name], ['Riko']); // Tin answered

    // A training agreed (two may be): nobody is asked about this week any more.
    p.addOnce(DateTime(2026, 12, 1), '19:00', 'Quattro'); // Tuesday
    expect(p.owesAnswer(riko.id, monday), isFalse);
    expect(p.owesAnswer(riko.id, DateTime(2026, 12, 4, 12)), isFalse); // Friday too
    // Everyone is told it once: Tin and Riko, not one who turned it off.
    tin.quiet = true;
    final told = p.toAnnounce(monday);
    expect([for (final t in told) t.start], [DateTime(2026, 12, 1, 19)]);
    expect([for (final m in p.listeners) m.name], ['Riko']);
    told.forEach(p.markAnnounced);
    expect(p.toAnnounce(monday), isEmpty);
    p.addOnce(DateTime(2026, 12, 3), '20:00', 'Quattro'); // a second one that week: told too
    expect(p.toAnnounce(monday).length, 1);
    expect(PlanBook.fromJson(p.toJson()).announced, p.announced);

    // Saturday: next week, where nothing is agreed yet.
    expect(PlanBook.remindMonday(DateTime(2026, 12, 5, 12)), DateTime(2026, 12, 7));
    expect(p.owesAnswer(riko.id, DateTime(2026, 12, 5, 12)), isTrue);
    // "Can't this week" for next week answers it.
    p.pick(PlanBook.pollCantKey(DateTime(2026, 12, 7)), riko.id, true);
    expect(p.owesAnswer(riko.id, DateTime(2026, 12, 6, 12)), isFalse);
    // A training of every week agrees every week: nobody is asked.
    final q = PlanBook()..add('Ana', uid: 'c');
    q.slots.add(PlanSlot(id: 'tue', weekday: DateTime.tuesday, time: '19:00', since: '2026-11-01'));
    expect(q.owesAnswer(q.members.single.id, DateTime(2026, 12, 5, 12)), isFalse);
    // This week picked again on Saturday: the vote shows this week once more.
    p.pollWeek = PlanMark('2026-11-30', DateTime(2026, 12, 5, 9).millisecondsSinceEpoch);
    expect(p.pollMonday(DateTime(2026, 12, 5, 12)), DateTime(2026, 11, 30));
    p.pollWeek = PlanMark('2026-11-30', DateTime(2026, 12, 4, 9).millisecondsSinceEpoch); // picked Friday
    expect(p.pollMonday(DateTime(2026, 12, 5, 12)), DateTime(2026, 12, 7));
  });

  test("the club's Felgalizacija people come into the Plan, each once", () {
    final p = PlanBook()..add('Riko', uid: 'u1');
    p.add('ana'); // the same name, nobody's yet
    expect(
        p.takeFelgaMembers([
          (name: 'Riko', uid: 'u1'),
          (name: 'Ana', uid: 'u2'),
          (name: 'Marko', uid: null),
        ]),
        isTrue);
    expect(p.members.map((m) => '${m.name}:${m.uid}'), ['Riko:u1', 'ana:u2', 'Marko:null']);
    expect(p.member('felga:marko')?.name, 'Marko');
    // Nothing new: nothing changes.
    expect(p.takeFelgaMembers([(name: 'Marko', uid: null)]), isFalse);
    // Thrown out of the Plan: not brought back - someone new is.
    p.members.removeWhere((m) => m.name == 'Marko');
    expect(p.takeFelgaMembers([(name: 'Marko', uid: null), (name: 'Ivo', uid: null)]), isTrue);
    expect(p.members.map((m) => m.name), ['Riko', 'ana', 'Ivo']);
    // Kept in the book, and two phones bringing the same one make one.
    final back = PlanBook.fromJson(p.toJson());
    expect(back.fromFelga, {'riko', 'ana', 'marko', 'ivo'});
    final base = PlanBook.fromJson(PlanBook().toJson());
    final a = PlanBook.fromJson(base.toJson())..takeFelgaMembers([(name: 'Luka', uid: null)]);
    final b = PlanBook.fromJson(base.toJson())..takeFelgaMembers([(name: 'Luka', uid: null)]);
    final merged = PlanBook.merged(base, a, b);
    expect(merged.members.map((m) => m.name), ['Luka']);
    expect(merged.fromFelga, {'luka'});
  });

  test('a training or match that has begun stays in This week all its day, "Now", and is in the History too', () {
    final p = PlanBook()
      ..slots.add(PlanSlot(id: 'thu', weekday: DateTime.thursday, time: '19:00', since: '2026-11-29'))
      ..matches.add(PlanMatch(id: 'm', date: '2026-12-03', time: '18:00'));
    final weekEnd = DateTime(2026, 12, 9, 23, 59);
    final before = DateTime(2026, 12, 3, 18), after = DateTime(2026, 12, 3, 20);
    expect(p.terms(before, weekEnd).map((t) => t.key), contains('t:thu:2026-12-03'));
    expect(p.terms(after, weekEnd).map((t) => t.key), isNot(contains('t:thu:2026-12-03')));
    // That day, begun: still in This week, and in the History to confirm.
    expect(p.upcoming(after).map((t) => t.key), containsAll(['t:thu:2026-12-03', 'm:m']));
    expect(p.history(after).map((t) => t.key), containsAll(['t:thu:2026-12-03', 'm:m']));
    // The next day: gone from This week, still in the History.
    final nextDay = DateTime(2026, 12, 4, 0, 1);
    expect(p.upcoming(nextDay).map((t) => t.key), isNot(contains('t:thu:2026-12-03')));
    expect(p.upcoming(nextDay).map((t) => t.key), isNot(contains('m:m')));
    expect(p.history(nextDay).map((t) => t.key), contains('t:thu:2026-12-03'));
    expect(p.slots, hasLength(1)); // the weekly training itself stays
    final screen = File('lib/ui/plan_screen.dart').readAsStringSync();
    expect(screen, contains('planMatchesFirst(book.upcoming(now))'));
    // Begun today: "Today" in its corner is enough (no "Now" by its title).
    expect(screen, isNot(contains('plan-now')));
    expect(croatian['Now'], isNull);
  });

  test('a match added for later than this week shows in This week at once', () {
    final now = DateTime(2026, 12, 4, 10); // a Friday
    final p = PlanBook()
      ..slots.add(PlanSlot(id: 'thu', weekday: DateTime.thursday, time: '19:00', since: '2026-11-29'))
      ..matches.add(PlanMatch(id: 'today', date: '2026-12-04', time: '19:00'));
    final next = nextMatch(p, now); // a week after the last one
    expect(next.date, '2026-12-11');
    p.matches
      ..add(PlanMatch(id: 'next', date: next.date, time: next.time))
      ..add(PlanMatch(id: 'gone', date: '2026-12-01', time: '19:00'));
    final keys = p.upcoming(now).map((t) => t.key).toList();
    expect(keys, ['m:today', 't:thu:2026-12-10', 'm:next']);
    // Trainings stay within the 7 days: no training of the week after.
    expect(keys, isNot(contains('t:thu:2026-12-17')));
  });

  test('a match added for a time gone by says where it went', () {
    final screen = File('lib/ui/plan_screen.dart').readAsStringSync();
    expect(screen, contains("if (!book.upcoming(DateTime.now()).any((t) => t.key == 'm:\${match.id}')) {"));
    expect(screen, contains("ctx.toast(tr('This match has already begun: it is in the History at the bottom.'));"));
  });

  test('thrown out of the Plan on another phone: the Plan leaves that phone, the password changes', () {
    final before = PlanBook()
      ..members.add(PlanMember(id: 'a', name: 'Ana', uid: 'ua'))
      ..members.add(PlanMember(id: 'b', name: 'Bruno', uid: 'ub'));
    final now = PlanBook.fromJson(before.toJson())..members.removeWhere((m) => m.id == 'b');
    expect(planTakenOut(before.toJson(), now.toJson(), 'ub'), isTrue);
    expect(planTakenOut(before.toJson(), now.toJson(), 'ua'), isFalse);
    expect(planTakenOut(now.toJson(), now.toJson(), 'ub'), isFalse, reason: 'never in it here');
    final screen = File('lib/ui/plan_screen.dart').readAsStringSync();
    expect(screen, contains('if (planTakenOut(before.book, after.book, me)) {'));
    expect(screen, contains("tr('You are no longer a member of the Plan {name}.'"));
    final out = screen.indexOf("tr('Do you want to throw {name} out of the Plan?'");
    expect(screen.indexOf('clubChangePassword(ctx, planId: entry.id).then((next) {', out), greaterThan(out));
  });

  test('each Plan syncs on its own (a phone in two clubs syncs both from the menu)', () {
    final screen = File('lib/ui/plan_screen.dart').readAsStringSync();
    expect(screen, contains('final Set<String> _syncing = {}, _again = {};'));
    expect(screen, contains('if (_again.remove(entry.id)) Timer.run(() => _sync(entry, player));'));
  });

  test('one person brought in from the Felgalizacija here while joining elsewhere is in the Plan once', () {
    final base = PlanBook()..members.add(PlanMember(id: 'a', name: 'Ana', uid: 'ua'));
    // Here: Bruno came in from the Felgalizacija (with his account).
    final mine = PlanBook.fromJson(base.toJson())..takeFelgaMembers([(name: 'Bruno', uid: 'ub')]);
    // Online: Bruno joined the Plan on his own phone, and voted.
    final theirs = PlanBook.fromJson(base.toJson())
      ..members.add(PlanMember(id: 'b', name: 'Bruno', uid: 'ub'))
      ..vote('m:x', 'b', PlanVote.yes);
    mine.vote('m:y', 'felga:bruno', PlanVote.no);
    final out = PlanBook.merged(base, mine, theirs);
    expect(out.members.map((m) => m.id), ['a', 'b'], reason: 'the one he joined as kept');
    expect(out.voteOf('m:x', 'b'), PlanVote.yes);
    expect(out.voteOf('m:y', 'b'), PlanVote.no, reason: 'the vote under the other goes over');
    // The same name from the Felgalizacija, no account on either: one too.
    final named = PlanBook()
      ..members.add(PlanMember(id: 'x', name: 'Ivo'))
      ..members.add(PlanMember(id: 'felga:ivo', name: 'ivo '));
    expect(named.oneEach(), isTrue);
    expect(named.members.single.id, 'x');
    // Two people of one name with different accounts stay two.
    final two = PlanBook()
      ..members.add(PlanMember(id: 'x', name: 'Ivo', uid: 'u1'))
      ..members.add(PlanMember(id: 'felga:ivo', name: 'Ivo', uid: 'u2'));
    expect(two.oneEach(), isFalse);
  });

  test('a match keeps its round (1 to 99), shown top left as "5." over Round', () {
    final p = PlanBook()..matches.add(PlanMatch(id: 'm', date: '2026-12-11', time: '19:00', round: 5));
    p.matches.add(PlanMatch(id: 'n', date: '2026-12-18', time: '19:00'));
    final back = PlanBook.fromJson(p.toJson());
    expect(back.matches.map((m) => m.round), [5, null]);
    expect(p.toJson(), isNot(contains('"round":null')));
    // Something wrong stored: no round.
    final bad = p.toJson().replaceFirst('"round":5', '"round":"x"');
    expect(PlanBook.fromJson(bad).matches.first.round, isNull);
    expect(PlanBook.fromJson(p.toJson().replaceFirst('"round":5', '"round":140')).matches.first.round, isNull);
    // A round changed on one phone comes to the other.
    final mine = PlanBook.fromJson(p.toJson())..matches.first.round = 6;
    expect(PlanBook.merged(p, mine, PlanBook.fromJson(p.toJson())).matches.first.round, 6);
    final screen = File('lib/ui/plan_screen.dart').readAsStringSync();
    expect(screen, contains("el('span', cls: 'plan-days-n', text: '\$round.'),"));
    expect(screen, contains('..append(_roundCorner(book.matchOf(term)?.round))'));
    expect(croatian['Round'], 'Kolo');
    expect(File('web/styles.css').readAsStringSync(), contains('margin: calc(10px + 0.5cm) 0 -2px;'));
  });

  test('a best day only when one day alone has the most picks; a tie has none', () {
    final book = plan();
    final riko = book.members.first.id, tin = book.members.last.id;
    final wednesday = DateTime(2026, 12, 2, 10), monday = DateTime(2026, 11, 30);
    expect(book.pollOneBest(wednesday), isFalse); // nothing picked
    book
      ..pick(PlanBook.pollDayKey(monday, DateTime.thursday), riko, true)
      ..pick(PlanBook.pollDayKey(monday, DateTime.friday), tin, true);
    expect(book.pollOneBest(wednesday), isFalse); // one each: a tie
    book.pick(PlanBook.pollDayKey(monday, DateTime.friday), riko, true);
    expect(book.pollOneBest(wednesday), isTrue); // Friday 2, Thursday 1
    // A day gone by does not count.
    book.pick(PlanBook.pollDayKey(monday, DateTime.monday), tin, true);
    book.pick(PlanBook.pollDayKey(monday, DateTime.monday), riko, true);
    expect(book.pollOneBest(wednesday), isTrue);
    final screen = File('lib/ui/plan_screen.dart').readAsStringSync();
    expect(screen, contains("tr('A tie: no best day yet')"));
  });

  test("a training: \"I'm coming\" - already on for whoever picked its day, until taken back", () {
    final book = plan();
    final riko = book.members.first.id, tin = book.members.last.id;
    final monday = DateTime(2026, 11, 30);
    final thursday = book.terms(monday, DateTime(2026, 12, 6, 23, 59)).firstWhere((t) => t.key.startsWith('t:thu'));
    expect(book.comesTo(thursday, riko), isFalse);
    // Picked Thursday in When training? for that week: coming.
    book.pick(PlanBook.pollDayKey(monday, DateTime.thursday), riko, true);
    expect(book.comesTo(thursday, riko), isTrue);
    expect(book.notComing(thursday, riko), isFalse);
    // Taken back: not coming, though the pick stays.
    book.vote(thursday.key, riko, PlanVote.no);
    expect(book.comesTo(thursday, riko), isFalse);
    expect(book.notComing(thursday, riko), isTrue);
    // Pressed by someone who picked nothing: coming; saved and read back.
    book.vote(thursday.key, tin, PlanVote.yes);
    final back = PlanBook.fromJson(book.toJson());
    expect(back.comesTo(thursday, tin), isTrue);
    expect(back.comesTo(thursday, riko), isFalse);
    // The page: the answer and the Answers on a training's card; the + under
    // the cards, above the line to When training?.
    final screen = File('lib/ui/plan_screen.dart').readAsStringSync();
    expect(screen, contains("..append(el('span', text: tr(\"I'm coming\")))"));
    expect(screen, contains('book.vote(term.key, mine.id, coming ? PlanVote.no : PlanVote.yes);'));
    expect(screen, contains("_addWho(names, tr('Coming'), come);"));
    expect(screen, contains('      ..append(addPart(book, now))\n      ..append(felgaArrow())'));
  });

  test('back on a new phone: the old member is the new account, answers given meanwhile go to it', () {
    final p = plan();
    final riko = p.members.first;
    riko.push = 'old-phone';
    final again = p.add('Riko 2', uid: 'b')..push = 'new-phone';
    p.vote('t1', again.id, PlanVote.yes);
    p.vote('t2', riko.id, PlanVote.no);
    p.vote('t2', again.id, PlanVote.yes);
    expect(p.moveTo(riko.id, 'b'), isTrue);
    expect(p.members.map((m) => m.name), ['Riko', 'Tin']);
    expect(riko.uid, 'b');
    expect(riko.push, 'new-phone');
    expect(p.voteOf('t1', riko.id), PlanVote.yes);
    expect(p.voteOf('t2', riko.id), PlanVote.no, reason: 'their own answer stays');
    // Nothing joined meanwhile: the old phone is told nothing more.
    final q = plan();
    q.members.first.push = 'old-phone';
    expect(q.moveTo(q.members.first.id, 'c'), isTrue);
    expect(q.members.first.push, isNull);
    expect(q.moveTo('nobody', 'c'), isFalse);
  });

  test('joining: names of other phones offered too, asked first; never picked on their own', () {
    final club = File('lib/ui/club_screen.dart').readAsStringSync();
    expect(club, contains('for (final n in [...part.names, ...part.taken])'));
    expect(club, contains("tr('Are you {name}?', {'name': name})"));
    expect(club, contains("if (!parts.any((p) => p.\$1.taken.contains(name))) return go();"));
    // The Felgalizacija that follows the Plan picks only from names nobody has.
    expect(club, contains('felga.names.where((n) => mine.contains(n.trim().toLowerCase())).firstOrNull'));
    // Already in as someone new: the club's box takes the old name back.
    expect(club, contains("tr('Were you in the club on another phone?')"));
    expect(club, contains('if (p != null) await planMoveHere(p.id, name, player);'));
    expect(club, contains('if (f != null) await felgaMoveHere(f.id, name, player);'));
    final felga = File('lib/ui/felga_screen.dart').readAsStringSync();
    expect(felga, contains("book.note(who, 'moved', {'member': name});"));
    expect(felga, contains("what = 'moved'; // back on a new phone"));
  });

  test('a member taken back on a new phone, while another phone voted: both kept', () {
    final base = plan();
    final again = base.add('Riko 2', uid: 'b');
    final mine = PlanBook.fromJson(base.toJson());
    mine.moveTo(mine.members.first.id, 'b');
    final theirs = PlanBook.fromJson(base.toJson());
    theirs.vote('t1', theirs.members[1].id, PlanVote.yes);
    final out = PlanBook.merged(base, mine, theirs);
    expect(out.members.map((m) => m.name), ['Riko', 'Tin']);
    expect(out.members.first.uid, 'b');
    expect(out.members.any((m) => m.id == again.id), isFalse);
    expect(out.voteOf('t1', out.members[1].id), PlanVote.yes);
  });
}
