import 'dart:io';

import 'package:dartle/src/felga/felga_ledger.dart';
import 'package:test/test.dart';

/// Every +1 felga plays the boing: the clip is there, saved for offline use,
/// and played only on a +1 that counted (never on a -1).
void main() {
  test('a +1 felga plays the boing', () {
    expect(File('web/audio/felga-boing.mp3').existsSync(), isTrue);
    expect(File('web/sw.js').readAsStringSync(), contains("'audio/felga-boing.mp3'"));
    final sound = File('lib/ui/sound.dart').readAsStringSync();
    expect(sound, contains("felgaBoingPath = 'audio/felga-boing.mp3'"));
    expect(sound, contains('if (SoundService.mutedNow) return;'));
    final felga = File('lib/ui/felga_screen.dart').readAsStringSync();
    final counted = felga.indexOf('if (!ledger.step(member, by, DateTime.now())) return;');
    final boing = felga.indexOf('if (by > 0) playFelgaBoing();');
    expect(counted, greaterThan(0));
    expect(boing, greaterThan(counted), reason: 'only once the +1 counted');
    expect('playFelgaBoing('.allMatches(felga).length, 1);
  });

  test("a +1 pressed on another phone plays the boing here too, an old one doesn't", () {
    final had = FelgaLedger()..add('Riko');
    final now = FelgaLedger.fromJson(had.toJson());
    expect(FelgaLedger.freshPlus(had, now, DateTime.now()), isFalse, reason: 'nothing new');
    now.note('Miha', 'minus', {'member': 'Riko'});
    expect(FelgaLedger.freshPlus(had, now, DateTime.now()), isFalse, reason: 'a -1 is silent');
    now.note('Miha', 'plus', {'member': 'Riko'});
    expect(FelgaLedger.freshPlus(had, now, DateTime.now()), isTrue);
    expect(FelgaLedger.freshPlus(had, now, DateTime.now().add(const Duration(minutes: 5))), isFalse,
        reason: 'a history that came in late');
    expect(FelgaLedger.freshPlus(now, now, DateTime.now()), isFalse, reason: 'already here');

    final felga = File('lib/ui/felga_screen.dart').readAsStringSync();
    expect(felga, contains("if (steps.any((s) => s.what == 'plus')) playFelgaBoingFromAfar();"));
    final sound = File('lib/ui/sound.dart').readAsStringSync();
    final far = sound.substring(sound.indexOf('void playFelgaBoingFromAfar()'));
    expect(far, contains('if (SoundService.mutedNow) return;'));
  });

  test('a +1 or -1 pressed on another phone flashes here, with the same fireworks', () {
    final had = FelgaLedger()..add('Riko');
    final now = FelgaLedger.fromJson(had.toJson())
      ..note('Miha', 'plus', {'member': 'Riko'})
      ..note('Miha', 'minus', {'member': 'Riko'})
      ..note('Miha', 'paid', {'member': 'Riko'});
    expect(FelgaLedger.freshSteps(had, now, DateTime.now()).map((e) => e.what), ['plus', 'minus']);
    expect(FelgaLedger.freshSteps(had, now, DateTime.now().add(const Duration(minutes: 5))), isEmpty);
    final felga = File('lib/ui/felga_screen.dart').readAsStringSync();
    final sync = felga.substring(felga.indexOf('Future<void> _sync(FelgaEntry entry)'));
    expect(sync, contains('_flashes.add(_Flash(member, by, gold: by > 0 && member.points > others && member.points - 1 <= others));'));
  });

  test('louder (2026-12-08): the boing 20% up, Countdown\'s sounds 10% up (not Practice\'s cheer)', () {
    final sound = File('lib/ui/sound.dart').readAsStringSync();
    expect(sound, contains('const double felgaBoingGain = 1.2;'));
    expect(sound, contains('louder.gain.value = felgaBoingGain;'));
    expect(sound, contains('..connect(louder)'));
    expect(sound, contains('const double countdownLouder = 1.1;'));
    expect(sound, contains('(hz, start, length, signal == CountdownSignal.cheer ? volume : volume * countdownLouder),'));
  });

  test('Countdown clips are played once (muted) by a tap, so the clock may play them later (2026-12-11)', () {
    final sound = File('lib/ui/sound.dart').readAsStringSync();
    final prepare = sound.substring(sound.indexOf('void prepareCountdownSounds() {'));
    expect(prepare, contains('_unlock(signal, _signalPlayer(signal));'));
    expect(prepare, contains('SoundService._wake(const Duration(milliseconds: 200));'));
    expect(sound, contains('player.muted = true;'));
    // A signal asked for while its clip is being played muted: heard right after.
    expect(sound, contains('if (_unlocking.contains(signal)) {\n    _wanted.add(signal);'));
    expect(sound, contains('if (_wanted.remove(signal)) _playSignalClip(signal);'));
    // Opening Countdown and starting a round (taps) make them ready.
    final screen = File('lib/ui/countdown_screen.dart').readAsStringSync();
    expect('prepareCountdownSounds();'.allMatches(screen).length, greaterThanOrEqualTo(3));
  });
}
