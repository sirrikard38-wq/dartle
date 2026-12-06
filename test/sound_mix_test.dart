import 'dart:io';

import 'package:test/test.dart';

/// Dartle's sounds never quiet the music the phone plays: on an iPhone the
/// page's sound is "ambient", and the sound context sleeps between sounds,
/// woken only for one ([SoundService._wake]).
void main() {
  final sound = File('lib/ui/sound.dart').readAsStringSync();

  test("an iPhone mixes Dartle's sounds with its music", () {
    expect(sound, contains("session?.setProperty('type'.toJS, 'ambient'.toJS);"));
  });

  test('the sound context is woken only for a sound, then sleeps again', () {
    expect(sound, contains("if (sleeping.state == 'running') sleeping.suspend();"));
    // Woken by the first tap only, not by every tap.
    final unlock = sound.substring(sound.indexOf('void _unlockOnFirstTap()'), sound.indexOf('static const String clipPath'));
    expect(unlock, contains('if (_shared != null && !_cutOff(_shared!)) return;'));
    // Nothing wakes it but [_wake].
    expect(RegExp(r'\.resume\(\)').allMatches(sound), hasLength(1));
    expect(sound, contains('final ctx = _wake(duration);'));
    expect(sound, contains('final context = SoundService._wake(Duration(milliseconds: (_lengthOf(signal) * 1000).round()));'));
  });

  test('the +1 boing plays on the same context once there is one', () {
    final local = sound.substring(sound.indexOf('void playFelgaBoing()'));
    expect(local.indexOf('return _boingOnContext();'), lessThan(local.indexOf('web.HTMLAudioElement()')));
  });

  test('a Countdown signal the sound context cannot play is played as a clip', () {
    final signal = sound.substring(sound.indexOf('void playCountdownSignal('));
    expect(signal, contains("if (context.state == 'running') return;"));
    expect(signal, contains('SoundService._letGo(context);'));
    expect(signal, contains('_playSignalClip(signal);'));
    // The clip: the same tones, as a WAV file.
    expect(sound, contains("text(0, 'RIFF');"));
    expect(sound, contains("web.BlobPropertyBag(type: 'audio/wav')"));
  });

  test('on Android Countdown signals are clips from the start, read before the first beep', () {
    expect(sound, contains('bool _signalsAsClips = _onAndroid();'));
    expect(sound, contains("userAgent.contains('Android')"));
    final screen = File('lib/ui/countdown_screen.dart').readAsStringSync();
    // A fresh setup, a round started, and a round come back (menu or page).
    expect(RegExp(r'prepareCountdownSounds\(\);').allMatches(screen).length, 4);
  });
}
