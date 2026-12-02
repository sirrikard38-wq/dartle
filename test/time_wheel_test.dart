import 'dart:io';

import 'package:test/test.dart';

/// Every time in the app is picked on our own wheels, the minutes by 5: the
/// phone's own time picker takes no notice of a 5 minute step.
void main() {
  final ui = Directory('lib/ui').listSync().whereType<File>().where((f) => f.path.endsWith('.dart'));
  final plan = File('lib/ui/plan_screen.dart').readAsStringSync();

  test("no box uses the phone's own time picker", () {
    for (final file in ui) {
      expect(file.readAsStringSync(), isNot(contains("'type': 'time'")), reason: file.path);
    }
  });

  test('the minutes wheel goes by 5, and Done reads the wheels before the popup goes', () {
    expect(plan, contains('for (var m = 0; m < 60; m += 5)'));
    final done = plan.substring(plan.indexOf("button(tr('Done')"));
    expect(done.indexOf('minutes.index()'), lessThan(done.indexOf('closeModal()')));
  });
}
