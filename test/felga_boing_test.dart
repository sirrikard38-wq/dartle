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
    expect(felga, contains('FelgaLedger.freshPlus(FelgaLedger.fromJson(now.book), FelgaLedger.fromJson(book), DateTime.now())'));
    final sound = File('lib/ui/sound.dart').readAsStringSync();
    final far = sound.substring(sound.indexOf('void playFelgaBoingFromAfar()'));
    expect(far, contains('if (SoundService.mutedNow) return;'));
  });
}
