import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:math';

import 'package:web/web.dart' as web;

import '../dartle.dart';
import 'dom.dart';
import 'sound.dart';
import 'view_context.dart';

/// Countdown: a segment to aim at, a clock counting down the time set, and
/// "Hit" pressed for each dart in it. At 10 seconds left a signal, then a beep
/// at each of the last 5. At 0 the round goes in the player's archive and
/// its numbers show for 10 seconds (counted down under them); then the same
/// time again with another segment, of the kinds picked (S, D, T). At the
/// foot: "New time" and "New segment".
///
/// The state is kept here, out of the screen, so a redraw (the language
/// changed, say) shows the same round; leaving the page ends the round, and
/// it is not kept.

const String countdownArchiveKey = 'dartle.countdown.v1';
const String countdownSettingsKey = 'dartle.countdown-set.v1';

enum _Step { setup, running, rest }

_Step _step = _Step.setup;

/// What the setup asks: both when the page opens; one of them after "New
/// time" or "New segment".
bool _askTime = true, _askKinds = true;

int? _secondsSet;
Set<CountdownKind>? _kindsSet;
CountdownTarget? _target;
int _hits = 0;

/// When the round (or the break after it) ends, and the time it had left at
/// the last tick (for the signals).
DateTime _endsAt = DateTime(0);
double _left = 0;
Timer? _ticker;

/// The round just played, shown in the break.
CountdownRound? _played;
bool _newBest = false;
ViewContext? _ctx;
final Random _random = Random();

/// Keeps the screen on while a round runs (a phone dims in 30 seconds).
web.WakeLockSentinel? _awake;
bool _asking = false;

/// Opened from the menu: a fresh setup, the time and the kinds asked.
void countdownOpen() {
  _stop();
  _step = _Step.setup;
  _askTime = _askKinds = true;
}

String? _read(String key) {
  try {
    return web.window.localStorage.getItem(key);
  } on Object {
    return null;
  }
}

void _write(String key, String value) {
  try {
    web.window.localStorage.setItem(key, value);
  } on Object {
    // Not kept: the round still plays.
  }
}

/// The time and kinds picked last on this phone: 10 minutes and all three
/// the first time.
void _loadSettings() {
  if (_secondsSet != null && _kindsSet != null) return;
  var seconds = 600;
  var kinds = {...CountdownKind.values};
  try {
    final json = jsonDecode(_read(countdownSettingsKey) ?? '') as Map;
    final t = json['t'];
    if (t is num) seconds = t.toInt().clamp(CountdownClock.shortest, CountdownClock.longest);
    final k = json['k'];
    if (k is String) {
      final read = {for (final kind in CountdownKind.values) if (k.contains(kind.name)) kind};
      if (read.isNotEmpty) kinds = read;
    }
  } on Object {
    // Nothing kept yet.
  }
  _secondsSet ??= seconds;
  _kindsSet ??= kinds;
}

void _saveSettings() => _write(countdownSettingsKey,
    jsonEncode({'t': _secondsSet, 'k': [for (final k in CountdownKind.values) if (_kindsSet!.contains(k)) k.name].join()}));

CountdownArchive _archive() => CountdownArchive.fromJson(_read(countdownArchiveKey));

String get _player => _ctx?.game.playerName ?? '';

web.HTMLElement buildCountdownScreen(ViewContext ctx) {
  _ctx = ctx;
  _loadSettings();
  final body = switch (_step) {
    _Step.setup => _setup(ctx),
    _Step.running => _running(),
    _Step.rest => _rest(),
  };
  return el('main', cls: 'screen countdown', children: [
    el('div', cls: 'play-area', children: [body]),
  ]);
}

// ----------------------------------------------------------------- setup

web.HTMLElement _setup(ViewContext ctx) {
  final first = _askTime && _askKinds;
  return el('div', cls: 'cd-setup', children: [
    if (_askTime) ...[
      el('p', cls: 'label', text: tr('Time')),
      _timePicker(),
    ],
    if (_askKinds) ...[
      el('p', cls: 'label', text: tr('Segments')),
      _kindPicker(),
      el('p', cls: 'hint cd-kind-note', text: tr('25 counts as a single and the Bull as a double.')),
    ],
    button(tr('Start'), cls: 'cta', focusKey: 'cd-start', onPressed: (_) => _start(newTarget: _askKinds || _target == null)),
    if (first) ..._archivePart(),
  ]);
}

/// Minutes and seconds, each with a - and a + (seconds in fives). Only the
/// number changes, in its place.
web.HTMLElement _timePicker() {
  web.HTMLElement stepper({
    required String unit,
    required int Function() value,
    required int step,
    required String less,
    required String more,
  }) {
    final shown = el('span', cls: 'cd-step-value', text: value().toString().padLeft(2, '0'));
    void change(int by) {
      final minutes = _secondsSet! ~/ 60, seconds = _secondsSet! % 60;
      // The seconds go round 0 to 55 on their own, never into the minutes.
      if (step < 60 && (seconds + by < 0 || seconds + by > 59)) return;
      var next = _secondsSet! + by;
      // A minute less from 1:00 (say) is the shortest round, not nothing.
      if (step == 60 && by < 0 && minutes > 0 && next < CountdownClock.shortest) next = CountdownClock.shortest;
      if (minutes * 60 + by < 0 && step == 60 && minutes == 0) return;
      if (next < CountdownClock.shortest || next > CountdownClock.longest) return;
      _secondsSet = next;
      _saveSettings();
      final boxes = web.document.querySelectorAll('.cd-step-value');
      for (var i = 0; i < boxes.length; i++) {
        final e = boxes.item(i)! as web.HTMLElement;
        e.textContent = (e.dataset['unit'] == 'min' ? _secondsSet! ~/ 60 : _secondsSet! % 60).toString().padLeft(2, '0');
      }
    }

    shown.dataset['unit'] = unit;
    return el('div', cls: 'cd-stepper', children: [
      button('−', cls: 'cd-step', ariaLabel: less, onPressed: (_) => change(-step)),
      shown,
      el('span', cls: 'cd-step-unit', text: unit),
      button('+', cls: 'cd-step', ariaLabel: more, onPressed: (_) => change(step)),
    ]);
  }

  return el('div', cls: 'cd-time', children: [
    stepper(
        unit: 'min',
        value: () => _secondsSet! ~/ 60,
        step: 60,
        less: tr('One minute less'),
        more: tr('One minute more')),
    stepper(
        unit: 's',
        value: () => _secondsSet! % 60,
        step: 5,
        less: tr('Five seconds less'),
        more: tr('Five seconds more')),
  ]);
}

/// S, D and T: any one, two or all three. Pressed, only its colours change;
/// the last one picked stays.
web.HTMLElement _kindPicker() {
  final names = {
    CountdownKind.s: ('S', tr('Singles')),
    CountdownKind.d: ('D', tr('Doubles')),
    CountdownKind.t: ('T', tr('Trebles')),
  };
  return el('div', cls: 'cd-kinds', children: [
    for (final kind in CountdownKind.values)
      () {
        late final web.HTMLButtonElement chip;
        chip = button(names[kind]!.$1,
            cls: 'chip cd-kind${_kindsSet!.contains(kind) ? ' selected' : ''}',
            ariaLabel: names[kind]!.$2,
            focusKey: 'cd-kind-${kind.name}',
            attrs: {'aria-pressed': '${_kindsSet!.contains(kind)}'}, onPressed: (_) {
          final on = _kindsSet!.contains(kind);
          if (on && _kindsSet!.length == 1) return; // never none
          on ? _kindsSet!.remove(kind) : _kindsSet!.add(kind);
          _saveSettings();
          chip.classList.toggle('selected', !on);
          chip.setAttribute('aria-pressed', '${!on}');
        });
        return chip;
      }(),
  ]);
}

/// The player's last rounds, under the setup of a fresh visit: the
/// segment, the hits in the time, and "best" by each segment's best.
List<web.Node> _archivePart() {
  final archive = _archive();
  final rounds = archive.roundsOf(_player);
  if (rounds.isEmpty) return const [];
  String two(int n) => n.toString().padLeft(2, '0');
  return [
    el('p', cls: 'label cd-archive-title', text: tr('Your rounds')),
    el('ul', cls: 'cd-archive', children: [
      for (final round in rounds.take(20))
        el('li', cls: 'cd-archive-row', children: [
          el('span', cls: 'cd-archive-target', text: round.label),
          el('span', cls: 'cd-archive-hits', text: _timesIn(round)),
          el('span',
              cls: 'cd-archive-when',
              text: '${two(round.at.day)}.${two(round.at.month)}. ${two(round.at.hour)}:${two(round.at.minute)}'),
          el('span',
              cls: 'cd-archive-best',
              text: identical(archive.bestOf(_player, round.label), round) ? tr('best') : ''),
        ]),
    ]),
    el('p', cls: 'hint cd-archive-note', text: tr('Rounds under a minute do not count for the best.')),
  ];
}

String _timesIn(CountdownRound round) =>
    trn(round.hits, '{n} time in {time}', '{n} times in {time}', {'time': CountdownClock.span(round.seconds)});

String _bestLine(String label) {
  final best = _archive().bestOf(_player, label);
  if (best == null) return tr('Best: none yet');
  return trn(best.hits, 'Best: {n} time in {time}', 'Best: {n} times in {time}',
      {'time': CountdownClock.span(best.seconds)});
}

// ----------------------------------------------------------------- a round

void _start({required bool newTarget}) {
  _saveSettings();
  if (newTarget || _target == null) {
    _target = CountdownTarget.random(_random, not: _target, kinds: _kindsSet!);
  } else if (!_kindsSet!.contains(_target!.kind)) {
    _target = CountdownTarget.random(_random, kinds: _kindsSet!);
  }
  _hits = 0;
  _endsAt = DateTime.now().add(Duration(seconds: _secondsSet!));
  _left = _secondsSet!.toDouble();
  _step = _Step.running;
  _askTime = _askKinds = false;
  _ticker ??= Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  _ctx?.rerender();
}

const double _ringRadius = 66;
final double _ringLength = 2 * pi * _ringRadius;

double _ringOffset(double left) => _ringLength * (1 - (left / _secondsSet!).clamp(0.0, 1.0));

web.HTMLElement _running() {
  final target = _target!;
  final count = el('span', cls: 'cd-hits', text: '$_hits');
  void setHits(int to) {
    _hits = to;
    count.textContent = '$_hits';
  }

  return el('div', cls: 'cd-page', children: [
    el('div', cls: 'cd-stage', children: [
      svg('svg', cls: 'cd-ring', attrs: {
        'viewBox': '-75 -75 150 150',
        'role': 'img',
        'aria-label': tr('Aim at {segment}', {'segment': target.label}),
      }, children: [
        svg('circle', cls: 'cd-ring-back', attrs: {'r': '$_ringRadius'}),
        svg('circle', cls: 'cd-ring-time', attrs: {
          'r': '$_ringRadius',
          'transform': 'rotate(-90)',
          'stroke-dasharray': _ringLength.toStringAsFixed(2),
          'stroke-dashoffset': _ringOffset(_left).toStringAsFixed(2),
        }),
        svg('text', cls: 'cd-ring-target', text: target.label, attrs: {'x': '0', 'y': '8', 'text-anchor': 'middle'}),
        svg('text', cls: 'cd-ring-clock', text: CountdownClock.face(_left), attrs: {'x': '0', 'y': '34', 'text-anchor': 'middle'}),
      ]),
    ]),
    el('div', cls: 'cd-middle', children: [
      el('div', cls: 'cd-hit-row', children: [
        button('', cls: 'cd-hit', focusKey: 'cd-hit', onPressed: (_) => setHits(_hits + 1))
          ..append(el('span', text: tr('Hit')))
          ..append(el('span', cls: 'cd-dot', text: '·', attrs: {'aria-hidden': 'true'}))
          ..append(count),
        button('', cls: 'cd-undo', focusKey: 'cd-undo', ariaLabel: tr('Undo a hit'), onPressed: (_) {
          if (_hits > 0) setHits(_hits - 1);
        })
          ..append(svg('svg', attrs: {'viewBox': '0 0 24 24', 'aria-hidden': 'true'}, children: [
            svg('path', attrs: {'d': 'M9 14 L4 9 L9 4 M4 9 H15 A5 5 0 0 1 15 19 H11'}),
          ])),
      ]),
    ]),
    el('p', cls: 'cd-best', text: _bestLine(target.label)),
    _links(),
  ]);
}

web.HTMLElement _rest() {
  final round = _played!;
  final rate = round.perMinute.toStringAsFixed(1);
  return el('div', cls: 'cd-page', children: [
    el('div', cls: 'cd-stage cd-results', children: [
      el('p', cls: 'label', text: tr('Time is up')),
      // The segment big, as on the ring; under it the time, then the hits.
      el('p', cls: 'cd-rest-target', text: round.label),
      el('p', cls: 'cd-rest-time', text: CountdownClock.span(round.seconds)),
      el('p', cls: 'cd-rest-hits', text: '${round.hits}'),
      el('p', cls: 'label cd-rest-label', text: tr('Hits')),
      el('p', cls: 'cd-rest-rate',
          text: tr('{rate} a minute', {'rate': I18n.current == Language.hr ? rate.replaceAll('.', ',') : rate})),
    ]),
    el('div', cls: 'cd-middle cd-next', children: [
      el('p', cls: 'label', text: tr('Next segment in')),
      el('p', cls: 'cd-rest-count', text: '${max(0, _left.ceil())}'),
    ]),
    el('p', cls: 'cd-best${_newBest ? ' new' : ''}', text: _newBest ? tr('New best!') : _bestLine(round.label)),
    _links(),
  ]);
}

/// At the foot of a round and of its break: a new time, a new segment.
web.HTMLElement _links() => el('div', cls: 'cd-links', children: [
      button(tr('New time'), cls: 'cd-link', focusKey: 'cd-new-time', onPressed: (_) {
        _stop();
        _step = _Step.setup;
        _askTime = true;
        _askKinds = false;
        _ctx?.rerender();
      }),
      button(tr('New segment'), cls: 'cd-link', focusKey: 'cd-new-segment', onPressed: (_) {
        _stop();
        _step = _Step.setup;
        _askTime = false;
        _askKinds = true;
        _ctx?.rerender();
      }),
    ]);

void _tick() {
  if (web.document.querySelector('.screen.countdown') == null) {
    // Left the page: the round ends, not kept.
    countdownOpen();
    return;
  }
  _keepAwake();
  final left = _endsAt.difference(DateTime.now()).inMilliseconds / 1000;
  if (_step == _Step.running) {
    for (final signal in CountdownClock.crossed(_left, left)) {
      playCountdownSignal(signal);
    }
    _left = left;
    if (left <= 0) return _finish();
    web.document.querySelector('.cd-ring-time')?.setAttribute('stroke-dashoffset', _ringOffset(left).toStringAsFixed(2));
    final clock = web.document.querySelector('.cd-ring-clock');
    final face = CountdownClock.face(left);
    if (clock != null && clock.textContent != face) clock.textContent = face;
  } else if (_step == _Step.rest) {
    _left = left;
    if (left <= 0) return _start(newTarget: true);
    final count = web.document.querySelector('.cd-rest-count');
    final shown = '${max(0, left.ceil())}';
    if (count != null && count.textContent != shown) count.textContent = shown;
  }
}

/// Time is up: the round in the archive, and its numbers for 10 seconds.
void _finish() {
  final round = CountdownRound(label: _target!.label, hits: _hits, seconds: _secondsSet!, at: DateTime.now());
  final archive = _archive()..add(_player, round);
  _write(countdownArchiveKey, archive.toJson());
  _newBest = identical(archive.bestOf(_player, round.label), round);
  _played = round;
  _step = _Step.rest;
  _endsAt = DateTime.now().add(const Duration(seconds: CountdownClock.breakSeconds));
  _left = CountdownClock.breakSeconds.toDouble();
  _ctx?.rerender();
}

void _stop() {
  _ticker?.cancel();
  _ticker = null;
  try {
    _awake?.release();
  } on Object {
    // Already let go.
  }
  _awake = null;
}

/// Not asked again before this (a phone that refuses is asked every 5 s,
/// not every tick).
DateTime _askAgain = DateTime(0);

void _keepAwake() {
  if (_asking || (_awake != null && !_awake!.released)) return;
  if (web.document.visibilityState != 'visible' || DateTime.now().isBefore(_askAgain)) return;
  _askAgain = DateTime.now().add(const Duration(seconds: 5));
  _asking = true;
  try {
    web.window.navigator.wakeLock.request('screen').toDart.then((sentinel) {
      _awake = sentinel;
      _asking = false;
      if (_ticker == null) _stop(); // the round ended meanwhile
    }, onError: (Object _) {
      _asking = false;
      _awake = null;
    });
  } on Object {
    _asking = false;
  }
}
