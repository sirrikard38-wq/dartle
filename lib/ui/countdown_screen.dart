import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:math';

import 'package:web/web.dart' as web;

import '../dartle.dart';
import 'dom.dart';
import 'sound.dart';
import 'view_context.dart';
import 'wheel.dart';

/// Countdown: a segment to aim at, a clock counting down the time set, and
/// "Hit" pressed for each dart in it (a blip each). At 10 seconds left a
/// signal, then a rhythm through the last 5, faster and higher; at 0 a happy
/// "the end", the round goes in the player's archive and its numbers show
/// for 5 seconds (counted down under them); then, with a happy start, the
/// same time again with another segment, of the kinds picked (S, D, T). At
/// the foot: "Restart" (or "Redo"), "New time" and "New segment".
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
  _editing = null;
  _chosen = null;
  _loadSettings();
  _fillDrafts();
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
      final read = {
        for (final kind in CountdownKind.values)
          if (k.contains(kind.name)) kind
      };
      if (read.isNotEmpty) kinds = read;
    }
  } on Object {
    // Nothing kept yet.
  }
  _secondsSet ??= seconds;
  _kindsSet ??= kinds;
}

void _saveSettings() => _write(
    countdownSettingsKey,
    jsonEncode({
      't': _secondsSet,
      'k': [
        for (final k in CountdownKind.values)
          if (_kindsSet!.contains(k)) k.name
      ].join()
    }));

CountdownArchive _archive() => CountdownArchive.fromJson(_read(countdownArchiveKey));

String get _player => _ctx?.game.playerName ?? '';

web.HTMLElement buildCountdownScreen(ViewContext ctx) {
  _ctx = ctx;
  _loadSettings();
  if (_draftKinds.isEmpty) _fillDrafts();
  final body = _editing != null
      ? _setup(ctx)
      : switch (_step) {
          _Step.setup => _setup(ctx),
          _Step.running => [_running()],
          _Step.rest => [_rest()],
        };
  return el('main', cls: 'screen countdown', children: [
    el('div', cls: 'play-area', children: body),
  ]);
}

// ----------------------------------------------------------------- setup

/// What the setup shows until Start: the time on the wheels, the kinds and
/// the segment typed. Start makes them the round's; Back leaves them unused.
int _draftSeconds = 600;
Set<CountdownKind> _draftKinds = {};
String _draftTyped = '';

/// The segment typed under "Input": the next round starts on it (only
/// that one; the rounds after it come at random).
CountdownTarget? _chosen;

/// "New time" or "New segment" pressed in a round (or its break): which of
/// them is open over it. The round goes on behind it all the while - its
/// clock running, its signals heard, its end kept - and Back (on the page,
/// the Back dart, or the phone's own back) shows it again as it is now.
enum _Edit { time, segment }

_Edit? _editing;

/// Open over a round: the phone's back goes to the round, not the menu.
bool get countdownEditing => _editing != null;

void _fillDrafts() {
  _draftSeconds = _secondsSet!;
  _draftKinds = {..._kindsSet!};
  _draftTyped = _chosen?.label ?? '';
}

void _edit({required bool time}) {
  _fillDrafts();
  _editing = time ? _Edit.time : _Edit.segment;
  _askTime = time;
  _askKinds = !time;
  _ctx?.rerender();
}

/// Back to the round (or its break) as it is now.
void countdownBack() {
  if (_editing == null) return;
  _editing = null;
  _ctx?.rerender();
}

/// Redrawn - unless "New time" or "New segment" is open over the round.
void _redraw() {
  if (_editing == null) _ctx?.rerender();
}

/// Start: what was picked becomes the round's. A segment typed that is no
/// segment starts nothing: its line says so.
void _confirm(void Function()? bad) {
  if (_askKinds) {
    final text = _draftTyped.trim();
    final target = CountdownTarget.typed(text);
    if (text.isNotEmpty && target == null) return bad?.call();
    _chosen = target;
  }
  _secondsSet = _draftSeconds;
  _kindsSet = {..._draftKinds};
  // "New time" keeps the segment; anything else gives a new one.
  final newTarget = _editing != _Edit.time;
  _editing = null;
  _start(newTarget: newTarget);
}

/// One block in the middle of the page: the time, the segments, "Input",
/// Start (and Back under it when a round waits) and, on a fresh visit, the
/// player's last rounds - each part half a centimetre from the next.
List<web.Node> _setup(ViewContext ctx) {
  final first = _editing == null;
  final input = _askKinds ? _input() : null;
  return [
    el('div', cls: 'cd-page cd-setup', children: [
      el('div', cls: 'cd-centre', children: [
        if (_askTime) ...[
          el('p', cls: 'label', text: tr('Time')),
          _timeWheels(),
        ],
        if (_askKinds) ...[
          el('p', cls: 'label', text: tr('Segments')),
          _kindPicker(),
          el('p', cls: 'hint cd-kind-note', text: tr('25 counts as a single and the Bull as a double.')),
          el('p', cls: 'label', text: tr('Input')),
          input!.view,
        ],
        el('div', cls: 'cd-foot', children: [
          button(tr('Start'), cls: 'cta', focusKey: 'cd-start', onPressed: (_) => _confirm(input?.bad)),
          if (_editing != null) button(tr('Back'), cls: 'cd-link', focusKey: 'cd-back', onPressed: (_) => countdownBack()),
        ]),
        if (first) ..._archivePart(),
      ]),
    ]),
  ];
}

/// Two wheels, the minutes (0 to 99) and the seconds (in fives). Under 15
/// seconds in all, the seconds wheel turns itself to 15.
web.HTMLElement _timeWheels() {
  String two(int n) => n.toString().padLeft(2, '0');
  void Function()? picked;
  final minutes = scrollWheel([for (var m = 0; m <= 99; m++) two(m)], _draftSeconds ~/ 60, tr('Minutes'),
      onPick: (_) => picked?.call());
  final seconds = scrollWheel([for (var s = 0; s < 60; s += 5) two(s)], _draftSeconds % 60 ~/ 5, tr('Seconds'),
      onPick: (_) => picked?.call());
  picked = () {
    var total = minutes.index() * 60 + seconds.index() * 5;
    if (total < CountdownClock.shortest) {
      total = CountdownClock.shortest;
      seconds.turnTo(CountdownClock.shortest ~/ 5);
    }
    _draftSeconds = total;
  };
  // Turned to the time once they are on the page.
  scheduleMicrotask(() {
    minutes.show();
    seconds.show();
  });
  web.HTMLElement unit(web.HTMLElement wheel, String name) =>
      el('div', cls: 'cd-wheel', children: [wheel, el('span', cls: 'cd-wheel-unit', text: name)]);
  return el('div', cls: 'time-wheels cd-wheels', children: [
    unit(minutes.view, 'min'),
    unit(el('span', cls: 'time-wheels-colon', text: ':'), ''),
    unit(seconds.view, 's'),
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
  return el('div', cls: 'cd-kinds${CountdownTarget.typed(_draftTyped) != null ? ' unused' : ''}', children: [
    for (final kind in CountdownKind.values)
      () {
        late final web.HTMLButtonElement chip;
        chip = button(names[kind]!.$1,
            cls: 'chip cd-kind${_draftKinds.contains(kind) ? ' selected' : ''}',
            ariaLabel: names[kind]!.$2,
            focusKey: 'cd-kind-${kind.name}',
            attrs: {'aria-pressed': '${_draftKinds.contains(kind)}'}, onPressed: (_) {
          final on = _draftKinds.contains(kind);
          if (on && _draftKinds.length == 1) return; // never none
          on ? _draftKinds.remove(kind) : _draftKinds.add(kind);
          chip.classList.toggle('selected', !on);
          chip.setAttribute('aria-pressed', '${!on}');
        });
        return chip;
      }(),
  ]);
}

/// "Input": a line five letters long for one segment - S, D or T and a
/// number ("S17", "D1", "T20"), or "Bull" - for the first round to be on.
/// Left empty, the segments come at random. Something else, and Start
/// only turns the line and its note to the warning colour.
({web.HTMLElement view, void Function() bad}) _input() {
  final box = el('input', cls: 'cd-input', attrs: {
    'type': 'text',
    'value': _draftTyped,
    'maxlength': '5',
    'autocomplete': 'off',
    'autocapitalize': 'characters',
    'autocorrect': 'off',
    'spellcheck': 'false',
    'enterkeyhint': 'go',
    'aria-label': tr('Input'),
  }) as web.HTMLInputElement;
  final note = el('p', cls: 'hint cd-input-note', text: tr('For example S17, D1, T20 or Bull'));
  final view = el('div', cls: 'cd-input-wrap', children: [box, note]);
  void bad() {
    view.classList.add('bad');
    box.focus();
  }

  box.onInput.listen((_) {
    _draftTyped = box.value;
    view.classList.remove('bad');
    web.document.querySelector('.cd-kinds')?.classList.toggle('unused', CountdownTarget.typed(box.value) != null);
  });
  // Written as it is called once the finger leaves it ("s17" is S17).
  box.onBlur.listen((_) {
    final target = CountdownTarget.typed(box.value);
    if (target != null && box.value != target.label) box.value = _draftTyped = target.label;
  });
  box.onKeyDown.listen((event) {
    if (event.key != 'Enter') return;
    event.preventDefault();
    _confirm(bad);
  });
  return (view: view, bad: bad);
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
              cls: 'cd-archive-best', text: identical(archive.bestOf(_player, round.label), round) ? tr('best') : ''),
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
  return trn(
      best.hits, 'Best: {n} time in {time}', 'Best: {n} times in {time}', {'time': CountdownClock.span(best.seconds)});
}

// ----------------------------------------------------------------- a round

/// A round from the start, with its happy start sound: the segment typed
/// under "Input" first (only
/// that once - the rounds after it at random), else a new one at random
/// when [newTarget], else the same one again (New time, Restart, Redo).
void _start({required bool newTarget}) {
  _saveSettings();
  if (_chosen case final chosen?) {
    _target = chosen;
    _chosen = null;
  } else if (newTarget || _target == null) {
    _target = CountdownTarget.random(_random, not: _target, kinds: _kindsSet!);
  }
  _hits = 0;
  playCountdownSignal(CountdownSignal.start);
  _endsAt = DateTime.now().add(Duration(seconds: _secondsSet!));
  _left = _secondsSet!.toDouble();
  _step = _Step.running;
  _askTime = _askKinds = false;
  _ticker ??= Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  _redraw();
}

const double _ringRadius = 66;

/// The time is a dart round the segment: its flight at the top, its shaft
/// the time left (clockwise), its tip at the end of the shaft. With all the
/// time the tip is at [_tipMost] degrees, short of the flight; at 0 at
/// [_tipLeast], just past it.
const double _tipLeast = 20, _tipMost = 338;

double _tipAngle(double left) => _tipLeast + (_tipMost - _tipLeast) * (left / _secondsSet!).clamp(0.0, 1.0);

/// The shaft: as long as the arc from the top to the tip.
String _shaftDash(double angle) => '${(angle * pi / 180 * _ringRadius).toStringAsFixed(2)} 999';

String _tipTurn(double angle) => 'rotate(${angle.toStringAsFixed(2)}deg)';

web.HTMLElement _running() {
  final target = _target!;
  final count = el('span', cls: 'cd-hits', text: '$_hits');
  void setHits(int to) {
    _hits = to;
    count.textContent = '$_hits';
  }

  return el('div', cls: 'cd-page', children: [
    el('div', cls: 'cd-centre', children: [
      el('div', cls: 'cd-stage', children: [
        svg('svg', cls: 'cd-ring', attrs: {
          'viewBox': '-75 -75 150 150',
          'role': 'img',
          'aria-label': tr('Aim at {segment}', {'segment': target.label}),
        }, children: [
          svg('circle', cls: 'cd-ring-back', attrs: {'r': '$_ringRadius'}),
          // The shaft, from the top round to the tip.
          svg('circle', cls: 'cd-ring-time', attrs: {
            'r': '$_ringRadius',
            'transform': 'rotate(-90)',
            'stroke-dasharray': _shaftDash(_tipAngle(_left)),
          }),
          // The flight, at the top: two thin points behind, as on an arrow -
          // a very plain feather, narrower than the tip.
          svg('path', cls: 'cd-dart-flight', attrs: {
            'd': 'M -6.5 -4.5 L -2.5 0 L -6.5 4.5 M -0.5 -4.5 L 3.5 0 L -0.5 4.5',
            'transform': 'rotate(6) translate(0 -$_ringRadius)',
          }),
          // The tip: a plain point - an A with no bar - at the end of the shaft.
          svg('g', cls: 'cd-dart-tip', attrs: {
            'style': 'transform: ${_tipTurn(_tipAngle(_left))}'
          }, children: [
            svg('path', attrs: {'d': 'M -5 -6.5 L 4 0 L -5 6.5', 'transform': 'translate(0 -$_ringRadius)'}),
          ]),
          svg('text', cls: 'cd-ring-target', text: target.label, attrs: {'x': '0', 'y': '8', 'text-anchor': 'middle'}),
          svg('text',
              cls: 'cd-ring-clock',
              text: CountdownClock.face(_left),
              attrs: {'x': '0', 'y': '34', 'text-anchor': 'middle'}),
        ]),
      ]),
      el('div', cls: 'cd-middle', children: [
        el('div', cls: 'cd-hit-row', children: [
          button('', cls: 'cd-hit', focusKey: 'cd-hit', onPressed: (_) {
            playCountdownSignal(CountdownSignal.hit);
            setHits(_hits + 1);
          })
            ..append(el('span', text: tr('Hit')))
            ..append(el('span', cls: 'cd-dot', text: '·', attrs: {'aria-hidden': 'true'}))
            ..append(count),
          button('', cls: 'cd-undo', focusKey: 'cd-undo', ariaLabel: tr('Undo a hit'), onPressed: (_) {
            if (_hits == 0) return;
            playCountdownSignal(CountdownSignal.undo);
            setHits(_hits - 1);
          })
            ..append(svg('svg', attrs: {
              'viewBox': '0 0 24 24',
              'aria-hidden': 'true'
            }, children: [
              svg('path', attrs: {'d': 'M9 14 L4 9 L9 4 M4 9 H15 A5 5 0 0 1 15 19 H11'}),
            ])),
        ]),
      ]),
      el('p', cls: 'cd-best', text: _bestLine(target.label)),
      // The round played last (any segment, any time): its hits and its
      // segment, "7 D8", big; the line kept (empty) before the first one,
      // so nothing moves.
      el('p', cls: 'cd-last', text: _lastPlayed()),
    ]),
    _links(again: _step == _Step.rest ? tr('Redo') : tr('Restart')),
  ]);
}

web.HTMLElement _rest() {
  final round = _played!;
  final rate = round.perMinute.toStringAsFixed(1);
  return el('div', cls: 'cd-page', children: [
    el('div', cls: 'cd-centre', children: [
      el('div', cls: 'cd-stage cd-results', children: [
        el('p', cls: 'label', text: tr('Time is up')),
        // The segment big, as on the ring; under it the time, then the hits.
        el('p', cls: 'cd-rest-target', text: round.label),
        el('p', cls: 'cd-rest-time', text: CountdownClock.span(round.seconds)),
        el('p', cls: 'cd-rest-hits', text: '${round.hits}'),
        el('p', cls: 'label cd-rest-label', text: tr('Hits')),
        el('p',
            cls: 'cd-rest-rate',
            text: tr('{rate} a minute', {'rate': I18n.current == Language.hr ? rate.replaceAll('.', ',') : rate})),
      ]),
      el('div', cls: 'cd-middle cd-next', children: [
        el('p', cls: 'label', text: tr('Next segment in')),
        el('p', cls: 'cd-rest-count', text: '${max(0, _left.ceil())}'),
      ]),
      el('p', cls: 'cd-best${_newBest ? ' new' : ''}', text: _newBest ? tr('New best!') : _bestLine(round.label)),
    ]),
    _links(again: _step == _Step.rest ? tr('Redo') : tr('Restart')),
  ]);
}

/// At the foot of a round and of its break: [again] - in a round "Restart"
/// (the same segment from the full time, the hits at 0, nothing kept), in
/// the break "Redo" (the round just played, kept, once more on the same
/// segment) - then a new time and a new segment. The round goes on behind
/// those two; Back shows it again.
web.HTMLElement _links({required String again}) => el('div', cls: 'cd-links', children: [
      button(again, cls: 'cd-link', focusKey: 'cd-again', onPressed: (_) => _start(newTarget: false)),
      button(tr('New time'), cls: 'cd-link', focusKey: 'cd-new-time', onPressed: (_) => _edit(time: true)),
      button(tr('New segment'), cls: 'cd-link', focusKey: 'cd-new-segment', onPressed: (_) => _edit(time: false)),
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
    final angle = _tipAngle(left);
    web.document.querySelector('.cd-ring-time')?.setAttribute('stroke-dasharray', _shaftDash(angle));
    (web.document.querySelector('.cd-dart-tip') as web.SVGElement?)?.style.transform = _tipTurn(angle);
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

/// Time is up: the round in the archive, and its numbers for 5 seconds.
void _finish() {
  final round = CountdownRound(label: _target!.label, hits: _hits, seconds: _secondsSet!, at: DateTime.now());
  final archive = _archive()..add(_player, round);
  _write(countdownArchiveKey, archive.toJson());
  _newBest = identical(archive.bestOf(_player, round.label), round);
  _played = round;
  _step = _Step.rest;
  _endsAt = DateTime.now().add(const Duration(seconds: CountdownClock.breakSeconds));
  _left = CountdownClock.breakSeconds.toDouble();
  _redraw();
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

/// The player's round played last, as "7 D8" (hits, segment); '' when none.
String _lastPlayed() {
  final rounds = _archive().roundsOf(_player);
  return rounds.isEmpty ? '' : '${rounds.first.hits} ${rounds.first.label}';
}
