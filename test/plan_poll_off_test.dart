import 'dart:io';

import 'package:test/test.dart';

/// "No training this week" ticked: every pick of that week greyed and still,
/// the votes kept. Asking to create a training: the question in the middle,
/// "All the details can be changed later." under Yes and No, on the right.
void main() {
  test('no training greys the picks, and keeps them', () {
    final plan = File('lib/ui/plan_screen.dart').readAsStringSync();
    expect(plan, contains("poll.classList.add('off')"));
    expect(plan, contains("poll.querySelectorAll('.plan-pick, .plan-make')"));
    final css = File('web/styles.css').readAsStringSync();
    expect(css, contains('.plan-poll.off .plan-pick, .plan-poll.off .plan-make { opacity: 0.35;'));
  });

  test('the note of a question goes under its answers, the question in the middle', () {
    final felga = File('lib/ui/felga_screen.dart').readAsStringSync();
    final answers = felga.indexOf("cls: stacked ? 'felga-ask felga-ask-list' : 'felga-ask'");
    final note = felga.indexOf("el('p', cls: 'hint felga-ask-note', text: note)");
    expect(answers, greaterThan(0));
    expect(note, greaterThan(answers));
    final css = File('web/styles.css').readAsStringSync();
    expect(css, contains('.modal-line.felga-ask-centered { text-align: center; }'));
    expect(css, contains('text-align: right; }'));
  });

  test('one dart under "No training" confirms the training: it hits, then the question; ticked, it misses', () {
    final plan = File('lib/ui/plan_screen.dart').readAsStringSync();
    expect(plan, isNot(contains('makeArrow')));
    final confirm = plan.substring(plan.indexOf('Future<void> confirm() async {'));
    final body = confirm.substring(0, confirm.indexOf('\n      }\n'));
    expect(body, contains("stage.classList.toggle('missed', off);"));
    expect(body.indexOf('await playDartShot(stage);'), lessThan(body.indexOf('felgaAsk(')));
    expect(body, contains("noTrainingRow.classList.add('glow');"));
    final css = File('web/styles.css').readAsStringSync();
    expect(css, contains('.plan-confirm-dart.missed.shooting .dart-go { transform: translate(0.5cm, 0.5cm); }'));
    expect(css, contains('.plan-no-training.glow input { animation: plan-ring-glow 1.5s ease-in-out;'));
  });

  test('the places end right under the last letter of "Place"', () {
    final plan = File('lib/ui/plan_screen.dart').readAsStringSync();
    expect(plan, contains("chip.style.marginRight = '\${spacing - tail}px';"));
    final css = File('web/styles.css').readAsStringSync();
    expect(css, contains('.plan-place-list .plan-pick-row { grid-column: 1 / 3; justify-self: end; }'));
  });

  test('When training?: first the best so far - the day, time and place picked most', () {
    final plan = File('lib/ui/plan_screen.dart').readAsStringSync();
    final best = plan.indexOf("tr('Best so far')"), days = plan.indexOf("text: tr('Day')");
    expect(best > 0 && best < days, isTrue);
    expect(plan, contains('final picked = book.pickers(PlanBook.pollDayKey(monday, best.day.weekday)).isNotEmpty;'));
    // Always there: the first pick moves nothing under it.
    expect(plan, contains(": tr('Nothing picked yet')),"));
  });
}
