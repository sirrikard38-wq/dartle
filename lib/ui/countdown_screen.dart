import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:math';

import 'package:web/web.dart' as web;

import '../dartle.dart';
import 'dart_shot.dart';
import 'dom.dart';
import 'modal.dart';
import 'sound.dart';
import 'view_context.dart';
import 'wheel.dart';

/// Countdown: a segment to aim at, a clock counting down the time set, and
/// "Hit" pressed for each dart in it (a blip each). Signals at half the
/// time, at a minute left and at 10 seconds, then a rhythm through the last
/// 5, faster and higher; at 0 a happy "the end", the round goes in the
/// player's archive and its numbers show for 5 seconds (counted down under
/// them, with all played today); then, with a happy start, the same time
/// again with another segment, of the kinds picked (S, D, T). The clock can
/// be paused. At the foot: "Time", "Segment" and "Restart".
///
/// The state is kept here, out of the screen, so a redraw (the language
/// changed, say) shows the same round. Leaving the page (the way back, the
/// menu) does not end it: the clock stands where it was, and Countdown
/// opened again shows the round as it stood - "Start in" 5 to 1, then it
/// runs on. A round being played is also kept on the phone each second, so
/// even an app shut or reloaded comes back to it (within an hour).

const String countdownArchiveKey = 'dartle.countdown.v1';
const String countdownSettingsKey = 'dartle.countdown-set.v1';

/// The round being played (its segment, hits and the time it had left),
/// kept each second until it ends.
const String countdownLiveKey = 'dartle.countdown-live.v1';

enum _Step { setup, running, rest, done }

_Step _step = _Step.setup;

/// What the setup asks: both when the page opens; one of them after "New
/// time" or "New segment".
bool _askTime = true, _askKinds = true;

int? _secondsSet;
Set<CountdownKind>? _kindsSet;
CountdownTarget? _target;
int _hits = 0;

/// The quick hits in a row (three: all three darts of a visit hit).
final HitStreak _streak = HitStreak();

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

/// Opened from the menu: a round left on (the way back, say, or the app
/// shut in it) comes back as it stood - the page then shows it with "Start
/// in" 5 to 1 ([_resume]); else a fresh setup.
void countdownOpen() {
  if (!_roundOn) _restoreLive();
  if (_roundOn) {
    _editing = null;
    prepareCountdownSounds();
    return;
  }
  countdownFresh();
}

/// A fresh setup, the time and the kinds asked (any round left is dropped).
void countdownFresh() {
  _stop();
  _dropLive();
  _step = _Step.setup;
  _askTime = _askKinds = true;
  _editing = null;
  _chosen = null;
  _loadSettings();
  _fillDrafts();
  prepareCountdownSounds();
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

/// A round on: being played, or in the break after one.
bool get _roundOn => (_step == _Step.running || _step == _Step.rest) && _target != null;

/// The round being played, kept on the phone (a break or no round: nothing).
void _keepLive() {
  if (_step != _Step.running || _target == null) return _dropLive();
  _write(
      countdownLiveKey,
      jsonEncode({
        's': _target!.label,
        'h': _hits,
        'l': double.parse(_leftNow().toStringAsFixed(1)),
        'r': _roundSeconds,
        'p': _userPaused,
        'at': DateTime.now().millisecondsSinceEpoch,
      }));
}

void _dropLive() {
  try {
    web.window.localStorage.removeItem(countdownLiveKey);
  } on Object {
    // Nothing kept.
  }
}

/// The round kept on the phone, back as it stood (the clock standing), if
/// it is under an hour old and makes sense; else it is dropped.
void _restoreLive() {
  final kept = _read(countdownLiveKey);
  if (kept == null) return;
  try {
    final json = jsonDecode(kept) as Map;
    final label = json['s'] as String;
    final target = CountdownTarget.fromLabel(label) ?? CountdownTarget.typed(label);
    final seconds = (json['r'] as num).toInt();
    final left = (json['l'] as num).toDouble();
    final hits = (json['h'] as num).toInt();
    final age = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch((json['at'] as num).toInt()));
    if (target == null ||
        age.isNegative ||
        age > const Duration(hours: 1) ||
        seconds < 1 ||
        left <= 0 ||
        left > seconds ||
        hits < 0) {
      return _dropLive();
    }
    _target = target;
    _hits = hits;
    _streak.reset();
    _roundSeconds = seconds;
    _left = left;
    _frozen = left;
    _userPaused = json['p'] == true;
    _startInUntil = null;
    _step = _Step.running;
    _askTime = _askKinds = false;
  } on Object {
    _dropLive();
  }
}

/// The page shown with no clock going: a round left on comes back as it
/// stood - "Start in" 5 to 1 over it (unless it was paused), then it runs on.
void _resume() {
  if (_step == _Step.setup) _restoreLive();
  if (!_roundOn) return;
  _editing = null;
  prepareCountdownSounds();
  _beginStartIn();
  _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
}

/// The page left (the way back, the menu): the clock stands where it was
/// and the round is kept; nothing open over it stays open.
void _leave() {
  _freeze();
  _startInUntil = null;
  _editing = null;
  _ticker?.cancel();
  _ticker = null;
  _letSleep();
  _keepLive();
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

/// The player renamed from [from] to [to]: their rounds (and bests) go with
/// them, unless [to] played here already.
void countdownRenamed(String from, String to) {
  final archive = _archive();
  if (archive.rename(from, to)) _write(countdownArchiveKey, archive.toJson());
}

String get _player => _ctx?.game.playerName ?? '';

web.HTMLElement buildCountdownScreen(ViewContext ctx) {
  _ctx = ctx;
  _loadSettings();
  if (_ticker == null) _resume();
  if (_draftKinds.isEmpty) _fillDrafts();
  final body = _editing != null
      ? _setup(ctx)
      : switch (_step) {
          _Step.setup => _setup(ctx),
          _Step.running => [_running()],
          _Step.rest => [_rest()],
          _Step.done => [_done()],
        };
  final waiting = _editing == null && _startInUntil != null;
  return el('main', cls: 'screen countdown${waiting ? ' waiting' : ''}', children: [
    el('div', cls: 'play-area', children: body),
    if (waiting) _startInView(_startInLeft()),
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

/// "Time" or "Segment" pressed in a round (or its break): which of them is
/// open over it. The clock stands meanwhile; Back (on the page, the Back
/// dart, or the phone's own back) shows the round again, "Start in" 5 to 1
/// over it, then the clock runs on.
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
  if (_startInUntil != null) return;
  _freeze();
  _fillDrafts();
  _editing = time ? _Edit.time : _Edit.segment;
  if (!time) _rolled = CountdownTarget.random(_random, not: _target, kinds: _kindsSet!);
  _askTime = time;
  _askKinds = !time;
  _ctx?.rerender();
}

/// Back to the round (or its break) as it was: "Start in", then it runs on.
void countdownBack() {
  if (_editing == null) return;
  _editing = null;
  _beginStartIn();
  _ctx?.rerender();
}

/// Redrawn - unless "New time" or "New segment" is open over the round.
void _redraw() {
  if (_editing == null) _ctx?.rerender();
}

/// Start: what was picked becomes the round's, after "Start in" 5 to 1. A
/// segment typed that is no segment starts nothing: its line says so.
///
/// A new time over a round counts from the next round for sure; asked
/// whether to drop the round now and start one with it: Yes, a new round
/// (the same segment); No, the round goes on where it stood. A new segment
/// starts a round on it. Either way "Start in" 5 to 1 first.
void _confirm(void Function()? bad) {
  if (_askKinds) {
    final text = _draftTyped.trim();
    final target = CountdownTarget.typed(text);
    if (text.isNotEmpty && target == null) return bad?.call();
    _chosen = target;
  }
  _kindsSet = {..._draftKinds};
  final editing = _editing;
  if (editing == null) {
    _secondsSet = _draftSeconds;
    return _start(newTarget: true, startIn: true); // "Start in" 5 to 1 first
  }
  if (editing == _Edit.segment) {
    _editing = null;
    _keepPlayed();
    return _start(newTarget: true, startIn: true);
  }
  final changed = _draftSeconds != _secondsSet;
  _secondsSet = _draftSeconds;
  _saveSettings();
  if (!changed) return countdownBack();
  showModal(title: tr('Time'), showTitle: false, body: [
    modalLine(tr('The new time counts from the next round. Start a new round with it now? '
        'The time played so far still counts for today.')),
    el('div', cls: 'felga-ask', children: [
      button(tr('Yes'), cls: 'cta', onPressed: (_) {
        closeModal();
        _editing = null;
        _keepPlayed();
        _start(newTarget: _step == _Step.rest, startIn: true);
      }),
      button(tr('No'), cls: 'cta secondary', onPressed: (_) {
        closeModal();
        countdownBack();
      }),
    ]),
  ]);
}

/// The time, the segments and "Input" in the very middle of the page, with
/// room between them; Start (and Back under it when a round waits) at its
/// foot.
List<web.Node> _setup(ViewContext ctx) {
  final input = _askKinds ? _input() : null;
  return [
    el('div', cls: 'cd-page cd-setup', children: [
      el('div', cls: 'cd-centre', children: [
        if (_askTime) ...[
          el('p', cls: 'label cd-label-time', text: tr('Time')),
          _timeWheels(),
        ],
        if (_editing == _Edit.segment) ..._rollPart(),
        if (_askKinds) ...[
          el('p', cls: 'label cd-label-kinds', text: tr('Segments')),
          _kindPicker(),
          el('p', cls: 'hint cd-kind-note', text: tr('25 counts as a single and the Bull as a double.')),
          el('p', cls: 'label cd-label-input', text: tr('Input')),
          input!.view,
        ],
      ]),
      el('div', cls: 'cd-foot', children: [
        button(tr('Start'), cls: 'cta', focusKey: 'cd-start', onPressed: (_) => _confirm(input?.bad)),
        // In "Time" over a round: the round again from its full time.
        if (_editing == _Edit.time)
          button(tr('Restart the round'), cls: 'cta secondary cd-restart', focusKey: 'cd-again', onPressed: (_) => _askRestart()),
        if (_editing != null) button(tr('Back'), cls: 'cd-link', focusKey: 'cd-back', onPressed: (_) => countdownBack()),
      ]),
    ]),
  ];
}

/// In "Segment" over a round: a segment drawn at random (of the kinds
/// picked under it), big at the top; under it the dart that starts a round
/// on it, and under that "Reroll", another one in its place.
CountdownTarget? _rolled;

List<web.Node> _rollPart() {
  final shown = el('p', cls: 'cd-target cd-rolled', text: _rolled!.label, attrs: {'aria-live': 'polite'});
  late final web.HTMLElement stage;
  var flying = false;
  Future<void> go() async {
    if (flying) return;
    flying = true;
    final here = _ctx?.here();
    await playDartShot(stage);
    // Gone back to the round (or left Countdown) while the dart flew: no
    // new round.
    if (!(here?.call() ?? false) || _editing != _Edit.segment) return;
    _chosen = _rolled;
    _kindsSet = {..._draftKinds};
    _editing = null;
    _keepPlayed();
    _start(newTarget: true, startIn: true);
  }

  stage = buildDartStage(
      label: tr('Confirm the segment'), focusKey: 'cd-roll-go', stageClass: 'cd-roll-dart', onPressed: go);
  return [
    shown,
    stage,
    button(tr('Reroll'), cls: 'cta secondary cd-reroll', focusKey: 'cd-reroll', onPressed: (_) {
      _rolled = CountdownTarget.random(_random, not: _rolled, kinds: _draftKinds);
      shown.textContent = _rolled!.label;
    }),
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

String _bestLine(String label) {
  final best = _archive().bestOf(_player, label);
  if (best == null) return tr('Best: none yet');
  return trn(
      best.hits, 'Best: {n} time in {time}', 'Best: {n} times in {time}', {'time': CountdownClock.span(best.seconds)});
}

// ----------------------------------------------------------------- a round

/// The round's own time: a new time set in it counts from the next round.
int _roundSeconds = 600;

/// The seconds left while the clock stands - paused, while a new time or
/// segment is picked, and through "Start in" - else null (it runs).
double? _frozen;

/// Paused with the button under the time.
bool _userPaused = false;

/// "Start in" 5, 4, 3, 2, 1 over the round, until then.
DateTime? _startInUntil;

double _leftNow() => _frozen ?? _endsAt.difference(DateTime.now()).inMilliseconds / 1000;

void _freeze() => _frozen ??= max(0.0, _endsAt.difference(DateTime.now()).inMilliseconds / 1000);

void _thaw() {
  final left = _frozen;
  if (left == null) return;
  _endsAt = DateTime.now().add(Duration(milliseconds: (left * 1000).round()));
  _frozen = null;
}

/// Back over the round from a new time or segment: "Start in" 5 to 1, the
/// clock standing; then it runs on (unless it was paused before).
void _beginStartIn() {
  if (_userPaused || _step == _Step.setup) return;
  _freeze();
  _startInUntil = DateTime.now().add(const Duration(seconds: CountdownClock.startInSeconds));
}

/// A round from the start, with its happy start sound: the segment typed
/// under "Input" first (only that once - the rounds after it at random),
/// else a new one at random when [newTarget], else the same one again (a
/// new time, Restart). With [startIn], "Start in" 5 to 1 first (the start
/// sound at its end).
void _start({required bool newTarget, bool startIn = false}) {
  _saveSettings();
  if (_chosen case final chosen?) {
    _target = chosen;
    _chosen = null;
  } else if (newTarget || _target == null) {
    _target = CountdownTarget.random(_random, not: _target, kinds: _kindsSet!);
  }
  _hits = 0;
  _streak.reset();
  _userPaused = false;
  _roundSeconds = _secondsSet!;
  _endsAt = DateTime.now().add(Duration(seconds: _roundSeconds));
  _left = _roundSeconds.toDouble();
  _frozen = null;
  _startInUntil = null;
  _step = _Step.running;
  _askTime = _askKinds = false;
  prepareCountdownSounds();
  if (startIn) {
    _beginStartIn();
  } else {
    playCountdownSignal(CountdownSignal.start);
  }
  _ticker ??= Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  _redraw();
}

const double _ringRadius = 66;

/// The time is a dart round the middle: its flight at the top, its shaft
/// the time left (clockwise), its tip at the end of the shaft. With all the
/// time the dart is whole round - the tip at [_tipMost] degrees, touching
/// the flight; the shaft (from the flight's front point, [_shaftFrom]
/// degrees: nothing between its two Vs) then shortens with the time left,
/// to nothing, and the dart fades away at the very end.
const double _shaftFrom = 9, _tipMost = 356;

double _part(double left) => (left / _roundSeconds).clamp(0.0, 1.0);

double _tipAngle(double left) => _shaftFrom + (_tipMost - _shaftFrom) * _part(left);

/// The shaft: the arc from the flight's front point to the tip (its circle
/// turned to start there).
String _shaftDash(double angle) => '${((angle - _shaftFrom) * pi / 180 * _ringRadius).toStringAsFixed(2)} 999';

String _tipTurn(double angle) => 'rotate(${angle.toStringAsFixed(2)}deg)';

/// The whole dart, fading out in the last 2.5 % of the time.
String _dartFade(double left) => (_part(left) * 40).clamp(0.0, 1.0).toStringAsFixed(2);

/// The undo of a hit: an arrow turning back.
web.Element _undoIcon() => svg('svg', attrs: {
      'viewBox': '0 0 24 24',
      'aria-hidden': 'true'
    }, children: [
      svg('path', attrs: {'d': 'M9 14 L4 9 L9 4 M4 9 H15 A5 5 0 0 1 15 19 H11'}),
    ]);

/// The clock's look: big "06:42", bigger seconds alone under a minute.
String _clockClass(double left) => left > 59 ? 'cd-clock' : 'cd-clock short';

web.HTMLElement _running() {
  final target = _target!;
  final count = el('span', cls: 'cd-hits', text: '$_hits');
  void setHits(int to) {
    _hits = to;
    count.textContent = '$_hits';
    _keepLive();
  }

  final pause = _pauseButton();
  return el('div', cls: 'cd-page', children: [
    el('div', cls: 'cd-centre', children: [
      // The segment, as big as the time, above the ring.
      el('p', cls: 'cd-target', text: target.label, attrs: {'aria-label': tr('Aim at {segment}', {'segment': target.label})}),
      _pausingDial(pause, [
        svg('svg', cls: 'cd-ring', attrs: {'viewBox': '-75 -75 150 150', 'aria-hidden': 'true'}, children: [
          svg('circle', cls: 'cd-ring-back', attrs: {'r': '$_ringRadius'}),
          svg('g', cls: 'cd-dart', attrs: {'style': 'opacity: ${_dartFade(_left)}'}, children: [
            // The shaft, from the flight's front round to the tip.
            svg('circle', cls: 'cd-ring-time', attrs: {
              'r': '$_ringRadius',
              'transform': 'rotate(${-90 + _shaftFrom})',
              'stroke-dasharray': _shaftDash(_tipAngle(_left)),
            }),
            // The flight, at the top: two thin Vs behind, as on an arrow (the
            // shaft not between them) - a plain feather, narrower than the tip.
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
          ]),
        ]),
        // In the middle: the time, big, and under it play / pause.
        el('div', cls: 'cd-dial-centre', children: [
          el('span', cls: _clockClass(_left), text: CountdownClock.face(_left)),
          pause,
        ]),
      ]),
      el('div', cls: 'cd-middle', children: [
        el('div', cls: 'cd-hit-row', children: [
          button('', cls: 'cd-hit', focusKey: 'cd-hit', onPressed: (_) {
            // The third quick hit in a row: all three darts hit - a cheer.
            playCountdownSignal(_streak.hit(DateTime.now()) ? CountdownSignal.allThree : CountdownSignal.hit);
            setHits(_hits + 1);
          })
            ..append(count)
            ..append(el('span', cls: 'cd-hit-word', text: tr('Hit'))),
          button('', cls: 'cd-undo', focusKey: 'cd-undo', ariaLabel: tr('Undo a hit'), onPressed: (_) {
            if (_hits == 0) return;
            playCountdownSignal(CountdownSignal.undo);
            _streak.reset();
            setHits(_hits - 1);
          })
            ..append(_undoIcon()),
        ]),
      ]),
      el('p', cls: 'cd-best', text: _bestLine(target.label)),
      _lastPart(),
    ]),
    _links(),
  ]);
}

/// The ring with the time: a press anywhere inside the circle is a press of
/// [pause] (the small play / pause under the time) - the round stops, or
/// runs on. Outside the circle (the dial's corners) nothing.
web.HTMLElement _pausingDial(web.HTMLButtonElement pause, List<web.Element> children) {
  final dial = el('div', cls: 'cd-dial', children: children);
  dial.onClick.listen((event) {
    final target = event.target;
    if (target != null && target.isA<web.Node>() && pause.contains(target as web.Node?)) return; // the button itself
    final box = dial.getBoundingClientRect();
    final dx = event.clientX - (box.left + box.width / 2), dy = event.clientY - (box.top + box.height / 2);
    if (dx * dx + dy * dy > (box.width / 2) * (box.width / 2)) return;
    pause.click();
  });
  return dial;
}

/// Under the time: a small "play" while the clock runs; pressed, it stops
/// and shows "II" (paused) - pressed again, the clock runs on. Only the
/// sign changes, in its place.
web.HTMLButtonElement _pauseButton() {
  const play = 'M 8 5 L 19 12 L 8 19 Z', pause = 'M 7 5 V 19 M 17 5 V 19';
  final path = svg('path', attrs: {'d': _userPaused ? pause : play});
  late final web.HTMLButtonElement pressed;
  pressed = button('',
      cls: 'cd-pause${_userPaused ? ' paused' : ''}',
      focusKey: 'cd-pause',
      ariaLabel: _userPaused ? tr('Go on') : tr('Pause'), onPressed: (_) {
    if (_startInUntil != null || _step != _Step.running) return;
    _userPaused = !_userPaused;
    if (_userPaused) {
      _freeze();
    } else {
      _thaw();
    }
    _keepLive();
    path.setAttribute('d', _userPaused ? pause : play);
    pressed.classList.toggle('paused', _userPaused);
    pressed.setAttribute('aria-label', _userPaused ? tr('Go on') : tr('Pause'));
  })
    ..append(svg('svg', attrs: {'viewBox': '0 0 24 24', 'aria-hidden': 'true'}, children: [path]));
  return pressed;
}

/// The round played last (any segment, any time): "LAST DART", under it
/// the hits and the segment side by side, each named under it. Kept, empty,
/// before the first one, so nothing moves.
web.HTMLElement _lastPart() {
  final rounds = _archive().roundsOf(_player);
  final last = rounds.isEmpty ? null : rounds.first;
  web.HTMLElement part(String value, String name) => el('div', cls: 'cd-last-part', children: [
        el('span', cls: 'cd-last-value', text: value),
        el('span', cls: 'cd-last-name', text: name),
      ]);
  return el('div', cls: 'cd-last${last == null ? ' none' : ''}', children: [
    el('p', cls: 'label cd-last-title', text: tr('Last')),
    el('div', cls: 'cd-last-row', children: [
      part('${last?.hits ?? 0}', tr('Hit')),
      part(last?.label ?? '-', tr('Segment')),
    ]),
  ]);
}

web.HTMLElement _rest() {
  final round = _played!;
  final today = _archive().secondsOn(_player, DateTime.now());
  String rateLine(CountdownRound r) {
    final rate = r.perMinute.toStringAsFixed(1);
    return tr('{rate} a minute', {'rate': I18n.current == Language.hr ? rate.replaceAll('.', ',') : rate});
  }

  final hitsShown = el('span', cls: 'cd-hits', text: '${round.hits}');
  final rateShown = el('p', cls: 'cd-rest-rate', text: rateLine(round));
  final bestShown = el('p', cls: 'cd-best${_newBest ? ' new' : ''}', text: _newBest ? tr('New best!') : _bestLine(round.label));
  // A hit thrown in the last seconds and not pressed in time: added (or
  // taken away again) to the round kept, its numbers and its best with it.
  void setHits(int to) {
    final old = _played!;
    final now = old.withHits(to);
    final archive = _archive();
    if (!archive.replace(_player, old, now)) return;
    _write(countdownArchiveKey, archive.toJson());
    _played = now;
    _newBest = identical(archive.bestOf(_player, now.label), now);
    hitsShown.textContent = '$to';
    rateShown.textContent = rateLine(now);
    bestShown
      ..className = 'cd-best${_newBest ? ' new' : ''}'
      ..textContent = _newBest ? tr('New best!') : _bestLine(now.label);
  }

  return el('div', cls: 'cd-page', children: [
    el('div', cls: 'cd-centre', children: [
      el('div', cls: 'cd-stage cd-results', children: [
        el('p', cls: 'label', text: tr('Time is up')),
        // The segment big, as on the ring; under it the time, then the hits:
        // the Hit square of a round, smaller, the undo beside it - a hit
        // thrown in the last seconds is still added.
        el('p', cls: 'cd-rest-target', text: round.label),
        el('p', cls: 'cd-rest-time', text: CountdownClock.span(round.seconds)),
        el('div', cls: 'cd-hit-row cd-rest-add', children: [
          button('', cls: 'cd-hit cd-hit-small', focusKey: 'cd-add-hit', ariaLabel: tr('Add a hit'), onPressed: (_) {
            playCountdownSignal(CountdownSignal.hit);
            setHits(_played!.hits + 1);
          })
            ..append(hitsShown)
            ..append(el('span', cls: 'cd-hit-word', text: tr('Hit'))),
          button('', cls: 'cd-undo', focusKey: 'cd-rest-undo', ariaLabel: tr('Undo a hit'), onPressed: (_) {
            if (_played!.hits == 0) return;
            playCountdownSignal(CountdownSignal.undo);
            setHits(_played!.hits - 1);
          })
            ..append(_undoIcon()),
        ]),
        rateShown,
        // All played today (a new day starts at 0).
        el('p', cls: 'cd-today', text: tr('Played today: {time}', {'time': CountdownClock.span(today)})),
      ]),
      el('div', cls: 'cd-middle cd-next', children: [
        el('p', cls: 'label', text: tr('Next segment in')),
        el('p', cls: 'cd-rest-count', text: '${max(0, _left.ceil())}'),
      ]),
      bestShown,
    ]),
    _links(),
  ]);
}

/// At the foot of a round and of its break, three small buttons: a new
/// time (with "Restart the round" at its foot) and a new segment (the clock
/// stands while they are open; back, "Start in" 5 to 1, then it runs on) -
/// and "End", asked first: the training over, today's summary.
web.HTMLElement _links() => el('div', cls: 'cd-links', children: [
      button(tr('Time'), cls: 'cd-small', focusKey: 'cd-new-time', onPressed: (_) => _edit(time: true)),
      button(tr('Segment'), cls: 'cd-small', focusKey: 'cd-new-segment', onPressed: (_) => _edit(time: false)),
      button(tr('End'), cls: 'cd-small cd-end', focusKey: 'cd-end', onPressed: (_) => _askEnd()),
    ]);

/// "Start in" over the round: the word and the number, big, in the middle
/// of the screen - the round grey behind it, as at the start of a race.
web.HTMLElement _startInView(int count) => el('div', cls: 'cd-startin', attrs: {
      'aria-live': 'assertive'
    }, children: [
      el('p', cls: 'cd-startin-label', text: tr('Start in')),
      _startInCount(count),
    ]);

/// The number of "Start in", its pop set to the clock: put up a little late
/// (the screen looks every 100 ms), it starts as far in as the second is.
web.HTMLElement _startInCount(int count) {
  final number = el('p', cls: 'cd-startin-count', text: '$count');
  final until = _startInUntil;
  if (until != null) {
    final into = (1000 - until.difference(DateTime.now()).inMilliseconds % 1000) % 1000;
    number.style.animationDelay = '-${into}ms';
  }
  return number;
}

int _startInLeft() => max(1, (_startInUntil!.difference(DateTime.now()).inMilliseconds / 1000).ceil());

void _tick() {
  if (web.document.querySelector('.screen.countdown') == null) return _leave();
  // Paused, or the clock standing behind a question or Time / Segment: the
  // screen may go dark as usual (one left so for long must not keep it lit
  // and empty the battery); kept lit again once the clock runs.
  if (_userPaused || _frozen != null) {
    _letSleep();
  } else {
    _keepAwake();
  }
  if (_startInUntil case final until?) {
    if (_editing != null) return;
    if (DateTime.now().isBefore(until)) {
      // Each number pops up anew.
      final shown = web.document.querySelector('.cd-startin-count');
      final count = '${_startInLeft()}';
      if (shown != null && shown.textContent != count) shown.replaceWith(_startInCount(_startInLeft()));
      return;
    }
    _startInUntil = null;
    _thaw();
    if (_step == _Step.running) playCountdownSignal(CountdownSignal.start);
    _redraw();
    return;
  }
  if (_frozen != null) return;
  final left = _leftNow();
  if (_step == _Step.running) {
    for (final signal in CountdownClock.crossed(_left, left, total: _roundSeconds)) {
      playCountdownSignal(signal);
    }
    final second = left.ceil() != _left.ceil();
    _left = left;
    if (left <= 0) return _finish();
    if (second) _keepLive();
    final angle = _tipAngle(left);
    web.document.querySelector('.cd-ring-time')?.setAttribute('stroke-dasharray', _shaftDash(angle));
    (web.document.querySelector('.cd-dart-tip') as web.SVGElement?)?.style.transform = _tipTurn(angle);
    (web.document.querySelector('.cd-dart') as web.SVGElement?)?.style.opacity = _dartFade(left);
    final clock = web.document.querySelector('.cd-dial-centre > span');
    final face = CountdownClock.face(left);
    if (clock != null && clock.textContent != face) {
      clock.textContent = face;
      clock.className = _clockClass(left);
    }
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
  final round = CountdownRound(label: _target!.label, hits: _hits, seconds: _roundSeconds, at: DateTime.now());
  final archive = _archive()..add(_player, round);
  _write(countdownArchiveKey, archive.toJson());
  _newBest = identical(archive.bestOf(_player, round.label), round);
  _played = round;
  _step = _Step.rest;
  _dropLive();
  _endsAt = DateTime.now().add(const Duration(seconds: CountdownClock.breakSeconds));
  _left = CountdownClock.breakSeconds.toDouble();
  _redraw();
}

void _stop() {
  _ticker?.cancel();
  _ticker = null;
  _frozen = null;
  _userPaused = false;
  _startInUntil = null;
  _letSleep();
}

/// The screen kept lit no longer.
void _letSleep() {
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
      if (_ticker == null) _letSleep(); // the round ended or was left meanwhile
    }, onError: (Object _) {
      _asking = false;
      _awake = null;
    });
  } on Object {
    _asking = false;
  }
}

/// "End": the training is over. A round being played is kept for the time
/// it ran (a second at least); the clock stops and today's summary shows.
void _end() {
  _keepPlayed();
  _stop();
  _dropLive();
  _step = _Step.done;
  playCountdownSignal(CountdownSignal.end);
  _ctx?.rerender();
}

/// Today's summary (a new day starts at 0): all the time played, the
/// rounds, the hits and the best round by hits a minute; "Again" goes back
/// to a fresh setup.
web.HTMLElement _done() {
  final rounds = _archive().roundsOn(_player, DateTime.now());
  final seconds = rounds.fold(0, (a, r) => a + r.seconds);
  final hits = rounds.fold(0, (a, r) => a + r.hits);
  CountdownRound? best;
  for (final round in rounds) {
    if (round.seconds > 0 && (best == null || round.perMinute > best.perMinute)) best = round;
  }
  String rate(CountdownRound r) {
    final text = r.perMinute.toStringAsFixed(1);
    return I18n.current == Language.hr ? text.replaceAll('.', ',') : text;
  }

  web.HTMLElement part(String value, String name) => el('div', cls: 'cd-done-part', children: [
        el('p', cls: 'cd-done-value', text: value),
        el('p', cls: 'label', text: name),
      ]);

  return el('div', cls: 'cd-page cd-setup cd-done', children: [
    el('div', cls: 'cd-centre', children: [
      el('p', cls: 'label', text: tr('Training over')),
      el('p', cls: 'cd-done-time', text: CountdownClock.span(seconds)),
      el('p', cls: 'label cd-done-sub', text: tr('Played today')),
      el('div', cls: 'cd-done-row', children: [
        part('${rounds.length}', tr('Rounds')),
        part('$hits', tr('Hits')),
      ]),
      if (best != null)
        el('p',
            cls: 'cd-done-best',
            text: tr('Best: {segment}, {rate} a minute', {'segment': best.label, 'rate': rate(best)})),
    ]),
    el('div', cls: 'cd-foot', children: [
      button(tr('Again'), cls: 'cta', focusKey: 'cd-again-all', onPressed: (_) {
        countdownFresh();
        _ctx?.rerender();
      }),
    ]),
  ]);
}

/// "Restart the round", at the foot of "Time" over a round: asked first.
/// Yes: the same segment from the full time of the round ("Time" closed;
/// what was played of it still counts for today), "Start in" 5 to 1 first;
/// No: "Time" stays open.
void _askRestart() {
  _ask(
      'restart',
      tr('Restart'),
      _step == _Step.rest
          ? tr('Play this segment again from the full time?')
          : tr('Restart this segment from the full time? The time played so far still counts for today.'), () {
    _editing = null;
    _keepPlayed();
    _start(newTarget: false, startIn: true);
  }, goOn: () {});
}

/// "End" pressed: asked first (a press by mistake ends nothing), then the
/// training is over and today's summary shows.
void _askEnd() {
  if (_startInUntil != null) return;
  _ask('end', tr('End'), tr('End the training?'), _end);
}

/// What Restart and End are no longer asked about ([_ask]'s box ticked).
const String countdownNoAskKey = 'dartle.countdown-no-ask.v1';

Set<String> _noAsk() {
  try {
    return {...(jsonDecode(_read(countdownNoAskKey) ?? '[]') as List<Object?>).whereType<String>()};
  } on Object {
    return {};
  }
}

/// A question of Countdown ([what]: Restart, End) with Yes and No and no X,
/// the clock standing meanwhile; under the answers a box "Don't ask again":
/// ticked when Yes is pressed, [yes] is done at once from then on. No (or a
/// press around it) and the round goes on, "Start in" 5 to 1 first - or
/// [goOn], when given.
void _ask(String what, String title, String question, void Function() yes, {void Function()? goOn}) {
  if (_noAsk().contains(what)) return yes();
  _freeze();
  var answered = false;
  final box = el('input', attrs: {'type': 'checkbox'}) as web.HTMLInputElement;
  showModal(
      title: title,
      showTitle: false,
      closable: false,
      onClose: () {
        if (answered) return;
        if (goOn != null) return goOn();
        _beginStartIn();
        _redraw();
      },
      body: [
        modalLine(question)..classList.add('felga-ask-centered'),
        el('div', cls: 'felga-ask', children: [
          button(tr('Yes'), cls: 'cta', onPressed: (_) {
            answered = true;
            if (box.checked) _write(countdownNoAskKey, jsonEncode([..._noAsk(), what]));
            closeModal();
            yes();
          }),
          button(tr('No'), cls: 'cta secondary', onPressed: (_) => closeModal()),
        ]),
        el('label', cls: 'plan-check cd-no-ask', children: [box, el('span', text: tr("Don't ask again"))]),
      ]);
}

/// The round being played left before its time is up (Restart, a new time
/// or segment, End): what was played of it is kept as a round of its own,
/// so its time still counts for today.
void _keepPlayed() {
  if (_step != _Step.running || _target == null) return;
  final ran = (_roundSeconds - _leftNow()).floor();
  if (ran < 1) return;
  final archive = _archive()
    ..add(_player, CountdownRound(label: _target!.label, hits: _hits, seconds: ran, at: DateTime.now()));
  _write(countdownArchiveKey, archive.toJson());
}
