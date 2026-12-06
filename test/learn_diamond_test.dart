import 'dart:io';

import 'package:dartle/dartle.dart';
import 'package:test/test.dart';

/// Learn and Miss as one: under Learn's number, a diamond for every optimal
/// route - the route on top, its misses left and right, the same number at
/// the foot, all four the same size; no Miss part; a checkout in Practice
/// is cheered.
void main() {
  final screen = File('lib/ui/tutorial_screen.dart').readAsStringSync();
  final css = File('web/styles.css').readAsStringSync();

  test('no Miss part any more: Input, Favorites, Practice, Learn', () {
    expect(TutorialTab.values, [TutorialTab.input, TutorialTab.practice, TutorialTab.learn, TutorialTab.favorites]);
    expect(TutorialSession.defaultOrder,
        [TutorialTab.input, TutorialTab.favorites, TutorialTab.practice, TutorialTab.learn]);
    expect(screen, isNot(contains('_missing(')));
  });

  test('a diamond per route: top, left and right, foot', () {
    final learn = screen.substring(screen.indexOf('web.HTMLElement _learnRoutes('));
    final body = learn.substring(0, learn.indexOf('\n}'));
    final top = body.indexOf("cell(tr('Optimal route')"),
        left = body.indexOf("cell(tr('Miss left')"),
        right = body.indexOf("cell(tr('Miss right')"),
        foot = body.indexOf("cell(tr('Same number')");
    expect([top, left, right, foot].every((i) => i > 0), isTrue);
    expect(top < left && left < right && right < foot, isTrue);
    expect(body, contains('outcome(CheckoutTutor.singleOrTriple(first))'));
    expect(body, isNot(contains('The best optimal route')));
    // All four the same size: the top and foot one column wide, centred.
    expect(css, contains('.diamond-cell { width: 100%; max-width: 170px;'));
    expect(css, contains('.diamond-cell.top, .diamond-cell.foot { grid-column: 1 / -1; width: calc((100% - 20px) / 2); }'));
  });

  test('99 and up: a treble missed to the side lands in the neighbouring trebles', () {
    expect(screen, contains('if (sides == null || target < 99 || first.multiplier != Multiplier.treble) return sides;'));
    expect(screen, contains('return (DartThrow(Multiplier.treble, left.number), DartThrow(Multiplier.treble, right.number));'));
  });

  test('Practice: a checkout gets a happy sound', () {
    expect(screen, contains('AttemptOutcome.correct || AttemptOutcome.goodButFewerDarts) {\n          playCheckoutCheer();'));
    expect(File('lib/ui/sound.dart').readAsStringSync(), contains('void playCheckoutCheer() => playCountdownSignal(CountdownSignal.cheer);'));
  });

  test('Learn: no "Your darts in Practice" over the Practice checkout', () {
    expect(screen, isNot(contains('Your darts in Practice')));
    expect(screen, isNot(contains('Your darts in Choose')));
  });
}
