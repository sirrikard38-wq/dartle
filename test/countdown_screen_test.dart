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

  test('the break with the numbers is 5 seconds, the segment big on it', () {
    expect(CountdownClock.breakSeconds, 5);
    expect(screen, contains("el('p', cls: 'cd-rest-target', text: round.label),"));
    expect(css, contains('.cd-rest-target { font-size: 3rem;'));
  });

  test('"Hit" under the middle of the ring; the undo beside it, outside its width', () {
    expect(css, contains('.cd-hit-row .cd-undo { position: absolute; left: calc(100% + 8px); top: 0; }'));
    expect(screen, contains("tr('Undo a hit')"));
    expect(screen, contains('if (_hits == 0) return;'));
  });

  test('"New time" and "New segment" each ask only their own part', () {
    expect(screen, contains("button(tr('New time')"));
    expect(screen, contains("button(tr('New segment')"));
    // The kinds: never none.
    expect(screen, contains('if (on && _draftKinds.length == 1) return; // never none'));
  });

  test('a round played goes in the archive; leaving the page ends it, unkept', () {
    final finish = screen.substring(screen.indexOf('void _finish()'));
    expect(finish, contains('_write(countdownArchiveKey, archive.toJson());'));
    expect(screen, contains("if (web.document.querySelector('.screen.countdown') == null) {"));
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

  test('"New time" and "New segment": the round goes on behind them; every way back shows it', () {
    final edit = screen.substring(screen.indexOf('void _edit('));
    expect(edit.substring(0, edit.indexOf('\n}')), isNot(contains('_endsAt')));
    expect(screen, isNot(contains('_paused')));
    // Its end and the next round do not redraw over the open page.
    expect(screen, contains('if (_editing == null) _ctx?.rerender();'));
    expect(screen, contains("if (_editing != null) button(tr('Back')"));
    final links = screen.substring(screen.indexOf('web.HTMLElement _links('));
    expect(links.substring(0, links.indexOf(']);')), isNot(contains('_stop()')));
    // The phone's back (and the Back dart) goes to the round, one step.
    final app = File('lib/ui/app.dart').readAsStringSync();
    expect(app, contains('MenuPage.countdown when countdownEditing => 2,'));
    expect(RegExp(r'if \(_overRound\) return countdownBack\(\);').allMatches(app).length, 2);
  });

  test('the sounds: a happy start for every round, a blip for every hit, a lower one undone', () {
    final start = screen.substring(screen.indexOf('void _start('));
    expect(start.substring(0, start.indexOf('\n}')), contains('playCountdownSignal(CountdownSignal.start);'));
    expect(screen, contains('playCountdownSignal(CountdownSignal.hit);\n            setHits(_hits + 1);'));
    expect(screen, contains('playCountdownSignal(CountdownSignal.undo);\n            setHits(_hits - 1);'));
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
    expect(RegExp("cls: 'cd-centre'").allMatches(screen).length, 3);
  });

  test('at the foot: New time, New segment, then "Restart" (in the break too): the same segment again', () {
    final links = screen.substring(screen.indexOf('web.HTMLElement _links('));
    final time = links.indexOf("tr('New time')"), segment = links.indexOf("tr('New segment')");
    final restart = links.indexOf(
        "button(tr('Restart'), cls: 'cd-link', focusKey: 'cd-again', onPressed: (_) => _start(newTarget: false)),");
    expect([time, segment, restart].every((i) => i > 0), isTrue);
    expect(time < segment && segment < restart, isTrue);
    expect(screen, isNot(contains("tr('Redo')")));
    // The same segment kept, whatever the kinds picked.
    final start = screen.substring(screen.indexOf('void _start('));
    expect(start.substring(0, start.indexOf('\n}')), isNot(contains('_kindsSet!.contains(_target!.kind)')));
  });

  test('the time is a dart round the segment: flight at the top, tip at the end of the shaft', () {
    expect(screen, contains("svg('path', cls: 'cd-dart-flight'"));
    expect(screen, contains("svg('g', cls: 'cd-dart-tip'"));
    expect(screen, contains('const double _tipLeast = 20, _tipMost = 338, _shaftFrom = 9;'));
    final tick = screen.substring(screen.indexOf('void _tick()'));
    expect(tick, contains("?.style.transform = _tipTurn(angle);"));
    expect(css, contains('.cd-dart-tip { transition: transform 100ms linear; }'));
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

  test('in a round, under the best: the round played last, "7 D8", big, no words', () {
    expect(screen, contains("el('p', cls: 'cd-last', text: _lastPlayed()),"));
    expect(screen, contains("rounds.isEmpty ? '' : '\${rounds.first.hits} \${rounds.first.label}'"));
    expect(css, contains('.cd-last { margin: 8px 0 0; min-height: 1.3em;'));
  });
}
