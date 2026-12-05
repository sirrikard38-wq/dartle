import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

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
      _boingNow = context.createBufferSource()
        ..buffer = sound
        ..connect(context.destination)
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

/// The sounds of Countdown, made on the page's sound context (the first tap
/// woke it): two quick notes up at 10 seconds left, a short beep at each of
/// the last 5, and a long high one when the time is up. Nothing while the
/// sound is off.
void playCountdownSignal(CountdownSignal signal) {
  if (SoundService.mutedNow) return;
  try {
    final context = SoundService._wake(const Duration(milliseconds: 800));
    final now = context.currentTime;
    void beep(double hz, double start, double length, {double volume = 0.3}) {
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

    switch (signal) {
      case CountdownSignal.warn:
        beep(660, 0, 0.14);
        beep(990, 0.18, 0.2);
      case CountdownSignal.tick:
        beep(880, 0, 0.12);
      case CountdownSignal.end:
        beep(1320, 0, 0.7);
    }
  } on Object {
    // No sound: the clock still shows the time.
  }
}
