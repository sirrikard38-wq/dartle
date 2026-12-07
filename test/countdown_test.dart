import 'dart:math';

import 'package:dartle/dartle.dart';
import 'package:test/test.dart';

CountdownRound round(String label, int hits, int seconds, [int minute = 0]) =>
    CountdownRound(label: label, hits: hits, seconds: seconds, at: DateTime(2026, 12, 5, 12, minute));

void main() {
  group('the segments', () {
    test('every segment of the board once: S, D and T of 1 to 20, 25 and Bull', () {
      expect(CountdownTarget.all, hasLength(62));
      expect(CountdownTarget.all.toSet(), hasLength(62));
      expect(CountdownTarget.all.map((t) => t.label), containsAll(['S1', 'D1', 'T20', 'S17', '25', 'Bull']));
      for (final t in CountdownTarget.all) {
        expect(CountdownTarget.fromLabel(t.label), t);
      }
    });

    test('at random, never the same one twice in a row', () {
      final random = Random(7);
      var last = CountdownTarget.random(random);
      final seen = <CountdownTarget>{last};
      for (var i = 0; i < 3000; i++) {
        final next = CountdownTarget.random(random, not: last);
        expect(next, isNot(last));
        seen.add(next);
        last = next;
      }
      expect(seen, hasLength(62), reason: 'every segment comes up');
    });
  });

  group('the kinds picked', () {
    test('25 is a single and the Bull a double, as on the board', () {
      expect(CountdownTarget.fromLabel('25')!.kind, CountdownKind.s);
      expect(CountdownTarget.fromLabel('Bull')!.kind, CountdownKind.d);
      expect(CountdownTarget.fromLabel('T5')!.kind, CountdownKind.t);
    });

    test('only segments of the kinds picked come up', () {
      final random = Random(3);
      for (final kinds in [
        {CountdownKind.d},
        {CountdownKind.s, CountdownKind.t},
        {CountdownKind.t},
      ]) {
        final seen = {for (var i = 0; i < 2000; i++) CountdownTarget.random(random, kinds: kinds)};
        expect(seen.map((t) => t.kind).toSet(), kinds);
        expect(seen, hasLength(CountdownTarget.all.where((t) => kinds.contains(t.kind)).length));
      }
    });
  });

  group('the best', () {
    test('hits a minute: 5 in 2 minutes beats 5 in 10', () {
      final archive = CountdownArchive()
        ..add('Marko', round('S17', 5, 600))
        ..add('Marko', round('S17', 5, 120, 1));
      expect(archive.bestOf('Marko', 'S17')!.seconds, 120);
      expect(round('S17', 5, 120).perMinute, 2.5);
    });

    test('each segment has its own', () {
      final archive = CountdownArchive()
        ..add('Marko', round('S17', 9, 60))
        ..add('Marko', round('D1', 2, 120));
      expect(archive.bestOf('Marko', 'D1')!.hits, 2);
      expect(archive.bestOf('Marko', 'S17')!.hits, 9);
      expect(archive.bestOf('Marko', 'T20'), isNull);
    });

    test('a round under a minute, or with no hit, is never the best', () {
      final archive = CountdownArchive()
        ..add('Marko', round('D1', 1, 10))
        ..add('Marko', round('D1', 0, 300));
      expect(archive.bestOf('Marko', 'D1'), isNull);
      expect(archive.roundsOf('Marko'), hasLength(2), reason: 'both still in the archive');
    });

    test('two as good: the first stays the best', () {
      final archive = CountdownArchive()
        ..add('Marko', round('T20', 2, 60))
        ..add('Marko', round('T20', 4, 120, 1))
        ..add('Marko', round('T20', 2, 60, 2));
      expect(archive.bestOf('Marko', 'T20')!.at.minute, 0);
    });

    test('each player their own, whatever the capitals and spaces', () {
      final archive = CountdownArchive()
        ..add('Marko', round('S1', 3, 60))
        ..add('Ana', round('S1', 6, 60));
      expect(archive.bestOf(' marko', 'S1')!.hits, 3);
      expect(archive.bestOf('ANA', 'S1')!.hits, 6);
    });
  });

  group('the archive', () {
    test('kept and read back, the newest first', () {
      final archive = CountdownArchive()
        ..add('Marko', round('S17', 5, 120))
        ..add('Marko', round('Bull', 1, 600, 5));
      final back = CountdownArchive.fromJson(archive.toJson());
      expect(back.roundsOf('Marko').map((r) => r.label), ['Bull', 'S17']);
      expect(back.roundsOf('Marko').last.hits, 5);
    });

    test('a renamed player takes the rounds along, unless the new name played here', () {
      final archive = CountdownArchive()
        ..add('Marko', round('S17', 5, 120))
        ..add('Ivo', round('Bull', 1, 600, 5));
      expect(archive.rename('Marko', 'Mare'), isTrue);
      expect(archive.roundsOf('Mare'), hasLength(1));
      expect(archive.roundsOf('Marko'), isEmpty);
      expect(archive.rename('Mare', 'Ivo'), isFalse); // Ivo is another player
      expect(archive.roundsOf('Mare'), hasLength(1));
      expect(archive.rename('mare', 'Mare '), isFalse); // the same name
    });

    test('a broken round is left out alone; nonsense is an empty archive', () {
      final back = CountdownArchive.fromJson(
          '{"players":{"marko":[{"s":"S1","h":2,"t":60,"at":0},{"s":"S2"},7]}}');
      expect(back.roundsOf('Marko'), hasLength(1));
      expect(CountdownArchive.fromJson('nonsense').players, isEmpty);
      expect(CountdownArchive.fromJson(null).players, isEmpty);
    });

    test('at most 1000 rounds a player, the oldest go', () {
      final archive = CountdownArchive();
      for (var i = 0; i < 1005; i++) {
        archive.add('Marko', CountdownRound(label: 'S1', hits: i, seconds: 60, at: DateTime(2026).add(Duration(minutes: i))));
      }
      expect(archive.roundsOf('Marko'), hasLength(1000));
      expect(archive.roundsOf('Marko').last.hits, 5);
    });
  });

  test('played on a day: the rounds that ended that day added up; a new day starts at 0', () {
    final archive = CountdownArchive()
      ..add('Marko', CountdownRound(label: 'S1', hits: 1, seconds: 600, at: DateTime(2026, 12, 6, 9)))
      ..add('Marko', CountdownRound(label: 'S2', hits: 1, seconds: 300, at: DateTime(2026, 12, 6, 23, 59)))
      ..add('Marko', CountdownRound(label: 'S3', hits: 1, seconds: 120, at: DateTime(2026, 12, 5, 22)));
    expect(archive.secondsOn('marko', DateTime(2026, 12, 6, 12)), 900);
    expect(archive.secondsOn('Marko', DateTime(2026, 12, 7)), 0);
  });

  group('the clock', () {
    test('a signal at 10 seconds, the rhythm of each of the last 5, and the end at 0', () {
      final heard = <CountdownSignal>[];
      for (var left = 20.0; left > -0.2; left -= 0.1) {
        heard.addAll(CountdownClock.crossed(left, left - 0.1));
      }
      expect(heard, [
        CountdownSignal.warn,
        CountdownSignal.five, CountdownSignal.four, CountdownSignal.three, CountdownSignal.two, CountdownSignal.one,
        CountdownSignal.end,
      ]);
    });

    test('a big step (a phone asleep) still gives each signal once', () {
      expect(CountdownClock.crossed(12, -1), [
        CountdownSignal.warn,
        CountdownSignal.five, CountdownSignal.four, CountdownSignal.three, CountdownSignal.two, CountdownSignal.one,
        CountdownSignal.end,
      ]);
    });

    test('the face rounds up: 00:00 from a minute, then seconds alone, one figure under 10', () {
      expect(CountdownClock.face(402), '06:42');
      expect(CountdownClock.face(60), '01:00');
      expect(CountdownClock.face(59.2), '01:00');
      expect(CountdownClock.face(58.5), '59');
      expect(CountdownClock.face(42), '42');
      expect(CountdownClock.face(9), '9');
      expect(CountdownClock.face(0.2), '1');
      expect(CountdownClock.face(-3), '0');
      expect(CountdownClock.span(120), '2 min');
      expect(CountdownClock.span(90), '1 min 30 s');
      expect(CountdownClock.span(45), '45 s');
      expect(CountdownClock.span(3900), '1 h 5 min');
    });

    test('half the time and a minute left are heard too', () {
      final heard = <CountdownSignal>[];
      for (var left = 300.0; left > -0.2; left -= 0.1) {
        heard.addAll(CountdownClock.crossed(left, left - 0.1, total: 300));
      }
      expect(heard.take(3), [CountdownSignal.half, CountdownSignal.minute, CountdownSignal.warn]);
      // Half of 2 minutes is the minute: heard once.
      expect(CountdownClock.crossed(61, 59, total: 120), [CountdownSignal.minute]);
      // A round of 15 s: no half (under 10 s).
      expect(CountdownClock.crossed(8, 7, total: 15), isEmpty);
    });
  });

  test('a segment typed: S, D or T and 1-20, or Bull; anything else is none', () {
    expect(CountdownTarget.typed('s17')?.label, 'S17');
    expect(CountdownTarget.typed(' D1 ')?.label, 'D1');
    expect(CountdownTarget.typed('T20')?.label, 'T20');
    expect(CountdownTarget.typed('bull')?.label, 'Bull');
    expect(CountdownTarget.typed('BULL')?.label, 'Bull');
    for (final no in ['', 'S0', 'D21', 'T05', '25', 'S25', 'X5', 'S', 'DB', '20']) {
      expect(CountdownTarget.typed(no), isNull, reason: no);
    }
  });

  test('a hit added once the time was up: the round kept is mended, the others as they were', () {
    final last = round('D2', 0, 60, 2);
    final archive = CountdownArchive()
      ..add('Marko', round('D2', 0, 60, 1))
      ..add('Marko', last);
    final back = CountdownArchive.fromJson(archive.toJson());
    final mended = last.withHits(1);
    expect(back.replace('marko', last, mended), isTrue);
    expect(back.roundsOf('Marko').map((r) => r.hits), [1, 0]);
    expect(identical(back.bestOf('Marko', 'D2'), mended), isTrue);
    expect(back.replace('Marko', last, mended), isFalse); // no longer there as it was
    expect(back.replace('Ivo', last, mended), isFalse);
  });
}
