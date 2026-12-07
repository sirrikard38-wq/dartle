import 'dart:io';

import 'package:dartle/dartle.dart';
import 'package:test/test.dart';

/// Countdown in the menu and on its page: between Checkouts and Favorites; look
/// C (the time a ring round the segment), "Hit" under the middle of the ring
/// with the undo beside it, a 10 second break with the numbers, and "New
/// time" and "New segment" at the foot.
void main() {
  final screen = File('lib/ui/countdown_screen.dart').readAsStringSync();
  final css = File('web/styles.css').readAsStringSync();

  test('between Checkouts and Favorites in the menu', () {
    final menu = File('lib/ui/menu_screen.dart').readAsStringSync();
    expect(menu, contains('        start,\n        countdown,\n        favorites,'));
    expect(File('lib/ui/app.dart').readAsStringSync(), contains('MenuPage.countdown => buildCountdownScreen(_ctx),'));
  });

  test('the break with the numbers is 10 seconds, the segment big on it', () {
    expect(CountdownClock.breakSeconds, 10);
    expect(screen, contains("el('p', cls: 'cd-rest-target', text: round.label),"));
    expect(css, contains('.cd-rest-target { font-size: 3rem;'));
  });

  test('"Hit" a square of 3.04 cm (2.3 cm + 40%, then - 5%) under the middle of the ring; the undo beside it, outside its width', () {
    expect(css, contains('width: 3.19cm; height: 3.19cm;'));
    expect(css, contains('.cd-middle:has(> .cd-hit-row) { height: calc(3.19cm + 14px); }'));
    expect(css, contains('.cd-hit-row .cd-undo { position: absolute; left: calc(100% + 10px);'));
    expect(screen, contains("tr('Undo a hit')"));
    expect(screen, contains('if (_hits == 0) return;'));
  });

  test('"Time" and "Segment" each ask only their own part', () {
    expect(screen, contains("button(tr('Time'), cls: 'cd-small'"));
    expect(screen, contains("button(tr('Segment'), cls: 'cd-small'"));
    // The kinds: never none.
    expect(screen, contains('if (on && _draftKinds.length == 1) return; // never none'));
  });

  test('a round played goes in the archive', () {
    final finish = screen.substring(screen.indexOf('void _finish()'));
    expect(finish, contains('_write(countdownArchiveKey, archive.toJson());'));
  });

  test('the time on wheels (minutes 0-99, seconds in fives), never under 15 s', () {
    expect(screen, contains('scrollWheel([for (var m = 0; m <= 99; m++) two(m)]'));
    expect(screen, contains('scrollWheel([for (var s = 0; s < 60; s += 5) two(s)]'));
    expect(screen, contains('seconds.turnTo(CountdownClock.shortest ~/ 5);'));
    expect(screen, isNot(contains("'−'")));
    expect(File('lib/ui/plan_screen.dart').readAsStringSync(), isNot(contains('_wheel(')));
  });

  test('"Input": a line 5 long; a segment typed is only the first one', () {
    expect(screen, contains("'maxlength': '5',"));
    expect(css, contains('width: 5.2ch;'));
    expect(screen, contains('if (_chosen case final chosen?) {\n    _target = chosen;\n    _chosen = null;'));
    expect(screen, contains('if (text.isNotEmpty && target == null) return bad?.call();'));
  });

  test('"Time" and "Segment": the clock stands behind them; back, "Start in" 5 to 1, then it runs on', () {
    final edit = screen.substring(screen.indexOf('void _edit('));
    expect(edit.substring(0, edit.indexOf('\n}')), contains('_freeze();'));
    final back = screen.substring(screen.indexOf('void countdownBack('));
    expect(back.substring(0, back.indexOf('\n}')), contains('_beginStartIn();'));
    expect(CountdownClock.startInSeconds, 5);
    expect(screen, contains("el('p', cls: 'cd-startin-label', text: tr('Start in')),"));
    expect(css, contains('.screen.countdown.waiting .play-area { filter: grayscale(1)'));
    // Nothing redraws over the open page.
    expect(screen, contains('if (_editing == null) _ctx?.rerender();'));
    expect(screen, contains("if (_editing != null) button(tr('Back')"));
    // The phone's back (and the Back dart) goes to the round, one step.
    final app = File('lib/ui/app.dart').readAsStringSync();
    expect(app, contains('MenuPage.countdown when countdownEditing => 2,'));
    expect(app, contains('if (_overRound) return countdownBack();')); // the phone's back
    expect(app, contains('if (overRound) return countdownBack();')); // the Back dart
  });

  test('the page left (back, the menu, the app shut): the round stands and comes back with "Start in"', () {
    // Leaving does not end the round: the clock stands, the round is kept.
    expect(screen, contains("if (web.document.querySelector('.screen.countdown') == null) return _leave();"));
    final leave = screen.substring(screen.indexOf('void _leave('));
    final leaveBody = leave.substring(0, leave.indexOf('\n}'));
    expect(leaveBody, contains('_freeze();'));
    expect(leaveBody, contains('_keepLive();'));
    expect(leaveBody, isNot(contains('_step =')));
    // The menu keeps a round on; only "Again" starts afresh.
    final open = screen.substring(screen.indexOf('void countdownOpen('));
    expect(open.substring(0, open.indexOf('\n}')), contains('if (_roundOn) {'));
    expect(screen, contains("button(tr('Again'), cls: 'cta', focusKey: 'cd-again-all', onPressed: (_) {\n        countdownFresh();"));
    // Shown again: "Start in" 5 to 1, then it runs on.
    expect(screen, contains('if (_ticker == null) _resume();'));
    final resume = screen.substring(screen.indexOf('void _resume('));
    expect(resume.substring(0, resume.indexOf('\n}')), contains('_beginStartIn();'));
    // Kept on the phone each second and with each hit; dropped when it ends.
    expect(screen, contains("const String countdownLiveKey = 'dartle.countdown-live.v1';"));
    expect(screen, contains('if (second) _keepLive();'));
    expect(screen, contains("count.textContent = '\$_hits';\n    _keepLive();"));
    for (final ends in ['void _finish(', 'void _end(', 'void countdownFresh(']) {
      final part = screen.substring(screen.indexOf(ends));
      expect(part.substring(0, part.indexOf('\n}')), contains('_dropLive();'), reason: ends);
    }
    expect(screen, contains('age > const Duration(hours: 1) ||'));
    // A wake lock granted after leaving must not start the clock again.
    expect(screen, contains('if (_ticker == null) _letSleep();'));
  });

  test('a new time over a round: asked whether to start with it now; No goes on where it stood', () {
    final confirm = screen.substring(screen.indexOf('void _confirm('));
    final body = confirm.substring(0, confirm.indexOf('\n}'));
    expect(body, contains("tr('The new time counts from the next round."));
    expect(body, contains('_start(newTarget: _step == _Step.rest, startIn: true);'));
    expect(body, contains("button(tr('No'), cls: 'cta secondary', onPressed: (_) {\n        closeModal();\n        countdownBack();"));
    // The round keeps its own time.
    expect(screen, contains('seconds: _roundSeconds, at: DateTime.now()'));
  });

  test('play / pause under the time: the clock stands, the sign turns to II', () {
    expect(screen, contains("const play = 'M 8 5 L 19 12 L 8 19 Z', pause = 'M 7 5 V 19 M 17 5 V 19';"));
    expect(screen, contains('_userPaused = !_userPaused;'));
  });

  test('the sounds: a happy start for every round, a blip for every hit, a lower one undone', () {
    final start = screen.substring(screen.indexOf('void _start('));
    expect(start.substring(0, start.indexOf('\n}')), contains('playCountdownSignal(CountdownSignal.start);'));
    expect(screen, contains('CountdownSignal.allThree : CountdownSignal.hit);\n            setHits(_hits + 1);'));
    expect(screen, contains('_streak.reset();\n            setHits(_hits - 1);'));
    // The last 5 seconds a rhythm, faster each second; the end a happy chord.
    final sound = File('lib/ui/sound.dart').readAsStringSync();
    expect(sound, contains('CountdownSignal.five => run(784, 2, 0.16, 0.08),'));
    expect(sound, contains('CountdownSignal.one => run(1175, 6, 0.08, 0.05),'));
    expect(sound, contains('(1047, 0.36, 0.5, 0.22),\n        (1319, 0.36, 0.5, 0.18),'));
  });

  test('a sound context the phone cut off (a video took the sound) is made anew', () {
    final sound = File('lib/ui/sound.dart').readAsStringSync();
    expect(sound, contains("context.state == 'interrupted'"));
    expect(sound, contains('context = _shared = web.AudioContext();'));
    expect(sound, contains('if (_shared != null && !_cutOff(_shared!)) return;'));
  });

  test('the menu\'s first button is "Checkouts"', () {
    expect(File('lib/ui/menu_screen.dart').readAsStringSync(), contains("start = button(tr('Checkouts'),"));
  });

  test('setup, round and break: the middle centred, the foot at the foot', () {
    expect(css, contains('.cd-centre { margin: auto 0;'));
    expect(css, contains('.cd-links { margin-top: 0;'));
    expect(RegExp("cls: 'cd-centre'").allMatches(screen).length, 4); // setup, round, break, End
  });

  test('at the foot: Time, Segment, End; "Restart the round" in Time, under Start', () {
    final links = screen.substring(screen.indexOf('web.HTMLElement _links('));
    final row = links.substring(0, links.indexOf('\n    ]);'));
    final time = row.indexOf("tr('Time')"), segment = row.indexOf("tr('Segment')"), end = row.indexOf("tr('End')");
    expect([time, segment, end].every((i) => i > 0), isTrue);
    expect(time < segment && segment < end, isTrue);
    expect(row, isNot(contains('_askRestart')));
    final setup = screen.substring(screen.indexOf('List<web.Node> _setup('));
    final foot = setup.substring(setup.indexOf("cls: 'cd-foot'"), setup.indexOf("tr('Back')"));
    expect(foot.indexOf("tr('Start')"), lessThan(foot.indexOf("tr('Restart the round')")));
    expect(foot, contains('if (_editing == _Edit.time)'));
    // Yes closes Time and restarts; No leaves Time open.
    final ask = screen.substring(screen.indexOf('void _askRestart('));
    final body = ask.substring(0, ask.indexOf('\n}'));
    expect(body, contains('_editing = null;\n    _keepPlayed();\n    _start(newTarget: false, startIn: true);'));
    expect(body, contains('goOn: () {}'));
    expect(screen, isNot(contains("tr('Redo')")));
    // The same segment kept, whatever the kinds picked.
    final start = screen.substring(screen.indexOf('void _start('));
    expect(start.substring(0, start.indexOf('\n}')), isNot(contains('_kindsSet!.contains(_target!.kind)')));
  });

  test('the time is a dart round the middle: whole at the start, shortening to nothing', () {
    expect(screen, contains("svg('path', cls: 'cd-dart-flight'"));
    expect(screen, contains("svg('g', cls: 'cd-dart-tip'"));
    expect(screen, contains('const double _shaftFrom = 9, _tipMost = 356;'));
    expect(screen, contains('double _tipAngle(double left) => _shaftFrom + (_tipMost - _shaftFrom) * _part(left);'));
    final tick = screen.substring(screen.indexOf('void _tick()'));
    expect(tick, contains("?.style.transform = _tipTurn(angle);"));
    expect(css, contains('.cd-dart-tip { transition: transform 100ms linear; }'));
    // The time in the middle of the ring; the segment above it, as big.
    expect(css, contains('.cd-clock {'));
    expect(css, contains('font-size: calc(var(--dial) * 0.22); font-weight: 800; line-height: 1;\n  font-variant-numeric'));
  });

  test('the setup: the three parts in the very middle, Start at the foot, no rounds list', () {
    expect(css, contains('.cd-page.cd-setup { display: grid; grid-template-rows: 1fr auto 1fr;'));
    expect(css, contains('.cd-foot { align-self: end;'));
    expect(screen, isNot(contains("tr('Your rounds')")));
    // The shaft starts at the flight's front: nothing between its two Vs.
    expect(screen, contains("'transform': 'rotate(\${-90 + _shaftFrom})',"));
  });

  test('wheels: no lines round the time picked', () {
    final band = css.substring(css.indexOf('.time-wheel-band {'));
    expect(band.substring(0, band.indexOf('}')), isNot(contains('border')));
  });

  test('in a round, under the best: LAST, the hits and the segment, each named', () {
    expect(screen, contains("el('p', cls: 'label cd-last-title', text: tr('Last')),"));
    expect(css, contains('.cd-last { margin: 20px 0 0;'));
    expect(screen, contains("part('\${last?.hits ?? 0}', tr('Hit')),"));
    expect(screen, contains("part(last?.label ?? '-', tr('Segment')),"));
    expect(css, contains('.cd-last.none { visibility: hidden; }'));
  });

  test('in the break: all played today', () {
    expect(screen, contains("tr('Played today: {time}', {'time': CountdownClock.span(today)})"));
  });

  test('"End": the round being played kept for the time it ran, then today\'s summary; "Again" a fresh setup', () {
    final links = screen.substring(screen.indexOf('web.HTMLElement _links('));
    expect(links.substring(0, links.indexOf('\n    ]);')), contains("button(tr('End'), cls: 'cd-small cd-end'"));
    final end = screen.substring(screen.indexOf('void _end()'));
    final body = end.substring(0, end.indexOf('\n}'));
    expect(body, contains('_keepPlayed();'));
    expect(body, contains('_step = _Step.done;'));
    expect(screen, contains('final ran = (_roundSeconds - _leftNow()).floor();'));
    expect(screen, contains("text: tr('Best: {segment}, {rate} a minute'"));
    final archive = CountdownArchive()
      ..add('Riko', CountdownRound(label: 'T20', hits: 9, seconds: 120, at: DateTime(2026, 12, 6, 18)))
      ..add('Riko', CountdownRound(label: 'D16', hits: 3, seconds: 60, at: DateTime(2026, 12, 5, 18)));
    expect(archive.roundsOn('riko ', DateTime(2026, 12, 6, 23)).single.label, 'T20');
  });

  test('"Restart" asks first, the clock standing; Yes or No, "Start in" 5 to 1 first', () {
    final ask = screen.substring(screen.indexOf('void _ask(String what'));
    final body = ask.substring(0, ask.indexOf('\n}'));
    expect(body, contains('_freeze();'));
    // However it closes but Yes (No, the dark area, back): it goes on after "Start in".
    expect(body, contains('if (answered) return;\n        if (goOn != null) return goOn();\n        _beginStartIn();'));
    expect(screen, contains('_keepPlayed();\n    _start(newTarget: false, startIn: true);'));
    final modal = File('lib/ui/modal.dart').readAsStringSync();
    expect(modal, contains('final then = _onClose;\n  _onClose = null;\n  then?.call();'));
  });

  test('Start: "Start in" 5 to 1 first, not at once', () {
    final confirm = screen.substring(screen.indexOf('void _confirm('));
    expect(confirm.substring(0, confirm.indexOf('\n}')), contains('return _start(newTarget: true, startIn: true);'));
  });

  test('three quick hits in a row (each under a second): all three darts hit - a cheer', () {
    final streak = HitStreak();
    final t = DateTime(2026, 12, 6, 20);
    Duration ms(int n) => Duration(milliseconds: n);
    expect(streak.hit(t), isFalse);
    expect(streak.hit(t.add(ms(600))), isFalse);
    expect(streak.hit(t.add(ms(1400))), isTrue); // 800 ms after the second
    // It starts again after the third.
    expect(streak.hit(t.add(ms(1900))), isFalse);
    expect(streak.hit(t.add(ms(2400))), isFalse);
    // A second or more between two: the count starts again.
    expect(streak.hit(t.add(ms(3400))), isFalse);
    expect(streak.hit(t.add(ms(3900))), isFalse);
    expect(streak.hit(t.add(ms(4300))), isTrue);
    // An undo in between: the next is the first again.
    streak
      ..hit(t.add(ms(5000)))
      ..hit(t.add(ms(5300)))
      ..reset();
    expect(streak.hit(t.add(ms(5600))), isFalse);
    expect(screen, contains('playCountdownSignal(_streak.hit(DateTime.now()) ? CountdownSignal.allThree : CountdownSignal.hit);'));
    expect(screen, contains('playCountdownSignal(CountdownSignal.undo);\n            _streak.reset();'));
  });

  test('a press anywhere inside the ring pauses (or runs on): the small button is pressed', () {
    final source = File('lib/ui/countdown_screen.dart').readAsStringSync();
    expect(source, contains('_pausingDial(pause, ['));
    final dial = source.substring(source.indexOf('web.HTMLElement _pausingDial('));
    expect(dial, contains('if (dx * dx + dy * dy > (box.width / 2) * (box.width / 2)) return;'));
    expect(dial, contains('pause.click();'));
    expect(dial, contains('pause.contains(target as web.Node?)) return; // the button itself'));
  });

  test('two ways back at once (the phone swipe and the app swipe): one step, never two', () {
    final app = File('lib/ui/app.dart').readAsStringSync();
    final back = app.substring(app.indexOf('Future<void> back() async {'));
    expect(back.indexOf('final (phase, page, overRound) = (_game.phase, _page, _overRound);'),
        lessThan(back.indexOf('await playDartFade(stage);')));
    expect(back, contains('if (_game.phase != phase || _page != page || _overRound != overRound) {'));
    expect(back, contains('if (overRound) return countdownBack();'));
  });

  test('"Start in": each number one smooth second set to the clock, never standing still', () {
    expect(css, contains('animation: cd-pop 1000ms linear both;'));
    expect(css, contains('100% { transform: scale(0.8); opacity: 0; }'));
    expect(css, isNot(contains('cd-pop 950ms')));
    expect(screen, contains("number.style.animationDelay = '-\${into}ms';"));
  });

  test('"End" stands out: white, black bold letters, as tall as the others', () {
    expect(css, contains('.cd-small.cd-end { background: var(--fg); border-color: var(--fg); color: #000; font-weight: 700; }'));
    expect(RegExp(r'\.cd-small\.cd-end \{[^}]*height').hasMatch(css), isFalse);
  });

  test('"End" asks first: Yes or No, no X; "Don\'t ask again" ticked, Restart or End at once', () {
    expect(screen, contains("onPressed: (_) => _askEnd()"));
    expect(screen, contains("_ask('end', tr('End'), tr('End the training?'), _end);"));
    expect(screen, contains("'restart',"));
    final ask = screen.substring(screen.indexOf('void _ask(String what'));
    final body = ask.substring(0, ask.indexOf('\n}'));
    expect(body, contains('if (_noAsk().contains(what)) return yes();'));
    expect(body, contains('closable: false,'));
    expect(body, contains("if (box.checked) _write(countdownNoAskKey, jsonEncode([..._noAsk(), what]));"));
    expect(body, contains("tr(\"Don't ask again\")"));
    final modal = File('lib/ui/modal.dart').readAsStringSync();
    expect(modal, contains('if (closable) close,'));
  });

  test('a round left early (Restart, a new time or segment, the Reroll dart, End) still counts for today', () {
    expect('_keepPlayed();'.allMatches(screen), hasLength(5));
    expect(screen, isNot(contains('The hits so far are not kept')));
    expect(screen, isNot(contains('The round now will not be kept')));
  });

  test('"Segment" over a round: a segment drawn big, the dart under it starts it, "Reroll" draws another', () {
    expect(screen, contains('if (!time) _rolled = CountdownTarget.random(_random, not: _target, kinds: _kindsSet!);'));
    expect(screen, contains('if (_editing == _Edit.segment) ..._rollPart(),'));
    final part = screen.substring(screen.indexOf('List<web.Node> _rollPart()'));
    final body = part.substring(0, part.indexOf('\n}'));
    expect(body, contains('await playDartShot(stage);'));
    expect(body, contains('_chosen = _rolled;'));
    expect(body, contains('_start(newTarget: true, startIn: true);'));
    expect(body, contains('_rolled = CountdownTarget.random(_random, not: _rolled, kinds: _draftKinds);'));
    // Drawn again in place: the page is not drawn anew, nothing moves.
    expect(body, contains('shown.textContent = _rolled!.label;'));
    expect(body.indexOf('shown,'), lessThan(body.indexOf('stage,')));
    expect(body.indexOf('stage,'), lessThan(body.indexOf("tr('Reroll')")));
    expect(css, contains('.cd-setup .cd-label-input { margin-bottom: 0; }'));
  });

  test('time is up: the Hit square, smaller, adds a hit, the undo beside it; both mend the round kept, its numbers and its best', () {
    final rest = screen.substring(screen.indexOf('web.HTMLElement _rest()'));
    final body = rest.substring(0, rest.indexOf('\n}'));
    expect(body, contains("el('div', cls: 'cd-hit-row cd-rest-add', children: ["));
    expect(body, contains("button('', cls: 'cd-hit cd-hit-small', focusKey: 'cd-add-hit', ariaLabel: tr('Add a hit')"));
    expect(body, contains("..append(el('span', cls: 'cd-hit-word', text: tr('Hit'))),"));
    expect(body, contains('setHits(_played!.hits + 1);'));
    expect(body, contains('if (_played!.hits == 0) return;'));
    expect(body, contains('if (!archive.replace(_player, old, now)) return;'));
    expect(body, contains('_write(countdownArchiveKey, archive.toJson());'));
    expect(body, contains('_newBest = identical(archive.bestOf(_player, now.label), now);'));
    expect(css, contains('.cd-hit.cd-hit-small { width: 2.2cm; height: 2.2cm;'));
    expect(css, contains('.cd-rest-add .cd-undo { width: 38px; height: 38px;'));
  });
}
