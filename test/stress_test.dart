// Many phones at once take a while, more so while the other tests run beside
// them: 2 minutes each, not the usual 30 seconds.
@Timeout(Duration(minutes: 2))
library;

import 'dart:math' as math;

import 'package:dartle/dartle.dart';
import 'package:test/test.dart';

/// A big club: many phones pressing and voting at the same moment, all
/// sending at once through one online place. Nothing may be lost and every
/// phone must end with the same book.
class _Phone {
  _Phone(this.copy);

  FelgaCopy copy;
}


/// The online place as Firebase keeps it: a write is checked (one more than
/// what is there) and made in one step, so of writes sent at once exactly one
/// goes through. Each answer comes back later, so the phones interleave.
class _AtomicRemote implements FelgaRemote {
  final Map<String, RemoteFelga> _places = {};
  int fetches = 0, revs = 0;

  @override
  Future<String> me() async => 'x';

  @override
  Future<RemoteFelga?> fetch(String key) async {
    fetches++;
    final now = _places[key];
    await Future<void>.delayed(Duration.zero);
    return now;
  }

  @override
  Future<int?> revOf(String key) async {
    revs++;
    final now = _places[key]?.rev;
    await Future<void>.delayed(Duration.zero);
    return now;
  }

  @override
  Future<bool> push(String key, RemoteFelga next) async {
    final ok = next.rev == (_places[key]?.rev ?? 0) + 1;
    if (ok) _places[key] = next;
    await Future<void>.delayed(Duration.zero);
    return ok;
  }
}

/// Every phone sends at once (each one's fetch before anyone's write, so only
/// one write of each round goes through), round after round, until no phone
/// has anything left to send; then each brings in the last of it.
Future<void> _syncAll(_AtomicRemote online, List<_Phone> phones, SharedKind kind) async {
  for (var round = 0; round < 200 && phones.any((p) => p.copy.changed); round++) {
    await Future.wait([
      for (final p in phones) syncFelga(online, 'club', p.copy, kind: kind).then((c) => p.copy = c),
    ]);
  }
  for (final p in phones) {
    p.copy = await syncFelga(online, 'club', p.copy, kind: kind);
  }
  expect(phones.where((p) => p.copy.changed), isEmpty, reason: 'every change sent');
}

Future<List<_Phone>> _join(_AtomicRemote online, String startBook, int count, SharedKind kind) async {
  final first = _Phone(FelgaCopy(name: 'Klub', book: startBook));
  first.copy = await syncFelga(online, 'club', first.copy, kind: kind);
  final there = (await online.fetch('club'))!;
  return [
    first,
    for (var i = 1; i < count; i++)
      _Phone(FelgaCopy(name: there.name, book: there.book, rev: there.rev, baseName: there.name, baseBook: there.book)),
  ];
}

void main() {
  test('30 phones pressing +1 at once: every felga counted, the same everywhere', () async {
    final online = _AtomicRemote();
    final names = [for (var i = 0; i < 30; i++) 'Igrač $i'];
    final start = FelgaLedger();
    for (final n in names) {
      start.add(n);
    }
    final phones = await _join(online, start.toJson(), 30, felgaKind);
    final random = math.Random(7);
    final pressed = {for (final n in names) n: 0};
    final day = DateTime(2026, 12, 5);
    for (var wave = 0; wave < 3; wave++) {
      for (final p in phones) {
        final l = FelgaLedger.fromJson(p.copy.book);
        for (var k = 0; k < 2; k++) {
          final m = l.members[random.nextInt(l.members.length)];
          l.step(m, 1, day);
          l.note('Phone', 'plus', {'member': m.name});
          pressed[m.name] = pressed[m.name]! + 1;
        }
        p.copy = p.copy.withNow(book: l.toJson());
      }
      await _syncAll(online, phones, felgaKind);
    }
    final books = {for (final p in phones) p.copy.book};
    expect(books, hasLength(1), reason: 'one book on every phone');
    final l = FelgaLedger.fromJson(books.single);
    expect({for (final m in l.members) m.name: m.points}, pressed);
    expect(l.log.where((e) => e.what == 'plus'), hasLength(30 * 2 * 3), reason: 'every line of the log, once');
  });

  test('30 phones voting on one match at once (and some changing their minds): every vote kept', () async {
    final online = _AtomicRemote();
    final start = PlanBook()..matches.add(PlanMatch(id: 'm1', date: '2026-12-11', time: '19:00'));
    for (var i = 0; i < 30; i++) {
      start.members.add(PlanMember(id: 'p$i', name: 'Igrač $i'));
    }
    final phones = await _join(online, start.toJson(), 30, planKind);
    final want = <String, PlanVote>{};
    final random = math.Random(3);
    for (var wave = 0; wave < 2; wave++) {
      for (final (i, p) in phones.indexed) {
        if (wave == 1 && i.isOdd) continue; // only some change their minds
        final b = PlanBook.fromJson(p.copy.book);
        final vote = PlanVote.values[random.nextInt(PlanVote.values.length)];
        b.vote('m:m1', 'p$i', vote);
        want['p$i'] = vote;
        p.copy = p.copy.withNow(book: b.toJson());
      }
      await _syncAll(online, phones, planKind);
    }
    final books = {for (final p in phones) p.copy.book};
    expect(books, hasLength(1), reason: 'one book on every phone');
    final b = PlanBook.fromJson(books.single);
    expect({for (var i = 0; i < 30; i++) 'p$i': b.voteOf('m:m1', 'p$i')}, want);
  });

  test('30 people joining one Plan at once: all of them in it, each once', () async {
    final online = _AtomicRemote();
    final phones = await _join(online, PlanBook().toJson(), 30, planKind);
    for (final (i, p) in phones.indexed) {
      final b = PlanBook.fromJson(p.copy.book)..members.add(PlanMember(id: 'p$i', name: 'Igrač $i', uid: 'u$i'));
      p.copy = p.copy.withNow(book: b.toJson());
    }
    await _syncAll(online, phones, planKind);
    final b = PlanBook.fromJson(phones.first.copy.book);
    expect(b.members.map((m) => m.id).toSet(), {for (var i = 0; i < 30; i++) 'p$i'});
    expect(b.members, hasLength(30));
  });

  test('a phone with nothing new asks only how many times it was written, not for the whole book', () async {
    final online = _AtomicRemote();
    final phones = await _join(online, (FelgaLedger()..add('Ana')).toJson(), 2, felgaKind);
    await _syncAll(online, phones, felgaKind);
    final (fetches, revs) = (online.fetches, online.revs);
    for (var look = 0; look < 10; look++) {
      phones.first.copy = await syncFelga(online, 'club', phones.first.copy);
    }
    expect(online.fetches, fetches, reason: 'no book downloaded');
    expect(online.revs, revs + 10);
    // Something new online: then the book comes.
    final l = FelgaLedger.fromJson(phones.last.copy.book);
    l.step(l.members.first, 1, DateTime(2026, 12, 5));
    phones.last.copy = await syncFelga(online, 'club', phones.last.copy.withNow(book: l.toJson()));
    phones.first.copy = await syncFelga(online, 'club', phones.first.copy);
    expect(FelgaLedger.fromJson(phones.first.copy.book).members.first.points, 1);
  });
}
