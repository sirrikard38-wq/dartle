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

  test('the dart that makes a training flies into a circle and wiggles first, as the welcome one', () {
    final plan = File('lib/ui/plan_screen.dart').readAsStringSync();
    final shot = plan.indexOf('await playDartShot(arrow);');
    expect(shot, greaterThan(0));
    expect(plan.indexOf('felgaAsk(', shot), greaterThan(shot)); // the question after it
    final css = File('web/styles.css').readAsStringSync();
    expect(css, contains('.plan-make.shooting .dart-icon { transform: translateX(10px); }'));
    expect(css, contains('@keyframes plan-make-wiggle'));
  });
}
