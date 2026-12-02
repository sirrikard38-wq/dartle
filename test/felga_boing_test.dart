import 'dart:io';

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
}
