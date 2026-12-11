import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../dartle.dart';

/// Plays the celebration for an optimal checkout, for [duration].
///
/// Looks for a user-supplied clip at `audio/optimal.mp3` (put your own,
/// properly licensed file at `web/audio/optimal.mp3`). If it is missing or
/// cannot play, falls back to a short original synthesized fanfare, so the
/// feature works out of the box without bundling any copyrighted music.
class SoundService {
  SoundService() {
    try {
      _muted = web.window.localStorage.getItem(_storageKey) == 'off';
    } on Object {
      _muted = false;
    }
    _mixWithOtherSound();
    _unlockOnFirstTap();
  }

  /// Dartle's sounds play over whatever else the phone plays (music, say),
  /// never quieting or stopping it: an iPhone (Safari 16.4 and later) is told
  /// the page's sound is "ambient". Other phones have no such switch; there
  /// the page's sound context sleeps whenever no sound plays ([_wake]), so it
  /// is never taken for a page that is playing.
  static void _mixWithOtherSound() {
    try {
      final session = (web.window.navigator as JSObject).getProperty<JSObject?>('audioSession'.toJS);
      session?.setProperty('type'.toJS, 'ambient'.toJS);
    } on Object {
      // Not on this phone.
    }
  }

  /// iPhones and iPads only let a page make sound from an audio context that a
  /// tap has started. So the first tap anywhere creates and wakes one (only
  /// for a moment: see [_wake]), and every sound later uses that same context.
  /// A context the phone cut off (see [_wake]) is made anew at the next tap.
  void _unlockOnFirstTap() {
    final unlock = ((web.Event event) {
      if (_shared != null && !_cutOff(_shared!)) return;
      try {
        _wake(Duration.zero);
        _warmBoing();
      } on Object {
        // No audio support: the game still works without sound.
      }
    }).toJS;
    for (final type in const ['touchend', 'pointerdown', 'click', 'keydown']) {
      web.document.addEventListener(type, unlock);
    }
  }

  static const String clipPath = 'audio/optimal.mp3';
  static const Duration duration = Duration(seconds: 4);
  static const String _storageKey = 'dartle.sound';
  static const Duration _fade = Duration(milliseconds: 500);

  bool _muted = false;
  DateTime? _busyUntil;

  /// The page's one audio context (see [_unlockOnFirstTap]), kept for good.
  static web.AudioContext? _shared;

  static Timer? _sleep;

  /// Cut off by the phone: Chrome on Android puts a page's sound
  /// "interrupted" when another app (a video, say) takes the sound, and it
  /// stays so - waking it does nothing - so not a beep is heard after.
  /// Closed too: of no more use.
  static bool _cutOff(web.AudioContext context) => context.state == 'interrupted' || context.state == 'closed';

  /// [context] let go: closed, and a new one made at the next sound.
  static void _letGo(web.AudioContext context) {
    if (identical(_shared, context)) _shared = null;
    try {
      if (context.state != 'closed') context.close();
    } on Object {
      // Gone already.
    }
  }

  /// The page's sound context, woken for a sound of [length]. It goes back to
  /// sleep a moment after the last sound: a context left running is, to some
  /// phones, a page playing, and they quiet the music for it. One the phone
  /// cut off ([_cutOff]) is let go and a new one made in its place.
  static web.AudioContext _wake(Duration length) {
    var context = _shared ??= web.AudioContext();
    if (_cutOff(context)) {
      try {
        if (context.state != 'closed') context.close();
      } on Object {
        // Gone already.
      }
      context = _shared = web.AudioContext();
    }
    if (context.state != 'running') context.resume();
    _sleep?.cancel();
    final sleeping = context;
    _sleep = Timer(length + const Duration(milliseconds: 800), () {
      if (sleeping.state == 'running') sleeping.suspend();
    });
    return context;
  }

  /// The volume knob of the fanfare that is playing; disconnecting it silences
  /// the fanfare at once.
  web.GainNode? _master;
  web.HTMLAudioElement? _clip;
  Timer? _stopTimer;
  Timer? _fadeTimer;

  bool get isMuted => _muted;

  /// Whether the sound is off (the 🔊 button), read where no [SoundService]
  /// is at hand.
  static bool get mutedNow {
    try {
      return web.window.localStorage.getItem(_storageKey) == 'off';
    } on Object {
      return false;
    }
  }

  void toggleMuted() {
    _muted = !_muted;
    try {
      web.window.localStorage.setItem(_storageKey, _muted ? 'off' : 'on');
    } on Object {
      // Preference just won't persist.
    }
    if (_muted) stop();
  }

  Future<void> playOptimal() async {
    if (_muted) return;
    // Never start a second one while one is still playing.
    if (_busyUntil != null && DateTime.now().isBefore(_busyUntil!)) return;
    _busyUntil = DateTime.now().add(duration);
    stop();
    try {
      final clip = web.HTMLAudioElement()
        ..src = clipPath
        ..volume = 0.85;
      _clip = clip;
      await clip.play().toDart;
      _stopTimer = Timer(duration - _fade, () => _fadeOut(clip));
    } on Object {
      _clip = null;
      _fanfare();
    }
  }

  void stop() {
    _stopTimer?.cancel();
    _fadeTimer?.cancel();
    final clip = _clip;
    if (clip != null) {
      clip.pause();
      clip.currentTime = 0;
      _clip = null;
    }
    // Cut the synthesized fanfare short too (muting, or leaving the result).
    final master = _master;
    if (master != null) {
      _master = null;
      master.disconnect();
      _busyUntil = null;
    }
  }

  void _fadeOut(web.HTMLAudioElement clip) {
    const steps = 10;
    var step = 0;
    final start = clip.volume;
    _fadeTimer = Timer.periodic(_fade ~/ steps, (timer) {
      step++;
      clip.volume = (start * (1 - step / steps)).clamp(0.0, 1.0);
      if (step >= steps) {
        timer.cancel();
        clip.pause();
        clip.currentTime = 0;
        if (identical(_clip, clip)) _clip = null;
      }
    });
  }

  /// Original rising fanfare, played once: four quick notes up, then a held
  /// major chord that fades out at the 4 second mark.
  void _fanfare() {
    try {
      final ctx = _wake(duration);
      final master = ctx.createGain();
      master.connect(ctx.destination);
      _master = master;
      final now = ctx.currentTime;
      final total = duration.inMilliseconds / 1000;

      void note(double hz, double start, double length, {double volume = 0.16}) {
        final osc = ctx.createOscillator()
          ..type = 'triangle'
          ..frequency.value = hz;
        final gain = ctx.createGain();
        final t0 = now + start;
        gain.gain.setValueAtTime(0, t0);
        gain.gain.linearRampToValueAtTime(volume, t0 + 0.04);
        gain.gain.exponentialRampToValueAtTime(0.0001, t0 + length);
        osc.connect(gain);
        gain.connect(master);
        osc.start(t0);
        osc.stop(t0 + length + 0.05);
      }

      // C major arpeggio up, then triumphant chord.
      const arpeggio = [261.63, 329.63, 392.0, 523.25];
      for (var i = 0; i < arpeggio.length; i++) {
        note(arpeggio[i], i * 0.22, 0.5);
      }
      const chord = [261.63, 329.63, 392.0, 523.25, 659.25];
      for (final hz in chord) {
        note(hz, 1.0, total - 1.0, volume: 0.09);
      }
      // One phrase only: no repeated melody, so it is heard exactly once.
      Timer(duration + const Duration(milliseconds: 300), () {
        if (identical(_master, master)) {
          _master = null;
          master.disconnect();
        }
      });
    } on Object {
      // No audio support: silently skip, the game still works.
    }
  }
}

/// The "boing" of a +1 felga (`web/audio/felga-boing.mp3`): played on every
/// +1, a quick second one starting it over; nothing while the sound is off.
/// Played on the page's sound context (as every sound of Dartle), which
/// plays over music without quieting it; only before the first tap, on an
/// audio element.
web.HTMLAudioElement? _boing;

void playFelgaBoing() {
  if (SoundService.mutedNow) return;
  if (SoundService._shared != null) return _boingOnContext();
  try {
    final clip = _boing ??= web.HTMLAudioElement()
      ..src = felgaBoingPath
      ..preload = 'auto';
    clip
      ..pause()
      ..currentTime = 0;
    unawaited(clip.play().toDart.then((_) {}, onError: (Object _) {}));
  } on Object {
    // No sound: the +1 still counts.
  }
}

const String felgaBoingPath = 'audio/felga-boing.mp3';

/// How loud the boing is played: the clip's own level, 20% up (the user,
/// 2026-12-08). Before the first tap (an audio element, which cannot go
/// over its own level) it is as it is.
const double felgaBoingGain = 1.2;

/// The boing for a +1 pressed on another phone. No tap here starts it, and an
/// iPhone lets sound start without a tap only from the page's sound context
/// that the first tap woke (see [SoundService]), so it plays there; without
/// that context, the usual way.
void playFelgaBoingFromAfar() {
  if (SoundService.mutedNow) return;
  if (SoundService._shared == null) return playFelgaBoing();
  _boingOnContext();
}

/// The boing playing now on the sound context: a new one stops it.
web.AudioBufferSourceNode? _boingNow;

void _boingOnContext() {
  final context = SoundService._wake(const Duration(seconds: 2));
  unawaited(() async {
    try {
      final sound = await (_boingSound ??= _readBoing(context));
      SoundService._wake(Duration(milliseconds: (sound.duration * 1000).round()));
      try {
        _boingNow?.stop();
      } on Object {
        // Already over.
      }
      // 20% louder than the clip itself (2026-12-08); its loudest is far
      // under full, so it never clips.
      final louder = context.createGain()..connect(context.destination);
      louder.gain.value = felgaBoingGain;
      _boingNow = context.createBufferSource()
        ..buffer = sound
        ..connect(louder)
        ..start();
    } on Object {
      _boingSound = null; // tried again with the next one
    }
  }());
}

Future<web.AudioBuffer> _readBoing(web.AudioContext context) async {
  final response = await web.window.fetch(felgaBoingPath.toJS).toDart;
  final bytes = await response.arrayBuffer().toDart;
  return context.decodeAudioData(bytes).toDart;
}

/// Read once, at the first tap, so the first +1 is not late.
void _warmBoing() {
  final context = SoundService._shared;
  if (context == null || _boingSound != null) return;
  final reading = _boingSound = _readBoing(context);
  reading.then((_) {}, onError: (Object _) {
    if (identical(_boingSound, reading)) _boingSound = null;
  });
}

/// The boing, read once for [_boingOnContext].
Future<web.AudioBuffer>? _boingSound;

/// How loud Countdown's sounds are against the levels in [_baseTonesOf]:
/// 10% up (the user, 2026-12-08). Practice's cheer stays as it was.
const double countdownLouder = 1.1;

/// The tones of each Countdown signal: (pitch in Hz, start, length in
/// seconds, volume 0 to 1). Tones at the same time sound together.
List<(double, double, double, double)> _tonesOf(CountdownSignal signal) => [
      for (final (hz, start, length, volume) in _baseTonesOf(signal))
        (hz, start, length, signal == CountdownSignal.cheer ? volume : volume * countdownLouder),
    ];

List<(double, double, double, double)> _baseTonesOf(CountdownSignal signal) {
  // [count] short beeps of [hz], one each [every] seconds.
  List<(double, double, double, double)> run(double hz, int count, double every, double length) =>
      [for (var i = 0; i < count; i++) (hz, i * every, length, 0.3)];
  return switch (signal) {
    // Half the time gone: "ding-dong", down.
    CountdownSignal.half => [(988, 0, 0.18, 0.3), (740, 0.22, 0.26, 0.3)],
    // A minute left: two short and one longer, up.
    CountdownSignal.minute => [(784, 0, 0.1, 0.3), (784, 0.15, 0.1, 0.3), (1047, 0.3, 0.22, 0.3)],
    CountdownSignal.warn => [(660, 0, 0.14, 0.3), (990, 0.18, 0.2, 0.3)],
    // The last 5 seconds: each second a little faster and higher.
    CountdownSignal.five => run(784, 2, 0.16, 0.08),
    CountdownSignal.four => run(880, 2, 0.16, 0.08),
    CountdownSignal.three => run(988, 3, 0.12, 0.07),
    CountdownSignal.two => run(1047, 4, 0.1, 0.06),
    CountdownSignal.one => run(1175, 6, 0.08, 0.05),
    // The end: up C, E, G, then C and E together - "ta-da".
    CountdownSignal.end => [
        (523, 0, 0.11, 0.3),
        (659, 0.12, 0.11, 0.3),
        (784, 0.24, 0.11, 0.3),
        (1047, 0.36, 0.5, 0.22),
        (1319, 0.36, 0.5, 0.18),
      ],
    // A new segment: three quick notes up.
    CountdownSignal.start => [(659, 0, 0.08, 0.28), (880, 0.1, 0.08, 0.28), (1319, 0.2, 0.16, 0.28)],
    // A hit: a short blip; undone, a lower one.
    CountdownSignal.hit => [(1245, 0, 0.05, 0.2)],
    CountdownSignal.undo => [(523, 0, 0.06, 0.18)],
    // The third quick hit (all three darts hit): the blip, then a happy
    // flourish up - C, E, G - and a bright C and G together, held.
    CountdownSignal.allThree => [
        (1245, 0, 0.05, 0.2),
        (1047, 0.1, 0.07, 0.24),
        (1319, 0.18, 0.07, 0.24),
        (1568, 0.26, 0.07, 0.24),
        (2093, 0.34, 0.4, 0.2),
        (1568, 0.34, 0.4, 0.14),
      ],
    // A checkout in Practice: two bright chords, up - "ding-ding!".
    CountdownSignal.cheer => [(1047, 0, 0.09, 0.22), (1319, 0, 0.09, 0.16), (1319, 0.11, 0.3, 0.22), (1568, 0.11, 0.3, 0.18)],
  };
}

/// How long [signal] sounds, in seconds.
double _lengthOf(CountdownSignal signal) => _tonesOf(signal).map((t) => t.$2 + t.$3).reduce(max);

/// Once the page's sound context failed to wake for a signal, the signals of
/// this visit are played as clips straight away.
///
/// On Android they are clips from the start: there the sound context may
/// stay silent while it says it plays (the first round of a visit, or a
/// video playing beside), and a clip that short (under 5 seconds) only
/// lowers a video a moment - never stops it.
bool _signalsAsClips = _onAndroid();

bool _onAndroid() {
  try {
    return web.window.navigator.userAgent.contains('Android');
  } on Object {
    return false;
  }
}

/// The Countdown clips made ready when Countdown opens
/// or a round starts, so the first beep is not late.
///
/// Called from a tap (Countdown opened, Start pressed), each clip is also
/// played once there, muted, and stopped at once: a phone lets a clip be
/// played later without a tap - by the clock: the start after "Start in",
/// half time, a minute left, the end - only once a tap has played it
/// (2026-12-11: the user heard none of those). The sound context is
/// woken by the same tap.
void prepareCountdownSounds() {
  if (!_signalsAsClips) {
    if (!SoundService.mutedNow) SoundService._wake(const Duration(milliseconds: 200));
    return;
  }
  for (final signal in CountdownSignal.values) {
    try {
      _unlock(signal, _signalPlayer(signal));
    } on Object {
      return; // No audio here: the clock still shows the time.
    }
  }
}

/// The clips a tap has played (muted) already, and those being played so now.
final Set<CountdownSignal> _unlocked = {}, _unlocking = {};

/// The clips asked for while they were being played muted: heard at once
/// when that is over.
final Set<CountdownSignal> _wanted = {};

void _unlock(CountdownSignal signal, web.HTMLAudioElement player) {
  if (_unlocked.contains(signal) || _unlocking.contains(signal) || !player.paused) return;
  _unlocking.add(signal);
  player.muted = true;
  void done(bool ok) {
    _unlocking.remove(signal);
    if (ok) _unlocked.add(signal);
    player
      ..pause()
      ..currentTime = 0
      ..muted = false;
    if (_wanted.remove(signal)) _playSignalClip(signal);
  }

  try {
    player.play().toDart.then((_) => done(true), onError: (Object _) => done(false));
  } on Object {
    done(false);
  }
}

/// The sounds of Countdown, made on the page's sound context (the first tap
/// woke it): two quick notes up at 10 seconds left, a rhythm faster and
/// higher through the last 5, a happy "the end" at 0, a happy start for a
/// new segment and a blip for each hit ([_tonesOf]). Nothing while the
/// sound is off.
///
/// A phone may leave the context unable to wake - Chrome on Android, once
/// another app (a video) took the sound, even with the video stopped - and
/// then not a beep is heard. So a context still not playing a moment
/// later is let go, and the signal is played as a short clip
/// ([countdownSignalWav]) instead, as a video or music is played.
void playCountdownSignal(CountdownSignal signal) {
  if (SoundService.mutedNow) return;
  if (_signalsAsClips) return _playSignalClip(signal);
  try {
    final context = SoundService._wake(Duration(milliseconds: (_lengthOf(signal) * 1000).round()));
    final now = context.currentTime;
    for (final (hz, start, length, volume) in _tonesOf(signal)) {
      final osc = context.createOscillator()
        ..type = 'sine'
        ..frequency.value = hz;
      final gain = context.createGain();
      final t0 = now + start;
      gain.gain.setValueAtTime(0, t0);
      gain.gain.linearRampToValueAtTime(volume, t0 + 0.01);
      gain.gain.setValueAtTime(volume, t0 + length - 0.03);
      gain.gain.linearRampToValueAtTime(0, t0 + length);
      osc.connect(gain);
      gain.connect(context.destination);
      osc.start(t0);
      osc.stop(t0 + length + 0.02);
    }
    Timer(const Duration(milliseconds: 300), () {
      if (context.state == 'running') return;
      // Stuck: let go (its beeps go with it, never heard late) and play the
      // clip.
      SoundService._letGo(context);
      _signalsAsClips = true;
      _playSignalClip(signal);
    });
  } on Object {
    _playSignalClip(signal);
  }
}

/// One player for each signal, read once and played again from its start.
final Map<CountdownSignal, web.HTMLAudioElement> _signalPlayers = {};

web.HTMLAudioElement _signalPlayer(CountdownSignal signal) => _signalPlayers[signal] ??= web.HTMLAudioElement()
  ..preload = 'auto'
  ..src = web.URL.createObjectURL(
      web.Blob([countdownSignalWav(signal).toJS].toJS, web.BlobPropertyBag(type: 'audio/wav')));

void _playSignalClip(CountdownSignal signal) {
  // Being played muted by a tap just now: heard as soon as that is over.
  if (_unlocking.contains(signal)) {
    _wanted.add(signal);
    return;
  }
  try {
    final player = _signalPlayer(signal);
    // Still sounding (two hits close together): from the start again.
    if (!player.paused) player.currentTime = 0;
    player.play().toDart.then((_) {}, onError: (Object _) {});
  } on Object {
    // No sound: the clock still shows the time.
  }
}

/// [signal]'s tones as a WAV file (16-bit, mono, 22 050 Hz), the same
/// beeps the sound context makes.
Uint8List countdownSignalWav(CountdownSignal signal) {
  const rate = 22050;
  final tones = _tonesOf(signal);
  final seconds = _lengthOf(signal) + 0.02;
  final samples = (seconds * rate).ceil();
  final data = ByteData(44 + samples * 2);
  void text(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      data.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  data.setUint32(4, 36 + samples * 2, Endian.little);
  text(8, 'WAVE');
  text(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little); // PCM
  data.setUint16(22, 1, Endian.little); // mono
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, samples * 2, Endian.little);
  for (var i = 0; i < samples; i++) {
    final t = i / rate;
    var value = 0.0;
    for (final (hz, start, length, volume) in tones) {
      final at = t - start;
      if (at < 0 || at > length) continue;
      // Up in 10 ms, down in the last 30 ms, as on the sound context.
      final level = at < 0.01 ? at / 0.01 : (at > length - 0.03 ? (length - at) / 0.03 : 1.0);
      value += sin(2 * pi * hz * at) * volume * level;
    }
    data.setInt16(44 + i * 2, (value.clamp(-1.0, 1.0) * 32767).round(), Endian.little);
  }
  return data.buffer.asUint8List();
}

/// Practice: a number checked out - a short happy "ding-ding!" (as the
/// Countdown signals are played: a clip on Android).
void playCheckoutCheer() => playCountdownSignal(CountdownSignal.cheer);
