import 'dart:io';

import 'package:dartle/dartle.dart';
import 'package:test/test.dart';

/// The Plan keeps a log of changes like the Felgalizacija: who voted what,
/// who added, changed or deleted a training or a match, who came - by day,
/// at the foot of the Plan.
void main() {
  group('the book', () {
    test('a line kept and read back', () {
      final book = PlanBook()..note('Riko', 'vote', {'at': '2026-12-08T19:00:00.000', 'answer': 'y'});
      final back = PlanBook.fromJson(book.toJson());
      expect(back.log, hasLength(1));
      expect(back.log.single.who, 'Riko');
      expect(back.log.single.what, 'vote');
      expect(back.log.single.args['answer'], 'y');
    });

    test('two phones: every line of both, each once, by time', () {
      final base = PlanBook()..note('Ivo', 'add', {'member': 'Ante'});
      final mine = PlanBook.fromJson(base.toJson())..note('Riko', 'vote', {'answer': 'y'});
      final theirs = PlanBook.fromJson(base.toJson())..note('Marko', 'vote', {'answer': 'n'});
      final out = PlanBook.merged(base, mine, theirs);
      expect(out.log.first.who, 'Ivo');
      expect(out.log.map((e) => e.who).toSet(), {'Ivo', 'Riko', 'Marko'});
      expect(out.log, hasLength(3));
      expect(out.log.map((e) => e.id).toSet(), hasLength(3));
      expect(PlanBook.merged(base, out, out).log, hasLength(3));
    });

    test('only the newest are kept', () {
      final book = PlanBook();
      for (var i = 0; i < PlanBook.logKept + 5; i++) {
        book.note('Riko', 'vote');
      }
      expect(book.log, hasLength(PlanBook.logKept));
    });
  });

  group('the page', () {
    final plan = File('lib/ui/plan_screen.dart').readAsStringSync();

    test('every change writes its line', () {
      for (final what in [
        "note('vote'",
        "note(on ? 'unpick' : 'pick'",
        "note('deletePick'",
        "note('addWeekly'",
        "note('editWeekly'",
        "note('deleteWeekly'",
        "note('addTraining'",
        "note('editTraining'",
        "note('deleteTraining'",
        "note('addMatch'",
        "note('editMatch'",
        "note('deleteMatch'",
        "note('food'",
        "note('addPlace'",
        "note('addTime'",
        "note(on ? 'noTraining' : 'training'",
        "note('came'",
        "note('historyDelete'",
        "note('rename'",
        "note('count'",
        "note('remove'",
        "note('add'",
        "book.note(who, 'clubAs'",
        "book.note(who, 'moved'",
        "book.note(mine.name, 'password')",
        "book.note(gone.name, 'leave')",
      ]) {
        expect(plan, contains(what), reason: what);
      }
    });

    test('at the foot, drawn like the Felgalizacija\'s', () {
      expect(plan, contains("drawChangeLog(logPart, book.log, _planLogText, _planLogOpen, title: tr('Log change'))"));
      expect(File('lib/ui/felga_screen.dart').readAsStringSync(),
          contains("drawChangeLog(into, ledger.log, _logText, _logOpen, title: tr('Log change'))"));
    });
  });

  test('back on the menu: no fade from nothing, scrolled where it was', () {
    final app = File('lib/ui/app.dart').readAsStringSync();
    expect(app, contains("if (!backHome) screen.classList.add('enter');"));
    expect(app, contains('if (screenChanged && _lastScreen == _menuKey) _menuScroll = web.window.scrollY;'));
    expect(app, contains('web.window.scrollTo(0.toJS, backHome ? _menuScroll : 0)'));
  });
}
