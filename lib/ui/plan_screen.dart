import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:math' as math;

import 'package:web/web.dart' as web;

import '../dartle.dart';
import 'dart_shot.dart';
import 'dom.dart';
import 'club_screen.dart';
import 'felga_screen.dart';
import 'menu_add.dart';
import 'modal.dart';
import 'online_setup.dart';
import 'push.dart';
import 'tab_reorder.dart';
import 'view_context.dart';
import 'wheel.dart';

// Plan: when the team trains this week and plays, who comes, and who came.
// Made or joined with a password, shared online, like a Felgalizacija.

/// One Plan on this device: where its book is kept, its name and password.
class PlanEntry {
  PlanEntry(this.id, this.name, this.password);

  final String id;
  final String name;
  final String password;

  String get storageKey => 'dartle.plan.$id';
}

const String _listKey = 'dartle.plans.v1';
const String _openKey = 'dartle.plan-open';

/// This phone's account, once known (to tell which name is this phone's).
const String _meKey = 'dartle.plan-me';

String _syncKey(String id) => 'dartle.plan-sync.$id';

String? _read(String key) {
  try {
    return web.window.localStorage.getItem(key);
  } on Object {
    return null;
  }
}

void _write(String key, String? value) {
  try {
    if (value == null) {
      web.window.localStorage.removeItem(key);
    } else {
      web.window.localStorage.setItem(key, value);
    }
  } on Object {
    // Kept for this visit only.
  }
}

/// The Plans on this device, in the order they were made or joined.
List<PlanEntry> planList() {
  try {
    return [
      for (final e in (jsonDecode(_read(_listKey) ?? '[]') as List<Object?>).cast<Map<String, Object?>>())
        PlanEntry(e['id'] as String, e['name'] as String? ?? '', e['password'] as String? ?? ''),
    ];
  } on Object {
    return [];
  }
}

void _saveList(List<PlanEntry> list) => _write(
    _listKey,
    jsonEncode([
      for (final e in list) {'id': e.id, 'name': e.name, 'password': e.password}
    ]));

PlanEntry? get _open {
  String? id;
  try {
    id = web.window.sessionStorage.getItem(_openKey);
  } on Object {
    id = null;
  }
  final list = planList();
  return list.where((e) => e.id == id).firstOrNull ?? list.firstOrNull;
}

PlanBook? _book;
String? _bookId;

PlanBook _bookOf(PlanEntry entry) {
  if (_bookId != entry.id || _book == null) {
    _book = PlanBook.fromJson(_read(entry.storageKey));
    _bookId = entry.id;
  }
  return _book!;
}

FelgaCopy _copyOf(PlanEntry entry) => FelgaCopy.fromMeta(
    name: entry.name, book: _read(entry.storageKey) ?? PlanBook().toJson(), meta: _read(_syncKey(entry.id)));

void _keepCopy(PlanEntry entry, FelgaCopy copy) {
  _write(entry.storageKey, copy.book);
  _write(_syncKey(entry.id), copy.metaJson());
  final password = PlanBook.fromJson(copy.book).password ?? entry.password;
  if (copy.name != entry.name || password != entry.password) {
    _saveList([for (final e in planList()) e.id == entry.id ? PlanEntry(e.id, copy.name, password) : e]);
  }
}

/// This phone's name in [book]: the one of its account - or, before it is
/// known (or online), the one with the player's name nobody has taken.
PlanMember? _mine(PlanBook book, String playerName) {
  final me = _read(_meKey);
  return (me == null ? null : book.memberOf(me)) ??
      book.members.where((m) => m.uid == null && m.name == playerName.trim()).firstOrNull;
}

// ------------------------------------------------------------------ online

/// The Plans being brought together with the one online now, and those to
/// be once more when that is done (each Plan on its own: a phone in two clubs
/// syncs both from the menu).
final Set<String> _syncing = {}, _again = {};
Timer? _soon;

/// The open page, told that something came in from another phone.
void Function()? _cameIn;

void _syncSoon([Duration wait = const Duration(milliseconds: 400)]) {
  _soon?.cancel();
  _soon = Timer(wait, () {
    final open = _open;
    if (open != null) _sync(open, _player);
  });
}

String _player = '';

/// The page last shown with a Plan in it (the menu or a Plan), for a message
/// from a look online.
ViewContext? _ctx;

/// [entry] and the one online brought together; what changed here while it
/// was on its way is kept too. With no connection: tried again later.
Future<void> _sync(PlanEntry entry, String player) async {
  if (_syncing.contains(entry.id)) {
    _again.add(entry.id);
    return;
  }
  _takeClubMembers(entry);
  final remote = felgaRemote();
  if (remote == null || !planList().any((e) => e.id == entry.id)) return;
  _syncing.add(entry.id);
  try {
    final me = await remote.me();
    _write(_meKey, me);
    var before = _copyOf(entry);
    final start = PlanBook.fromJson(before.book);
    var ready = false;
    if (start.password == null) {
      start.password = entry.password;
      ready = true;
    }
    // Going online the first time: its maker's name is their account's.
    if (before.rev == 0 && start.memberOf(me) == null) {
      final maker = start.members.where((m) => m.uid == null && m.name == player.trim()).firstOrNull;
      if (maker != null) {
        maker.uid = me;
        ready = true;
      }
    }
    if (ready) {
      before = before.withNow(book: start.toJson());
      _write(entry.storageKey, before.book);
      if (_bookId == entry.id) _book = start;
    }
    final after = await putOnline(remote, entry.password, before, kind: planKind);
    final nowEntry = planList().where((e) => e.id == entry.id).firstOrNull;
    if (nowEntry == null) return;
    // This phone's name thrown out on another phone: the Plan leaves this one
    // (as a Felgalizacija does), with a message, back to the menu.
    if (planTakenOut(before.book, after.book, me)) {
      _forget(nowEntry);
      final ctx = _ctx;
      if (ctx != null) {
        ctx.toast(nowEntry.name.isEmpty
            ? tr('You are no longer a member of the Plan.')
            : tr('You are no longer a member of the Plan {name}.', {'name': nowEntry.name}));
        if (web.document.querySelector('.screen.menu') != null || web.document.querySelector('.screen.plan') != null) {
          ctx.showPage(MenuPage.home);
        }
      }
      return;
    }
    final now = _copyOf(nowEntry);
    final book = now.book == before.book
        ? after.book
        : PlanBook.merged(PlanBook.fromJson(before.book), PlanBook.fromJson(now.book), PlanBook.fromJson(after.book))
            .toJson();
    final name = now.name == before.name ? after.name : now.name;
    _keepCopy(nowEntry, after.withNow(book: book, name: name));
    if (book != now.book || name != now.name) {
      if (_bookId == entry.id) _book = PlanBook.fromJson(book);
      _cameIn?.call();
    }
  } on Object {
    // No connection: tried again later.
  } finally {
    _syncing.remove(entry.id);
    if (_again.remove(entry.id)) Timer.run(() => _sync(entry, player));
  }
}

/// In a club: whoever is in its Felgalizacija (as this phone has it) and was
/// never brought into the Plan comes in now ([PlanBook.takeFelgaMembers]),
/// the open page drawn again.
bool _takeClubMembers(PlanEntry entry) {
  if (entry.password.isEmpty) return false;
  final felga = felgaList().where((e) => e.password == entry.password).firstOrNull;
  final text = felga == null ? null : _read(felga.storageKey);
  if (text == null) return false;
  final mine = _read(entry.storageKey);
  if (mine == null) return false; // no book of the Plan here (yet)
  final people = [for (final m in FelgaLedger.fromJson(text).members) (name: m.name, uid: m.uid)];
  final book = PlanBook.fromJson(mine);
  // Brought in, and anyone in it twice (brought in here as they joined
  // elsewhere) made one.
  final took = book.takeFelgaMembers(people);
  if (!book.oneEach() && !took) return false;
  _write(entry.storageKey, book.toJson());
  if (_bookId == entry.id) {
    _book = book;
    _cameIn?.call();
  }
  return true;
}

void _openPlan(ViewContext ctx, PlanEntry entry) {
  try {
    web.window.sessionStorage.setItem(_openKey, entry.id);
  } on Object {
    // The first one opens after a reload.
  }
  _book = null;
  _bookId = null;
  _planAdd = _PlanAdd.none;
  _openTerms.clear();
  _addingMember = false;
  _addingPoll = false;
  _openPoll = false;
  _editingTerm = null;
  _openHistory.clear();
  _fixingHistory.clear();
  ctx.showPage(MenuPage.plan);
}

/// Someone typed the club's [password] and this phone has no Plan with it:
/// the one online (null when none has it; it throws when it cannot be
/// reached), with the names nobody has taken. Its join (the name pressed, or
/// null: the player as a new name - or nothing, when this phone's account is
/// one of its members already) puts it on this phone; it is not opened.
Future<ClubPart?> planFind(ViewContext ctx, String password) async {
  final remote = felgaRemote();
  if (remote == null) return null;
  final found = await findFelga(remote, password, kind: planKind);
  if (found == null) return null;
  final me = await remote.me();
  _write(_meKey, me);
  final online = found.felga;
  final at = found.at == planKind.key(password) ? null : found.at;
  // On this phone already: under the club's older password (changed on
  // another phone, not heard of here yet), or joined meanwhile. Never added
  // once more.
  PlanEntry? had() =>
      planList().where((e) => e.password == password || (at != null && _copyOf(e).at == at)).firstOrNull;
  final book = PlanBook.fromJson(online.book);
  final mine = book.memberOf(me) != null;
  return (
    names: mine ? <String>[] : [for (final m in book.unsynced) m.name],
    taken: mine ? <String>[] : [for (final m in book.members) if (m.uid != null && m.uid != me) m.name],
    barred: const <String>{},
    mine: mine,
    here: had() != null,
    join: (String? name) {
      // Already here: it only takes this password (nothing in its log).
      if (had() case final entry?) {
        final now = PlanEntry(entry.id, entry.name, password);
        if (entry.password != password) _saveList([for (final e in planList()) e.id == entry.id ? now : e]);
        _sync(now, ctx.game.playerName);
        return;
      }
      if (!mine) {
        final member = name == null ? null : book.unsynced.where((m) => m.name == name).firstOrNull;
        final back = name == null ? null : book.members.where((m) => m.uid != null && m.name == name).firstOrNull;
        final who = ctx.game.playerName;
        if (member != null) {
          member.uid = me;
          book.note(who, 'clubAs', {'member': member.name});
        } else if (back != null) {
          book.moveTo(back.id, me); // back on a new phone
          book.note(who, 'moved', {'member': back.name});
        } else {
          book.add(book.freeName(who), uid: me);
          book.note(who, 'clubNew');
        }
      }
      final entry = PlanEntry(PlanBook.newId(), online.name, password);
      _saveList([...planList(), entry]);
      final copy = FelgaCopy(
          name: online.name, book: online.book, rev: online.rev, baseName: online.name, baseBook: online.book, at: at);
      _keepCopy(entry, copy.withNow(book: book.toJson()));
    },
  );
}

// -------------------------------------------------------------------- menu

/// Whether this phone still owes [entry] an answer - the training of the
/// week being agreed, or a match of the next 7 days (its button then glows).
bool _needsVote(PlanEntry entry, String player) {
  final book = PlanBook.fromJson(_read(entry.storageKey));
  final mine = _mine(book, player);
  if (mine == null) return false;
  return book.owesAnswer(mine.id, DateTime.now());
}

/// The menu's buttons for Plan: one for each ("Plan" and its name); one with
/// a training or match this week this phone has not answered glows. The
/// menu's one + adds one ([planNewPanel]).
List<MenuClubItem> buildPlanButtons(ViewContext ctx) {
  _ctx = ctx;
  planMendTwins(); // a club has one Plan
  final list = planList();
  final player = ctx.game.playerName;
  if (list.isNotEmpty && pushState() == PushState.on) _pushNow(player);
  for (final entry in list) {
    // what the others voted, for the glow - and the club's Felgalizacija
    // when this phone has not got it
    _sync(entry, player).then((_) =>
        clubFollowFelga(ctx, entry.id, onMenu: () => web.document.querySelector('.screen.menu') != null));
  }

  web.HTMLButtonElement planButton(PlanEntry entry) {
    late final web.HTMLButtonElement pressed;
    pressed = button('',
        cls: 'menu-btn felga-btn plan-btn${_needsVote(entry, player) ? ' needs-vote' : ''}',
        focusKey: 'plan-${entry.id}',
        ariaLabel: entry.name.isEmpty ? tr('Plan') : '${tr('Plan')} ${entry.name}',
        onPressed: (_) => pressThen(pressed, () {
              menuAdd = MenuAdd.none;
              _openPlan(ctx, entry);
            }))
      ..append(_planLines('')); // the club's name is the heading over it
    return pressed;
  }

  return [for (final entry in list) (club: entry.password, name: entry.name, button: planButton(entry))];
}

web.HTMLElement _planLines(String name, [web.HTMLElement? under]) => el('span', cls: 'felga-btn-lines', children: [
      el('span', cls: 'felga-btn-word', text: tr('Plan')),
      if (under != null) under else if (name.isNotEmpty) el('span', cls: 'felga-btn-name', text: name),
    ]);

/// A new Plan of a new club: [name], [password], its maker its first member.
/// Online once [planGoOnline] (so it can still be undone first).
PlanEntry planCreate(ViewContext ctx, String name, String password) {
  final entry = PlanEntry(PlanBook.newId(), name, password);
  _write(entry.storageKey, (PlanBook(password: password)..add(ctx.game.playerName)).toJson());
  _saveList([...planList(), entry]);
  return entry;
}

/// [entry], made a moment ago, as if it had never been made.
void planUnmake(PlanEntry entry) {
  _saveList([
    for (final e in planList())
      if (e.id != entry.id) e
  ]);
  _write(entry.storageKey, null);
}

/// [entry] online, so its password lets others in (unless it was undone).
void planGoOnline(PlanEntry entry, String player) {
  if (planList().any((e) => e.id == entry.id)) _sync(entry, player);
}

/// A Plan on this phone twice ([twinsIn]: joined once more when the club's
/// password changed on another phone): one of it goes. The one kept gets
/// the newest password, and what a twin had that is not online yet; open,
/// the one kept is. Online nothing changes. Before the menu's buttons are
/// made.
void planMendTwins() {
  final list = planList();
  if (list.length < 2) return;
  final copies = [for (final e in list) _copyOf(e)];
  final parts = twinsIn([for (final (i, e) in list.indexed) (password: e.password, at: copies[i].at, rev: copies[i].rev)]);
  for (final part in parts) {
    final kept = list[part.keep];
    var book = copies[part.keep].book;
    for (final t in part.twins) {
      final twin = copies[t], base = twin.baseBook;
      // Changed on this phone and not online yet: in the one kept.
      if (twin.rev > 0 && base != null && twin.book != base) {
        book = PlanBook.merged(PlanBook.fromJson(base), PlanBook.fromJson(twin.book), PlanBook.fromJson(book)).toJson();
      }
      var wasOpen = false;
      try {
        wasOpen = web.window.sessionStorage.getItem(_openKey) == list[t].id;
      } on Object {
        // The menu shows anyway.
      }
      _forget(list[t]);
      _write(_placeOrderKey(list[t].id), null);
      if (wasOpen) {
        try {
          web.window.sessionStorage.setItem(_openKey, kept.id);
        } on Object {
          // The menu shows anyway.
        }
      }
    }
    if (book != copies[part.keep].book) {
      _write(kept.storageKey, book);
      if (_bookId == kept.id) _book = null;
    }
    if (part.password != kept.password) {
      _saveList([for (final e in planList()) e.id == kept.id ? PlanEntry(e.id, e.name, part.password) : e]);
    }
  }
}

// -------------------------------------------------------------------- page

String _dayName(int weekday) => switch (weekday) {
      1 => tr('Monday'),
      2 => tr('Tuesday'),
      3 => tr('Wednesday'),
      4 => tr('Thursday'),
      5 => tr('Friday'),
      6 => tr('Saturday'),
      _ => tr('Sunday'),
    };

String _dayShort(int weekday) => switch (weekday) {
      1 => tr('Mon'),
      2 => tr('Tue'),
      3 => tr('Wed'),
      4 => tr('Thu'),
      5 => tr('Fri'),
      6 => tr('Sat'),
      _ => tr('Sun'),
    };

String _two(int n) => n.toString().padLeft(2, '0');

/// "Tuesday 01.12. · 19:00".
String _when(DateTime start) => '${_dayName(start.weekday)} ${_two(start.day)}.${_two(start.month)}. · '
    '${_two(start.hour)}:${_two(start.minute)}';

/// A line of a list of who (Answers, the History): "[word]:" - its colon
/// under the colons of the lines above - and the [names] after it; a long
/// row goes on under its names. [grey]: those who did not answer or come.
void _addWho(web.HTMLElement list, String word, List<String> names, {bool grey = false}) {
  final none = grey ? ' plan-none' : '';
  list
    ..append(el('span', cls: 'plan-names-word$none', text: '$word:'))
    ..append(el('span', cls: 'plan-who$none', text: names.join(', ')));
}

/// A card's boxes (to change it) come in under its head: the box grows from
/// nothing to its height, what is under it - the card's own border too -
/// gliding down with it; what is not yet uncovered is cut off, so nothing of
/// it lies over the rest ([glide] false: there at once).
void _openEdit(web.HTMLElement editBox, web.HTMLElement inner, {required bool glide}) {
  editBox.append(el('div', cls: 'plan-edit-clip', children: [inner]));
  if (!glide) {
    editBox.classList
      ..add('open')
      ..add('shown');
    return;
  }
  web.window.requestAnimationFrame(((num _) {
    editBox.getBoundingClientRect(); // drawn shut first
    editBox.classList.add('open');
    Timer(const Duration(milliseconds: 420), () {
      if (editBox.classList.contains('open')) editBox.classList.add('shown');
    });
  }).toJS);
}

/// The same backwards: the box shrinks to nothing and fades, what is under
/// it gliding up; then it is emptied.
void _shutEdit(web.HTMLElement editBox) {
  editBox.classList
    ..remove('shown')
    ..remove('open');
  Timer(const Duration(milliseconds: 420), () {
    if (!editBox.classList.contains('open')) editBox.textContent = '';
  });
}

/// A card's top right corner: in how many days it is ("3" over "days"), or
/// "Today".
web.HTMLElement _daysLeft(DateTime start, DateTime now) {
  final days = planDaysUntil(start, now);
  return el('span', cls: 'plan-days-left', children: [
    if (days <= 0)
      el('span', cls: 'plan-days-today', text: tr('Today'))
    else ...[
      el('span', cls: 'plan-days-n', text: '$days'),
      el('span', cls: 'plan-days-word', text: trn(days, 'day', 'days')),
    ],
  ]);
}

/// "Tuesday 24.11.".
String _day(DateTime start) => '${_dayName(start.weekday)} ${_two(start.day)}.${_two(start.month)}.';

/// A match as the log keeps it: when (and where) it is.
Map<String, String> _matchArgs(PlanMatch match) =>
    {'at': _iso(match.date, match.time), 'match': '1', if (match.place.isNotEmpty) 'place': match.place};

/// "2026-12-08" and "19:00" as one time the log keeps (as written, when it
/// is not one).
String _iso(String date, String time) => DateTime.tryParse('$date $time')?.toIso8601String() ?? '$date $time';

/// Whether each day of the Plan's log is open (by its date).
final Map<String, bool> _planLogOpen = {};

/// One line of the Plan's log in words: "Riko: training Tuesday 08.12. ·
/// 19:00 - Yes". The days and answers in the language on now.
String _planLogText(FelgaLogEntry entry) {
  final a = entry.args;
  final who = entry.who;
  final at = DateTime.tryParse(a['at'] ?? '');
  final when = at == null ? (a['at'] ?? '') : _when(at);
  String weekOf(String? monday) {
    final day = DateTime.tryParse(monday ?? '');
    return day == null ? (monday ?? '') : '${_two(day.day)}.${_two(day.month)}.';
  }

  final weekday = int.tryParse(a['weekday'] ?? '');
  final day = weekday == null || weekday < 1 || weekday > 7 ? '' : _dayName(weekday);
  final match = a['match'] == '1';
  final answer = PlanVote.values.where((v) => v.code == a['answer']).firstOrNull;
  // What was picked in When training?: a day with its date, "Can't that
  // week", or a time or place as it was written.
  String picked() {
    final monday = DateTime.tryParse(a['week'] ?? '');
    if (a['cant'] == '1') return tr("Can't that week");
    if (monday != null && weekday != null && weekday >= 1 && weekday <= 7) {
      final date = DateTime(monday.year, monday.month, monday.day + weekday - 1);
      return '${_dayShort(weekday)} ${_two(date.day)}.${_two(date.month)}.';
    }
    return a['what'] ?? '';
  }

  return switch (entry.what) {
    'vote' when match => tr('{who}: match {when} - {answer}',
        {'who': who, 'when': when, 'answer': answer == null ? '?' : _voteWord(answer)}),
    'vote' => tr('{who}: training {when} - {answer}',
        {'who': who, 'when': when, 'answer': answer == null ? '?' : _voteWord(answer)}),
    'late' when a['answer'] == 'y' => tr('{who}: late to the training {when}', {'who': who, 'when': when}),
    'late' => tr('{who}: not late to the training {when} after all', {'who': who, 'when': when}),
    'pick' when a['food'] == '1' => tr('{who}: food {what} ✓', {'who': who, 'what': a['what'] ?? ''}),
    'unpick' when a['food'] == '1' => tr('{who}: food {what} ✗', {'who': who, 'what': a['what'] ?? ''}),
    'pick' => tr('{who}: When training? (week of {date}) {what} ✓',
        {'who': who, 'date': weekOf(a['week']), 'what': picked()}),
    'unpick' => tr('{who}: When training? (week of {date}) {what} ✗',
        {'who': who, 'date': weekOf(a['week']), 'what': picked()}),
    'deletePick' => tr('{who}: deleted {what}', {'who': who, 'what': a['what'] ?? ''}),
    'addWeekly' => tr('{who}: added a weekly training ({day}, {time})', {'who': who, 'day': day, 'time': a['time'] ?? ''}),
    'editWeekly' =>
      tr('{who}: changed the weekly training to {day}, {time}', {'who': who, 'day': day, 'time': a['time'] ?? ''}),
    'deleteWeekly' =>
      tr('{who}: deleted the weekly training ({day}, {time})', {'who': who, 'day': day, 'time': a['time'] ?? ''}),
    'addTraining' => tr('{who}: set up the training of {when}', {'who': who, 'when': when}),
    'editTraining' => tr('{who}: moved the training to {when}', {'who': who, 'when': when}),
    'deleteTraining' => tr('{who}: deleted the training of {when}', {'who': who, 'when': when}),
    'addMatch' => tr('{who}: added the match of {when}', {'who': who, 'when': when}),
    'editMatch' => tr('{who}: moved the match to {when}', {'who': who, 'when': when}),
    'deleteMatch' => tr('{who}: deleted the match of {when}', {'who': who, 'when': when}),
    'food' => tr('{who}: added the food {name} for the match of {when}', {'who': who, 'name': a['name'] ?? '', 'when': when}),
    'addPlace' => tr('{who}: added the place {name}', {'who': who, 'name': a['name'] ?? ''}),
    'addTime' => tr('{who}: added the time {time}', {'who': who, 'time': a['time'] ?? ''}),
    'noTraining' => tr('{who}: no training in the week of {date}', {'who': who, 'date': weekOf(a['week'])}),
    'training' => tr('{who}: training after all in the week of {date}', {'who': who, 'date': weekOf(a['week'])}),
    'came' when match => tr('{who}: confirmed who came to the match of {when}: {names}',
        {'who': who, 'when': when, 'names': (a['names'] ?? '').isEmpty ? '-' : a['names']!}),
    'came' => tr('{who}: confirmed who came to the training of {when}: {names}',
        {'who': who, 'when': when, 'names': (a['names'] ?? '').isEmpty ? '-' : a['names']!}),
    'historyDelete' when match => tr('{who}: took the match of {when} out of the history', {'who': who, 'when': when}),
    'historyDelete' => tr('{who}: took the training of {when} out of the history', {'who': who, 'when': when}),
    'count' => tr('{who}: changed the count of {member}', {'who': who, 'member': a['member'] ?? ''}),
    'add' => tr('{who}: added {member}', {'who': who, 'member': a['member'] ?? ''}),
    'remove' => tr('{who}: threw {member} out', {'who': who, 'member': a['member'] ?? ''}),
    'rename' => tr('{who}: renamed {from} to {to}', {'who': who, 'from': a['from'] ?? '', 'to': a['to'] ?? ''}),
    'clubAs' => tr('{who}: joined the club as {member}', {'who': who, 'member': a['member'] ?? ''}),
    'clubNew' => tr('{who}: joined the club as a new member', {'who': who}),
    'moved' => tr('{who}: is {member} again, on a new phone', {'who': who, 'member': a['member'] ?? ''}),
    'password' => tr('{who}: changed the password', {'who': who}),
    'leave' => tr('{who}: left', {'who': who}),
    _ => '$who: ${entry.what}',
  };
}

String _voteWord(PlanVote vote) => switch (vote) {
      PlanVote.yes => tr('Yes'),
      PlanVote.no => tr('No'),
      PlanVote.maybe => tr('Maybe'),
      PlanVote.ifNeeded => tr('I come if people are missing'),
    };

/// The order this phone put the places of When training? in (their ids).
String _placeOrderKey(String id) => 'dartle.plan-place-order.$id';

List<String> _placeOrderOf(PlanEntry entry) {
  try {
    return (jsonDecode(_read(_placeOrderKey(entry.id)) ?? '[]') as List<Object?>).cast<String>();
  } on Object {
    return [];
  }
}

/// What the + under "This week" has open.
enum _PlanAdd { none, choose, training, match }

_PlanAdd _planAdd = _PlanAdd.none;

/// The terms whose answers are open (by term key), kept while it is drawn again.
final Set<String> _openTerms = {};

/// The training or match whose boxes are open (to change it), by term key.
String? _editingTerm;
bool _slideEdit = false;

/// The card whose boxes were open when another's head was pressed: drawn
/// open once more, then glides shut (not gone at once).
String? _shutEditTerm;

/// Whether the line for a new member is open (under Attendance).
bool _addingMember = false;

/// Under "When training?": whether the line for a new place is open (an X
/// by every place), and whether who picked what is open.
bool _addingPoll = false;
bool _openPoll = false;

/// The home matches whose + under Food is open (by match id).
final Set<String> _addingFood = {};

/// The lines of the History open (by term key), and those being ticked anew.
final Set<String> _openHistory = {};
final Set<String> _fixingHistory = {};

/// The Plan open: this week's trainings and matches, each with this phone's
/// answer (Yes / No / Maybe, and to a match I come if people are missing)
/// and everyone's - held long, they jiggle and can
/// be put in another order;
/// the trainings of every week; the matches; who came (confirmed after each)
/// and how often everyone came; the members; Leave Plan.
web.HTMLElement buildPlanScreen(ViewContext ctx) {
  _ctx = ctx;
  final entry = _open;
  if (entry == null) {
    Timer.run(() => ctx.showPage(MenuPage.home));
    return el('main', cls: 'screen felga plan');
  }
  _player = ctx.game.playerName;
  // Told things on this phone: its address on its member here too (a Plan
  // joined since, say).
  if (pushState() == PushState.on) _pushNow(_player);
  // Its password as it is now (it changes), and whether it is a club's.
  String passwordNow() => planList().where((e) => e.id == entry.id).firstOrNull?.password ?? entry.password;
  bool inClub() => clubHas(passwordNow());
  final body = el('div', cls: 'plan-body');
  late final web.HTMLElement screen;

  void changed() {
    final book = _bookOf(entry);
    _write(entry.storageKey, book.toJson());
    _syncSoon();
  }

  // A line in the log of changes (at the foot), by this phone's name in it.
  void note(String what, [Map<String, String> args = const {}]) {
    final book = _bookOf(entry);
    book.note(_mine(book, _player)?.name ?? _player, what, args);
  }

  late final void Function() draw;

  // The places of When training?, once held long: they jiggle and can be
  // moved (the order kept on this phone).
  TabReorder? placeMoves;

  // Under "This week": a + - pressed, "Training" and "Match" come out under
  // it; one of them pressed, the + turns into an X and its box comes in
  // their place (a day and a time / a date and a time, then Add). The X
  // takes it away.
  web.HTMLElement addPart(PlanBook book, DateTime now) {
    final area = el('div', cls: 'felga-join plan-add-area');
    late final web.HTMLButtonElement plus;
    // An X while anything is open under it (the choice too).
    void showX() {
      final x = _planAdd != _PlanAdd.none;
      plus.classList.toggle('open', x);
      plus
        ..setAttribute('aria-expanded', '$x')
        ..setAttribute('aria-label', x ? tr('Close') : tr('Add'));
    }

    web.HTMLElement trainingBox() {
      final f = _trainingFields();
      return el('div', cls: 'plan-add', children: [
        f.days,
        f.time,
        f.place,
        button(tr('Add training'), cls: 'cta plan-add-btn', onPressed: (_) {
          if (f.time.value.isEmpty) return;
          book.slots
              .add(PlanSlot(id: PlanBook.newId(), weekday: f.day(), time: f.time.value, place: f.place.value.trim()));
          note('addWeekly', {'weekday': '${f.day()}', 'time': f.time.value});
          _planAdd = _PlanAdd.none;
          changed();
          draw();
        }),
      ]);
    }

    web.HTMLElement matchBox() {
      final next = nextMatch(book, now);
      final f = _matchFields(date: next.date, time: next.time, min: planDate(now));
      // The round after the last one typed in, to start with.
      final last = book.matches.map((m) => m.round ?? 0).fold(0, math.max);
      final round = _roundInput(last > 0 && last < 99 ? last + 1 : null);
      return el('div', cls: 'plan-add', children: [
        el('div', cls: 'plan-add-row', children: [f.date, f.time, round]),
        f.place,
        button(tr('Add match'), cls: 'cta plan-add-btn', onPressed: (_) {
          if (f.date.value.isEmpty || f.time.value.isEmpty) return;
          final match =
              PlanMatch(id: PlanBook.newId(), date: f.date.value, time: f.time.value, place: f.place.value.trim(), round: _roundOf(round));
          book.matches.add(match);
          note('addMatch', _matchArgs(match));
          _planAdd = _PlanAdd.none;
          changed();
          draw();
          // A time gone by: it went straight to the History - said, so it is
          // not looked for in vain.
          if (!book.upcoming(DateTime.now()).any((t) => t.key == 'm:${match.id}')) {
            ctx.toast(tr('This match has already begun: it is in the History at the bottom.'));
          }
        }),
      ]);
    }

    late final void Function(_PlanAdd what, {bool slide}) show;
    void pick(_PlanAdd what) {
      _planAdd = what;
      showX();
      show(what);
    }

    web.HTMLElement boxFor(_PlanAdd what) => switch (what) {
          _PlanAdd.choose => el('div', cls: 'menu-add-choice', children: [
              button(tr('Training'), cls: 'felga-add-words', onPressed: (_) => pick(_PlanAdd.training)),
              button(tr('Match'), cls: 'felga-add-words', onPressed: (_) => pick(_PlanAdd.match)),
            ]),
          _PlanAdd.training => trainingBox(),
          _PlanAdd.match => matchBox(),
          _PlanAdd.none => el('div'),
        };

    // A new part comes in where the old one was (taken away at once, so the
    // two never lie over each other); with nothing new, the old one glides away.
    show = (_PlanAdd what, {bool slide = true}) {
      final old = area.firstElementChild;
      final swap = old != null && what != _PlanAdd.none;
      if (old != null) {
        if (slide && what == _PlanAdd.none) {
          felgaSlideShut(old as web.HTMLElement);
        } else {
          old.remove();
        }
      }
      if (what == _PlanAdd.none) return;
      final box = boxFor(what);
      area.append(box);
      if (swap) {
        box.classList.add('add-fade-in');
      } else if (slide) {
        felgaSlideOpen(box);
      }
    };
    plus = button('',
        cls: 'menu-plus turning-plus plan-plus',
        focusKey: 'plan-add',
        ariaLabel: tr('Add'),
        attrs: {'aria-expanded': 'false'}, onPressed: (_) {
      _planAdd = _planAdd == _PlanAdd.none ? _PlanAdd.choose : _PlanAdd.none;
      showX();
      show(_planAdd);
    })
      ..append(svg('svg', cls: 'felga-plus', attrs: {
        'viewBox': '0 0 24 24',
        'aria-hidden': 'true'
      }, children: [
        svg('path', attrs: {'d': 'M12 3 V21 M3 12 H21'}),
      ]));
    showX();
    if (_planAdd != _PlanAdd.none) show(_planAdd, slide: false);
    return el('div', cls: 'plan-add-part', children: [plus, area]);
  }

  draw = () {
    // Opened from a notification: to what it is about, once it is drawn.
    Timer(const Duration(milliseconds: 50), _goToNow);
    final book = _bookOf(entry);
    final mine = _mine(book, _player);
    final now = DateTime.now();
    final byName = [...book.members]..sort((a, b) => nameOrder(a.name, b.name));
    body.textContent = '';

    // A day, a time, a place or a food to pick: its word (a day: its date
    // under it) and how many picked it.
    web.HTMLButtonElement pickChip(String word, String key,
        {bool past = false, String cls = 'chip plan-pick', String? under}) {
      final on = mine != null && book.picked(key, mine.id);
      final count = book.pickers(key).length;
      final chip = button('',
          cls: '$cls${on ? ' selected' : ''}${past ? ' past' : ''}',
          attrs: {'aria-pressed': '$on', if (past || mine == null) 'disabled': ''}, onPressed: (_) {
        if (mine == null || past) return;
        book.pick(key, mine.id, !on);
        // A day or "Can't this week" kept as what it is, so the log words it
        // in the language on when it is read.
        final parts = key.split(':');
        final weekday = parts.length == 3 && parts[2].startsWith('d') ? int.tryParse(parts[2].substring(1)) : null;
        note(on ? 'unpick' : 'pick', {
          'what': word,
          if (key.startsWith('f:')) 'food': '1',
          if (key.startsWith('w:')) 'week': parts[1],
          if (weekday != null) 'weekday': '$weekday',
          if (parts.length == 3 && parts[2] == 'x') 'cant': '1',
        });
        changed();
        draw();
      })
        ..append(el('span', text: word));
      if (under != null) chip.append(el('span', cls: 'plan-pick-date', text: under));
      return chip..append(el('span', cls: 'plan-pick-count', text: '$count'));
    }

    // The times, the places and the food: a line each, kept until its X
    // (asked first) - pressed, picked or not, how many picked it on its
    // right. Under each list a + for a new one.
    web.HTMLElement pickLine(String word, String key,
            {int? index,
            required String deleteLabel,
            required String deleteQuestion,
            required void Function() delete}) =>
        el('div', cls: 'plan-pick-line', attrs: {if (index != null) 'data-i': '$index'}, children: [
          pickChip(word, key, cls: 'plan-pick plan-pick-row'),
          _cross(deleteLabel, () {
            felgaAsk(deleteQuestion, () {
              delete();
              note('deletePick', {'what': word});
              changed();
              draw();
            });
          }),
        ]);

    web.HTMLElement plusPart(
        {required String focusKey,
        required String label,
        required bool open,
        required void Function(bool open) onOpen,
        required web.HTMLElement Function(web.HTMLElement box) line}) {
      final box = el('div', cls: 'plan-member-box');
      final part = el('div', cls: 'plan-member-part plan-poll-plus', children: [
        felgaTurningPlus(
          cls: 'menu-plus plan-plus',
          focusKey: focusKey,
          open: open,
          openLabel: tr('Close'),
          closedLabel: label,
          onToggle: (now) {
            onOpen(now);
            if (now) {
              felgaSlideOpen(line(box));
            } else {
              final inner = box.firstElementChild;
              if (inner != null) felgaSlideShut(inner as web.HTMLElement);
            }
          },
        ),
        box,
      ]);
      if (open) line(box);
      return part;
    }

    // Food, under the answers to a match: at home ("Doma", "Domaća", "PK
    // Quattro") what we order - each pressed, picked or not, how many
    // picked it; a + under them for more (and an X by each). Anywhere
    // else: "They treat us."
    web.HTMLElement? foodPart(PlanMatch match) {
      final home = planAtHome(match.place);
      if (home == null) return null;
      final part = el('div', cls: 'plan-food', children: [
        el('p', cls: 'plan-term-title plan-food-label', text: tr('Food')),
      ]);
      if (!home) return part..append(el('p', cls: 'hint plan-food-hint', text: tr('They treat us.')));
      final foods = book.foodOf(match.id);
      if (foods.isEmpty) part.append(el('p', cls: 'hint plan-food-hint', text: tr('No food yet: add some with the +.')));
      final list = el('div',
          cls: 'plan-pick-list plan-food-list${_addingFood.contains(match.id) ? ' editing' : ''}',
          children: [
            for (final f in foods)
              pickLine(f.name, PlanBook.foodKey(f.id),
                  deleteLabel: tr('Delete the food {name}', {'name': f.name}),
                  deleteQuestion: tr('Delete {name} from the food?', {'name': f.name}),
                  delete: () => book.foods.removeWhere((x) => x.id == f.id)),
          ]);
      return part
        ..append(list)
        ..append(plusPart(
            focusKey: 'plan-food-${match.id}',
            label: tr('Add food'),
            open: _addingFood.contains(match.id),
            onOpen: (open) {
              if (open) {
                _addingFood.add(match.id);
              } else {
                _addingFood.remove(match.id);
              }
              list.classList.toggle('editing', open);
            },
            line: (box) {
              final name = felgaNameLine(
                label: tr('Food'),
                room: () => web.window.innerWidth - 190.0,
                onConfirm: (typed) {
                  book.foods.add(PlanFood(id: PlanBook.newId(), match: match.id, name: typed.trim()));
                  note('food', {..._matchArgs(match), 'name': typed.trim()});
                  changed();
                  draw();
                },
              );
              final inner =
                  el('div', cls: 'plan-new-member', children: [el('p', cls: 'hint', text: tr('Add food')), name.line]);
              box.append(inner);
              name.fit();
              return inner;
            }));
    }

    // The boxes to change a match (date, time, address) or a training of
    // every week (day, time, address), then Save; under it, small, Delete
    // (asked first).
    web.HTMLElement deleteLink(String word, String question, void Function() delete) =>
        el('div', cls: 'plan-delete-row', children: [
          button(word, cls: 'felga-change-pass plan-delete', onPressed: (_) {
            felgaAsk(question, () {
              delete();
              _editingTerm = null;
              changed();
              draw();
            });
          }),
        ]);

    web.HTMLElement editor(PlanTerm term) {
      final match = book.matchOf(term);
      final slot = book.slotOf(term);
      if (match != null) {
        final f = _matchFields(date: match.date, time: match.time, place: match.place);
        final round = _roundInput(match.round);
        return el('div', cls: 'plan-add plan-edit', children: [
          el('div', cls: 'plan-add-row', children: [f.date, f.time, round]),
          f.place,
          button(tr('Save'), cls: 'cta plan-add-btn', onPressed: (_) {
            if (f.date.value.isEmpty || f.time.value.isEmpty) return;
            match
              ..date = f.date.value
              ..time = f.time.value
              ..place = f.place.value.trim()
              ..round = _roundOf(round);
            note('editMatch', _matchArgs(match));
            _editingTerm = null;
            changed();
            draw();
          }),
          deleteLink(tr('Delete match'), tr('Delete the match of {day}?', {'day': _day(term.start)}),
              () {
            note('deleteMatch', _matchArgs(match));
            book
              ..matches.removeWhere((m) => m.id == match.id)
              ..foods.removeWhere((f) => f.match == match.id);
          }),
        ]);
      }
      final once = slot?.only;
      if (slot != null && once != null) {
        // A training of one day alone (made from When training?).
        final f = _matchFields(date: once, time: slot.time, place: slot.place);
        return el('div', cls: 'plan-add plan-edit', children: [
          el('div', cls: 'plan-add-row', children: [f.date, f.time]),
          f.place,
          button(tr('Save'), cls: 'cta plan-add-btn', onPressed: (_) {
            final day = DateTime.tryParse(f.date.value);
            if (day == null || f.time.value.isEmpty) return;
            slot
              ..only = f.date.value
              ..since = f.date.value
              ..weekday = day.weekday
              ..time = f.time.value
              ..place = f.place.value.trim();
            note('editTraining', {'at': _iso(f.date.value, f.time.value)});
            _editingTerm = null;
            changed();
            draw();
          }),
          deleteLink(tr('Delete training'), tr('Delete the training of {day}?', {'day': _day(term.start)}), () {
            note('deleteTraining', {'at': term.start.toIso8601String()});
            book.slots.removeWhere((s) => s.id == slot.id);
          }),
        ]);
      }
      if (slot != null) {
        final f = _trainingFields(day: slot.weekday, time: slot.time, place: slot.place);
        return el('div', cls: 'plan-add plan-edit', children: [
          el('p', cls: 'hint plan-edit-hint', text: tr('This changes the training of every week.')),
          f.days,
          f.time,
          f.place,
          button(tr('Save'), cls: 'cta plan-add-btn', onPressed: (_) {
            if (f.time.value.isEmpty) return;
            slot
              ..weekday = f.day()
              ..time = f.time.value
              ..place = f.place.value.trim();
            note('editWeekly', {'weekday': '${f.day()}', 'time': f.time.value});
            _editingTerm = null;
            changed();
            draw();
          }),
          deleteLink(
              tr('Delete training'),
              tr('Delete the training on {day} at {time}? It is gone from every week.',
                  {'day': _dayName(slot.weekday), 'time': slot.time}), () {
            note('deleteWeekly', {'weekday': '${slot.weekday}', 'time': slot.time});
            book.slots.removeWhere((s) => s.id == slot.id);
          }),
        ]);
      }
      return el('div');
    }

    // This week: each
    // training and match of the next 7 days and every match after them
    // ([PlanBook.upcoming]), soonest first, the matches always above the
    // trainings. One that has begun stays here all its day, "Today" in its
    // corner; it is in the History at the bottom as well, to confirm who came.
    final terms = planMatchesFirst(book.upcoming(now));
    // No title: the cards, then under them the + (Training / Match), above
    // the line to When training?.
    if (terms.isEmpty) {
      body.append(el('p', cls: 'hint plan-empty', text: tr('No training or match in the next 7 days.')));
    }
    final week = el('div', cls: 'plan-week');
    if (terms.isNotEmpty) body.append(week);
    placeMoves?.cancel(); // the old places are gone
    // A head just pressed: its boxes glide open (once).
    final slideEdit = _slideEdit, shutTerm = _shutEditTerm;
    _shutEditTerm = null;
    _slideEdit = false;
    for (final (index, term) in terms.indexed) {
      // Its head in the middle - Match / Training, the day and time, the
      // address - pressed, the boxes to change them glide open under it.
      final place = book.placeOf(term);
      final editing = _editingTerm == term.key;
      final editBox = el('div', cls: 'plan-edit-box');
      late final web.HTMLButtonElement head;
      head = button('', cls: 'plan-term-head', attrs: {'aria-expanded': '$editing'}, onPressed: (_) {
        if (_editingTerm == term.key) {
          _editingTerm = null;
          head.setAttribute('aria-expanded', 'false');
          _shutEdit(editBox);
          return;
        }
        _shutEditTerm = _editingTerm;
        _editingTerm = term.key;
        _slideEdit = true;
        draw();
      })
        ..append(el('span', cls: 'plan-term-title', children: [
          el('span', text: term.match ? tr('Match') : tr('Training')),
        ]))
        ..append(_roundCorner(book.matchOf(term)?.round))
        ..append(_daysLeft(term.start, now))
        ..append(el('span', cls: 'plan-when', text: _when(term.start)))
        ..append(place.isEmpty
            ? el('span', cls: 'plan-place-line empty', text: tr('Add an address'))
            : el('span', cls: 'plan-place-line', text: place));
      final card = el('div',
          cls: 'plan-term${term.match ? ' match' : ' agreed'}${term.start.isBefore(now) ? ' now' : ''}',
          attrs: {'data-i': '$index', 'data-at': term.key},
          children: [head, editBox]);
      if (editing) {
        _openEdit(editBox, editor(term), glide: slideEdit);
      } else if (term.key == shutTerm) {
        _openEdit(editBox, editor(term), glide: false);
        web.window.requestAnimationFrame(((num _) => _shutEdit(editBox)).toJS);
      }
      // A training here is agreed (the voting is in When training?): one
      // answer, "Coming" (with how many come), and its Answers. Whoever
      // picked its day for its week in When training? comes already, until
      // they take it back.
      if (!term.match) {
        if (mine != null) {
          final coming = book.comesTo(term, mine.id);
          final count = book.members.where((m) => book.comesTo(term, m.id)).length;
          card.append(el('div', cls: 'plan-votes one', children: [
            button('',
                cls: 'plan-vote plan-vote-counted${coming ? ' on' : ''}',
                attrs: {'aria-pressed': '$coming'}, onPressed: (_) {
              book.vote(term.key, mine.id, coming ? PlanVote.no : PlanVote.yes);
              if (coming && book.isLate(term.key, mine.id)) book.setLate(term.key, mine.id, false); // not coming: not late
              note('vote', {'at': term.start.toIso8601String(), 'answer': (coming ? PlanVote.no : PlanVote.yes).code});
              changed();
              draw();
            })
              ..append(el('span', text: tr("I'm coming")))
              ..append(el('span', cls: 'plan-pick-count', text: '$count')),
            // Under it "I'm late": everyone else coming is told by a
            // notification (once); pressed again, taken back. Late, you come.
            () {
              final late = book.isLate(term.key, mine.id);
              return button(tr("I'm late"),
                  cls: 'plan-vote plan-late${late ? ' on' : ''}',
                  attrs: {'aria-pressed': '$late'}, onPressed: (_) {
                book.setLate(term.key, mine.id, !late);
                if (!late && !coming) book.vote(term.key, mine.id, PlanVote.yes);
                note('late', {'at': term.start.toIso8601String(), 'answer': late ? 'n' : 'y'});
                changed();
                draw();
                if (!late) ctx.toast(tr('Everyone coming will be told you are late.'));
              });
            }(),
          ]));
        } else {
          card.append(el('p', cls: 'hint', text: tr('Only members can answer.')));
        }
        final open = _openTerms.contains(term.key);
        final names = el('div', cls: 'plan-names plan-name-grid');
        if (open) {
          final come = <String>[], not = <String>[], none = <String>[];
          for (final m in byName) {
            if (book.comesTo(term, m.id)) {
              come.add(book.isLate(term.key, m.id) ? tr('{name} (late)', {'name': m.name}) : m.name);
            } else if (book.notComing(term, m.id)) {
              not.add(m.name);
            } else {
              none.add(m.name);
            }
          }
          if (come.isNotEmpty) _addWho(names, tr('Coming'), come);
          if (not.isNotEmpty) _addWho(names, tr('Not coming'), not);
          if (none.isNotEmpty) _addWho(names, tr('No answer'), none, grey: true);
        }
        card.append(el('div', cls: 'plan-corner', children: [
          button(tr('Answers'), cls: 'plan-answers${open ? ' open' : ''}', attrs: {'aria-expanded': '$open'},
              onPressed: (_) {
            if (!_openTerms.remove(term.key)) _openTerms.add(term.key);
            draw();
          }),
        ]));
        if (open) card.append(names);
        week.append(card);
        continue;
      }
      final answers = PlanVote.to(match: term.match);
      if (mine != null) {
        final my = book.voteOf(term.key, mine.id);
        // Each answer with how many gave it on its right, as on the picks
        // of When training?.
        int given(PlanVote vote) => book.members.where((m) => book.voteOf(term.key, m.id) == vote).length;
        card.append(el('div', cls: 'plan-votes${answers.length > 3 ? ' four' : ''}', children: [
          for (final vote in answers)
            button('',
                cls: 'plan-vote plan-vote-counted${my == vote ? ' on' : ''}',
                attrs: {'aria-pressed': '${my == vote}'}, onPressed: (_) {
              book.vote(term.key, mine.id, vote);
              note('vote', {'at': term.start.toIso8601String(), 'answer': vote.code, if (term.match) 'match': '1'});
              changed();
              draw();
            })
              ..append(el('span', text: _voteWord(vote)))
              ..append(el('span', cls: 'plan-pick-count', text: '${given(vote)}')),
        ]));
      } else {
        card.append(el('p', cls: 'hint', text: tr('Only members can answer.')));
      }
      final match = book.matchOf(term);
      final food = match == null ? null : foodPart(match);
      if (food != null) card.append(food);
      // Answers, at the foot in the middle of the right half: pressed, who
      // answered what, and who has not answered yet.
      final open = _openTerms.contains(term.key);
      final names = el('div', cls: 'plan-names plan-name-grid');
      if (open) {
        final byVote = {for (final v in answers) v: <String>[]};
        final none = <String>[];
        for (final m in byName) {
          final v = book.voteOf(term.key, m.id);
          if (v == null || !answers.contains(v)) {
            none.add(m.name);
          } else {
            byVote[v]!.add(m.name);
          }
        }
        for (final v in answers) {
          if (byVote[v]!.isNotEmpty) _addWho(names, _voteWord(v), byVote[v]!);
        }
        // Who picked which food (a home match).
        if (match != null && planAtHome(match.place) == true) {
          for (final f in book.foodOf(match.id)) {
            final who = [for (final m in book.pickers(PlanBook.foodKey(f.id))) m.name]..sort(nameOrder);
            if (who.isNotEmpty) _addWho(names, f.name, who);
          }
        }
        if (none.isNotEmpty) _addWho(names, tr('No answer'), none, grey: true);
      }
      card.append(el('div', cls: 'plan-corner', children: [
        button(tr('Answers'), cls: 'plan-answers${open ? ' open' : ''}', attrs: {'aria-expanded': '$open'},
            onPressed: (_) {
          if (!_openTerms.remove(term.key)) _openTerms.add(term.key);
          draw();
        }),
      ]));
      if (open) card.append(names);
      week.append(card);
    }

    // When training?: for this week or the next (one choice for everyone),
    // each day of that week and each place - pressed, this phone's member
    // picks it (or not) and the number by it is how many did. Under the
    // places a + (pressed: the line for a new place, an X by every place);
    // Answers, in the corner: who picked what.
    final monday = book.pollMonday(now);
    final thisMonday = planMonday(now);
    final today = DateTime(now.year, now.month, now.day);
    body
      ..append(addPart(book, now))
      ..append(felgaArrow())
      ..append(el('h3', cls: 'felga-title', text: tr('When training?'), attrs: {'data-at': 'poll'}));
    final poll = el('div', cls: 'plan-poll');
    body.append(poll);
    poll.append(el('div', cls: 'plan-votes two', children: [
      for (final (word, week) in [
        (tr('This week'), thisMonday),
        (tr('Next week'), DateTime(thisMonday.year, thisMonday.month, thisMonday.day + 7)),
      ])
        button(word,
            cls: 'plan-vote${week == monday ? ' on' : ''}', attrs: {'aria-pressed': '${week == monday}'}, onPressed: (_) {
          if (week == monday) return;
          book.setPollWeek(week);
          changed();
          draw();
        }),
    ]));
    // First: the best so far - the day, time and place picked most, what
    // the confirm dart would make. Always there (nothing picked yet: it
    // says so), so the first pick moves nothing under it.
    // A best day only when one day alone has the most picks: two or more as
    // many, a tie - no best (the box stays, so nothing under it moves).
    final best = book.pollBest(now);
    final place = book.pollBestPlace(now);
    final picked = book.pickers(PlanBook.pollDayKey(monday, best.day.weekday)).isNotEmpty;
    final oneBest = book.pollOneBest(now);
    poll.append(el('div', cls: 'plan-best', children: [
      el('p', cls: 'label plan-best-title', text: tr('Best so far')),
      el('p',
          cls: 'plan-best-line${oneBest ? '' : ' none'}',
          text: oneBest
              ? '${tr('{day} at {time}', {'day': _day(best.day), 'time': best.time})}'
                  '${place.isEmpty ? '' : ' · $place'}'
              : picked
                  ? tr('A tie: no best day yet')
                  : tr('Nothing picked yet')),
    ]));
    if (mine == null) poll.append(el('p', cls: 'hint plan-poll-hint', text: tr('Only members can answer.')));

    final cantWord = monday == thisMonday ? tr("Can't this week") : tr("Can't next week");

    // The days Monday to Sunday in one row: each its day, its date under
    // it, and under that how many picked it.
    final days = [for (var i = 0; i < 7; i++) DateTime(monday.year, monday.month, monday.day + i)];
    poll
      ..append(el('p', cls: 'plan-term-title plan-poll-label', text: tr('Day')))
      ..append(el('div', cls: 'plan-poll-days', children: [
        for (final day in days)
          pickChip(_dayShort(day.weekday), PlanBook.pollDayKey(monday, day.weekday),
              cls: 'plan-pick plan-pick-day',
              under: '${_two(day.day)}.${_two(day.month)}.',
              past: day.isBefore(today)),
      ]))
      // Under the days, in the middle: "Can't this week" - someone who saw
      // the vote but cannot come (picked, their days, times and places go).
      ..append(el('div', cls: 'plan-cant', children: [
        pickChip(cantWord, PlanBook.pollCantKey(monday), cls: 'plan-pick plan-pick-row plan-pick-cant'),
      ]));

    // Time: a box for the time and Add.
    poll.append(el('p', cls: 'plan-term-title plan-poll-label', text: tr('Time')));
    if (book.times.isEmpty) poll.append(el('p', cls: 'hint plan-poll-hint', text: tr('No time yet: add one with the +.')));
    // The times side by side, at most 3 in a row; the X by each (there only
    // while the + under the places is open) has its room kept, so opening
    // the + moves nothing.
    // In rows of 3 (on a narrow phone, where 3 with their X's do not fit,
    // the rows give way and 2 go in each), so a row never takes a time more
    // or less when the X's come or go.
    final timeList = el('div', cls: 'plan-pick-list plan-time-list${_addingPoll ? ' editing' : ''}', children: [
      for (var i = 0; i < book.times.length; i += 3)
        el('div', cls: 'plan-time-row', children: [
          for (final t in book.times.skip(i).take(3))
            pickLine(t, PlanBook.pollTimeKey(monday, t),
                deleteLabel: tr('Delete the time {time}', {'time': t}),
                deleteQuestion: tr('Delete the time {time}?', {'time': t}),
                delete: () => book.times.remove(t)),
        ]),
    ]);
    poll.append(timeList);

    // Place: a line for its name, in the order this phone put them in (by
    // name until then): held long, they jiggle and can be moved.
    final places = planPlacesInOrder(book.places, _placeOrderOf(entry));
    // The places under the word "Place", in the middle: each name ends
    // right under its last letter, the X's (there only while the + is open)
    // to the right; their room kept, so opening the + moves nothing.
    final placeList = el('div', cls: 'plan-pick-list plan-place-list${_addingPoll ? ' editing' : ''}', children: [
      el('p', cls: 'plan-term-title plan-poll-label plan-place-label', text: tr('Place')),
      for (final (i, p) in places.indexed)
        pickLine(p.name, PlanBook.pollPlaceKey(monday, p.id),
            index: i,
            deleteLabel: tr('Delete the place {name}', {'name': p.name}),
            deleteQuestion: tr('Delete the place {name}?', {'name': p.name}),
            delete: () => book.places.removeWhere((x) => x.id == p.id)),
    ]);
    if (places.isEmpty) placeList.append(el('p', cls: 'hint plan-poll-hint', text: tr('No place yet: add one with the +.')));
    placeMoves = TabReorder(placeList, item: '.plan-pick-line', vertical: true, onDone: (order) {
      _write(_placeOrderKey(entry.id), jsonEncode([for (final i in order) places[i].id]));
      draw();
    });
    // Before it is first seen: each name's last letter right under the E.
    web.window.requestAnimationFrame(((num _) => _alignPlaces(placeList)).toJS);
    poll
      ..append(placeList)
      // One + under the places, for the times and the places: open, a box
      // for a new time, a line for a new place, and the X's by both lists.
      ..append(plusPart(
          focusKey: 'plan-place',
          label: tr('Add a time or a place'),
          open: _addingPoll,
          onOpen: (open) {
            _addingPoll = open;
            timeList.classList.toggle('editing', open);
            placeList.classList.toggle('editing', open);
          },
          line: (box) {
            final time = _timeBox('19:00');
            final newPlace = felgaNameLine(
              label: tr('Place'),
              room: () => web.window.innerWidth - 170.0,
              onConfirm: (typed) {
                book.places.add(PlanPlace(id: PlanBook.newId(), name: typed.trim()));
                note('addPlace', {'name': typed.trim()});
                changed();
                draw();
              },
            );
            final inner = el('div', cls: 'plan-new-member', children: [
              el('p', cls: 'hint', text: tr('Add a time')),
              el('div', cls: 'plan-add-row', children: [
                time,
                button(tr('Add'), cls: 'cta plan-add-btn', onPressed: (_) {
                  if (time.value.isEmpty) return;
                  if (!book.times.contains(time.value)) {
                    book.times
                      ..add(time.value)
                      ..sort();
                    note('addTime', {'time': time.value});
                    changed();
                  }
                  draw();
                }),
              ]),
              el('p', cls: 'hint plan-add-place-hint', text: tr('Add a place')),
              newPlace.line,
            ]);
            box.append(inner);
            newPlace.fit();
            return inner;
          }));

    // At the foot: "No training this week" (or next week, the one being
    // agreed) - ticked, nobody is reminded to vote for it.
    final noTraining = _check(
        monday == thisMonday ? tr('No training this week') : tr('No training next week'), book.noTrainingIn(monday),
        (on) {
      book.setNoTraining(monday, on);
      note(on ? 'noTraining' : 'training', {'week': planDate(monday)});
      changed();
      draw();
    });
    if (mine == null) noTraining.querySelector('input')?.setAttribute('disabled', '');
    final noTrainingRow = el('div', cls: 'plan-no-training', children: [noTraining]);
    poll.append(noTrainingRow);
    // Under it the dart that confirms the training: pressed, it flies into
    // its tiny circle (as the welcome dart), then the training most picked
    // is asked. With no training that week ticked it misses - drops under
    // the circle, as on a wrong club password - says so, and the box of
    // "No training" glows for a moment.
    if (mine != null) {
      final missed = el('p', cls: 'plan-confirm-missed', attrs: {'role': 'status', 'aria-live': 'polite'});
      late final web.HTMLElement stage;
      var flying = false;
      Future<void> confirm() async {
        if (flying) return;
        flying = true;
        missed.textContent = '';
        final off = book.noTrainingIn(monday);
        stage.classList.toggle('missed', off);
        final here = ctx.here();
        await playDartShot(stage);
        if (!here()) return; // left the Plan while the dart flew: asked nothing
        stage.classList
          ..remove('shooting')
          ..remove('stuck');
        Timer(const Duration(milliseconds: 200), () => stage.classList.remove('missed'));
        flying = false;
        if (off) {
          missed.textContent = monday == thisMonday ? tr('No training this week') : tr('No training next week');
          noTrainingRow.classList.remove('glow');
          noTrainingRow.offsetWidth; // the glow from its start again
          noTrainingRow.classList.add('glow');
          return;
        }
        final best = book.pollBest(DateTime.now());
        final place = book.pollBestPlace(DateTime.now());
        felgaAsk(
            place.isEmpty
                ? tr('Create a training on {day} at {time}?', {'day': _day(best.day), 'time': best.time})
                : tr('Create a training on {day} at {time}, {place}?',
                    {'day': _day(best.day), 'time': best.time, 'place': place}), () {
          book.addOnce(best.day, best.time, place);
          note('addTraining', {'at': _iso(planDate(best.day), best.time)});
          changed();
          draw();
        }, note: tr('All the details can be changed later.'));
      }

      stage = buildDartStage(
          label: tr('Confirm the training'), focusKey: 'plan-confirm', stageClass: 'plan-confirm-dart', onPressed: confirm);
      poll.append(el('div', cls: 'plan-confirm', children: [stage, missed]));
    }
    // Ticked: every day, time and place of that week (and "Can't", and the
    // darts) greyed and still, as if it could not be voted for - the votes
    // are kept, back as they were once it is unticked.
    if (book.noTrainingIn(monday)) {
      poll.classList.add('off');
      final picks = poll.querySelectorAll('.plan-pick, .plan-make');
      for (var i = 0; i < picks.length; i++) {
        (picks.item(i) as web.Element).setAttribute('disabled', '');
      }
    }

    // Answers: who picked which day, which time and which place, and who
    // picked nothing.
    if (_openPoll) {
      final pollNames = el('div', cls: 'plan-names plan-name-grid');
      final lines = <(String, List<String>)>[
        for (final day in days)
          if (!day.isBefore(today))
            (_day(day), [for (final m in book.pickers(PlanBook.pollDayKey(monday, day.weekday))) m.name]),
        (cantWord, [for (final m in book.pickers(PlanBook.pollCantKey(monday))) m.name]),
        for (final t in book.times) (t, [for (final m in book.pickers(PlanBook.pollTimeKey(monday, t))) m.name]),
        for (final p in places) (p.name, [for (final m in book.pickers(PlanBook.pollPlaceKey(monday, p.id))) m.name]),
      ];
      final none = [
        for (final m in byName)
          if (!lines.any((l) => l.$2.contains(m.name))) m.name,
      ];
      for (final (word, who) in lines) {
        if (who.isEmpty) continue;
        who.sort(nameOrder);
        _addWho(pollNames, word, who);
      }
      if (none.isNotEmpty) _addWho(pollNames, tr('No answer'), none, grey: true);
      poll.append(pollNames);
    }
    poll.insertBefore(
        el('div', cls: 'plan-corner', children: [
          button(tr('Answers'), cls: 'plan-answers${_openPoll ? ' open' : ''}', attrs: {'aria-expanded': '$_openPoll'},
              onPressed: (_) {
            _openPoll = !_openPoll;
            draw();
          }),
        ]),
        poll.querySelector(':scope > .plan-names'));

    // Attendance: how often everyone came (who came to each training and
    // match is confirmed in the History, at the very bottom).
    body
      ..append(felgaArrow())
      ..append(el('h3', cls: 'felga-title', text: tr('Attendance')));
    // Everyone, A to Ž, with how often they came; under them a + - pressed,
    // the line for a new member glides open, every name is underlined (pressed:
    // typed anew in its place) and an X comes right of it (to throw them out).
    if (book.came.isEmpty) {
      body.append(el('p',
          cls: 'hint plan-empty',
          text: tr('After each training or match, confirm who came in the History at the bottom.')));
    }
    // A name pressed (while the + is open): a box in its place to type it anew.
    void rename(web.HTMLElement cell, PlanMember m) {
      final input = el('input', cls: 'plan-rename', attrs: {
        'type': 'text',
        'value': m.name,
        'maxlength': '30',
        'aria-label': tr('Name'),
        'autocomplete': 'off',
        'enterkeyhint': 'done',
      }) as web.HTMLInputElement;
      var done = false;
      void finish(bool keep) {
        if (done) return;
        done = true;
        final typed = input.value.trim();
        if (keep && book.hasName(typed, except: m)) {
          ctx.toast(tr('{name} is already in it.', {'name': typed}));
        } else if (keep && typed.isNotEmpty && typed != m.name) {
          note('rename', {'from': m.name, 'to': typed});
          m.name = typed;
          changed();
        }
        draw();
      }

      input.onKeyDown.listen((event) {
        if (event.key == 'Enter') {
          event.preventDefault();
          finish(true);
        } else if (event.key == 'Escape') {
          finish(false);
        }
      });
      input.onBlur.listen((_) => finish(true));
      cell.parentElement?.replaceChild(input, cell);
      input
        ..focus()
        ..select();
    }

    // "2/3": how often they came, of how many. While the + is open each
    // number is in a box: pressed, a new one is typed over it (Enter or
    // pressing away keeps it), and from then on it counts on from there.
    // Every box ready for two digits, and as wide as the longest number in
    // them once one has more, so every number is seen whole.
    void fitCounts(web.Element? grid) {
      if (grid == null) return;
      final all = grid.querySelectorAll('.plan-count');
      var digits = 2;
      for (var i = 0; i < all.length; i++) {
        final length = (all.item(i) as web.HTMLInputElement).value.length;
        if (length > digits) digits = length;
      }
      (grid as web.HTMLElement).style.setProperty('--count-ch', '$digits');
    }

    web.HTMLElement countCell(PlanMember m, {required bool matches}) {
      final first = matches ? 2 : 0;
      final boxes = <web.HTMLInputElement>[];
      void show() {
        final a = book.attendance(m);
        final shown = matches ? [a.matches, a.matchesOf] : [a.trainings, a.trainingsOf];
        for (var i = 0; i < 2; i++) {
          boxes[i].value = '${shown[i]}';
        }
      }

      for (var i = 0; i < 2; i++) {
        final part = first + i;
        final box = el('input', cls: 'plan-count${i == 0 ? ' came' : ' held'}', attrs: {
          'type': 'text',
          'inputmode': 'numeric',
          'pattern': '[0-9]*',
          'maxlength': '3',
          'autocomplete': 'off',
          'enterkeyhint': 'done',
          'aria-label': switch (part) {
            0 => tr('Trainings {name} came to', {'name': m.name}),
            1 => tr('Trainings held while {name} was a member', {'name': m.name}),
            2 => tr('Matches {name} came to', {'name': m.name}),
            _ => tr('Matches held while {name} was a member', {'name': m.name}),
          },
          if (!_addingMember) 'readonly': '',
          if (!_addingMember) 'tabindex': '-1',
        }) as web.HTMLInputElement;
        box.onFocus.listen((_) => box.select());
        box.onKeyDown.listen((event) {
          if (event.key == 'Enter') {
            event.preventDefault();
            box.blur();
          } else if (event.key == 'Escape') {
            show();
            fitCounts(box.closest('.plan-stats'));
            box.blur();
          }
        });
        box.onInput.listen((_) => fitCounts(box.closest('.plan-stats')));
        box.onChange.listen((_) {
          final typed = int.tryParse(box.value.replaceAll(RegExp(r'[^0-9]'), ''));
          if (typed != null) {
            book.setCount(m, part, typed);
            note('count', {'member': m.name});
            changed();
          }
          show();
          fitCounts(box.closest('.plan-stats'));
        });
        boxes.add(box);
      }
      show();
      return el('span', cls: 'felga-cell num plan-counts', children: [boxes[0], textNode('/'), boxes[1]]);
    }

    // A room on the left as wide as the X's on the right, so the names and
    // the numbers are in the middle.
    final grid = el('div', cls: 'felga-grid plan-stats${_addingMember ? ' editing' : ''}', children: [
      el('span'),
      el('span'),
      el('span', cls: 'felga-head', text: tr('Trainings')),
      el('span', cls: 'felga-head', text: tr('Matches')),
      el('span'),
      for (final m in byName)
        ...() {
          late final web.HTMLButtonElement name;
          name = button(m.name, cls: 'felga-cell name plan-name', onPressed: (_) {
            if (_addingMember) rename(name, m);
          });
          return [
            el('span'),
            name,
            countCell(m, matches: false),
            countCell(m, matches: true),
            _cross(
                inClub()
                    ? tr('Throw {name} out of the club', {'name': m.name})
                    : tr('Throw {name} out', {'name': m.name}), () {
              final club = inClub();
              felgaAsk(
                  club
                      ? tr('Do you want to throw {name} out of the club?', {'name': m.name})
                      : tr('Do you want to throw {name} out of the Plan?', {'name': m.name}), () {
                note('remove', {'member': m.name});
                book.members.removeWhere((x) => x.id == m.id);
                changed();
                draw();
                // In a club: out of the whole club - its Felgalizacija too -
                // and a new club password.
                if (club) {
                  clubThrowOut(ctx, passwordNow(), name: m.name, uid: m.uid, planId: entry.id);
                  return;
                }
                // Someone with their own phone in it thrown out: a new password,
                // so the old one lets nobody back in (the others stay in and
                // see the new one; their phone drops the Plan).
                if (m.uid != null) {
                  final here = ctx.here();
                  clubChangePassword(ctx, planId: entry.id).then((next) {
                    if (next != null && here()) ctx.toast(tr('Password changed'));
                  });
                }
              });
            }),
          ];
        }(),
    ]);
    fitCounts(grid);
    if (byName.isNotEmpty) body.append(grid);
    final memberBox = el('div', cls: 'plan-member-box');
    web.HTMLElement memberLine() {
      late final ({web.HTMLElement line, web.HTMLInputElement input, void Function() fit}) newName;
      newName = felgaNameLine(
        label: tr('Name'),
        room: () => web.window.innerWidth - 170.0,
        onConfirm: (typed) {
          if (book.hasName(typed)) {
            ctx.toast(tr('{name} is already in it.', {'name': typed.trim()}));
            return;
          }
          book.add(typed);
          note('add', {'member': typed.trim()});
          changed();
          draw();
        },
      );
      final inner =
          el('div', cls: 'plan-new-member', children: [el('p', cls: 'hint', text: tr('Add a member')), newName.line]);
      memberBox.append(inner);
      newName.fit();
      return inner;
    }

    body.append(el('div', cls: 'plan-member-part', children: [
      felgaTurningPlus(
        cls: 'menu-plus plan-plus',
        focusKey: 'plan-member',
        open: _addingMember,
        openLabel: tr('Close'),
        closedLabel: tr('Add a member'),
        onToggle: (open) {
          _addingMember = open;
          grid.classList.toggle('editing', open);
          final counts = grid.querySelectorAll('.plan-count');
          for (var i = 0; i < counts.length; i++) {
            final box = counts.item(i) as web.HTMLInputElement
              ..readOnly = !open
              ..tabIndex = open ? 0 : -1;
            if (!open) box.blur();
          }
          if (open) {
            felgaSlideOpen(memberLine());
          } else {
            final inner = memberBox.firstElementChild;
            if (inner != null) felgaSlideShut(inner as web.HTMLElement);
          }
        },
      ),
      memberBox,
    ]));
    if (_addingMember) memberLine();

    // History, at the very bottom: each training and match that was, the
    // latest first - its day, Training or Match (a dot, the last 3 weeks, while who came is not
    // confirmed yet) and an X (to take it out of the history and the counts).
    // Pressed, it glides open under it: the time and the address, then who
    // came and who did not (Change: ticked anew) - or, not confirmed yet, a
    // box to tick for every member (those who said Yes ticked) and Confirm.
    final history = book.history(now);
    if (history.isNotEmpty) {
      body
        ..append(felgaArrow())
        ..append(el('h3', cls: 'felga-title', text: tr('History')));
    }
    for (final term in history) {
      final day = _day(term.start);
      final confirmed = book.confirmed(term.key);
      final box = el('div', cls: 'plan-history-box');

      web.HTMLElement details() {
        final place = book.placeOf(term);
        final time = term.match || book.slotOf(term) != null
            ? '${_two(term.start.hour)}:${_two(term.start.minute)}'
            : '';
        final when = [if (time.isNotEmpty) time, if (place.isNotEmpty) place].join(' · ');
        final inner = el('div', cls: 'plan-history-detail', children: [
          if (when.isNotEmpty) el('p', cls: 'plan-history-when', text: when),
        ]);
        if (confirmed && !_fixingHistory.contains(term.key)) {
          final came = [
            for (final m in byName)
              if (book.cameTo(term.key, m.id)) m.name,
          ];
          final not = [
            for (final m in byName)
              if (book.came[term.key]?[m.id]?.value == 'n') m.name,
          ];
          // On the right: "Came:" over "Did not come:", their colons one
          // under the other, the names after them (a long row goes on
          // under its names).
          final list = el('div', cls: 'plan-names plan-name-grid');
          _addWho(list, tr('Came'), came.isEmpty ? const ['–'] : came);
          if (not.isNotEmpty) _addWho(list, tr('Did not come'), not, grey: true);
          inner.append(list);
          inner.append(el('div', cls: 'plan-corner', children: [
            button(tr('Change'), cls: 'plan-answers', onPressed: (_) {
              _fixingHistory.add(term.key);
              draw();
            }),
          ]));
          return inner;
        }
        final came = confirmed
            ? {
                for (final m in book.members)
                  if (book.cameTo(term.key, m.id)) m.id,
              }
            : {
                for (final m in book.members)
                  if (book.voteOf(term.key, m.id) == PlanVote.yes) m.id,
              };
        inner
          ..append(el('p', cls: 'hint', text: tr('Who came?')))
          ..append(el('div', cls: 'plan-checks', children: [
            for (final m in byName)
              _check(m.name, came.contains(m.id), (on) => on ? came.add(m.id) : came.remove(m.id)),
          ]))
          ..append(el('div', cls: 'plan-corner', children: [
            button(tr('Confirm'), cls: 'cta plan-add-btn', onPressed: (_) {
              book.confirm(term.key, came);
              note('came', {
                'at': term.start.toIso8601String(),
                if (term.match) 'match': '1',
                'names': [for (final m in byName) if (came.contains(m.id)) m.name].join(', '),
              });
              _fixingHistory.remove(term.key);
              changed();
              draw();
            }),
          ]));
        return inner;
      }

      final open = _openHistory.contains(term.key);
      late final web.HTMLButtonElement head;
      head = button('', cls: 'plan-history-head', attrs: {'aria-expanded': '$open'}, onPressed: (_) {
        if (_openHistory.remove(term.key)) {
          _fixingHistory.remove(term.key);
          head.setAttribute('aria-expanded', 'false');
          final inner = box.firstElementChild;
          if (inner != null) felgaSlideShut(inner as web.HTMLElement);
          return;
        }
        _openHistory.add(term.key);
        head.setAttribute('aria-expanded', 'true');
        final inner = details();
        box
          ..textContent = ''
          ..append(inner);
        felgaSlideOpen(inner);
      })
        ..append(el('span', cls: 'plan-history-day', text: day))
        ..append(el('span', cls: 'plan-history-kind', text: term.match ? tr('Match') : tr('Training')));
      if (!confirmed && term.start.isAfter(now.subtract(const Duration(days: 21)))) {
        head.append(el('span', cls: 'plan-history-dot', attrs: {'title': tr('Who came is not confirmed yet')}));
      }
      body
        ..append(el('div', cls: 'plan-line plan-history${term.match ? ' match' : ''}', children: [
          head,
          _cross(term.match ? tr('Delete this match from the history') : tr('Delete this training from the history'),
              () {
            felgaAsk(
                term.match
                    ? tr('Delete the match of {day} from the history?', {'day': day})
                    : tr('Delete the training of {day} from the history?', {'day': day}), () {
              book.removed.add(term.key);
              note('historyDelete', {'at': term.start.toIso8601String(), if (term.match) 'match': '1'});
              changed();
              draw();
            });
          }),
        ]))
        ..append(box);
      if (open) box.append(details());
    }

    // At the very foot: the log of changes - who did what (each vote, each
    // training or match added, changed or deleted, who came ...) and when,
    // by day.
    final logPart = el('div', cls: 'felga-part felga-log-part plan-log-part');
    drawChangeLog(logPart, book.log, _planLogText, _planLogOpen, title: tr('Log change'));
    body.append(logPart);
  };

  // What another phone changed comes in - checked at once and every 5 s -
  // drawn when nobody is typing or moving the cards.
  var later = false;
  bool typing() => web.document.activeElement?.tagName == 'INPUT' || (placeMoves?.moving ?? false);
  _cameIn = () {
    if (!screen.isConnected) return;
    if (typing()) {
      later = true;
    } else {
      draw();
    }
  };
  Timer.periodic(const Duration(seconds: 5), (timer) {
    if (!screen.isConnected) {
      timer.cancel();
      placeMoves?.cancel();
      return;
    }
    if (later && !typing()) {
      later = false;
      draw();
    }
    if (!web.document.hidden) _sync(entry, _player);
  });
  _syncSoon(Duration.zero);
  draw();

  return screen = el('main', cls: 'screen felga plan', children: [
    if (_pushLine(entry) case final line?) line,
    body,
    button(tr('Leave Plan'), cls: 'felga-delete', focusKey: 'plan-leave', onPressed: (_) {
      felgaAsk(tr('Are you sure you want to leave the Plan? You can always join again later with the password.'),
          () => _leave(ctx, entry));
    }),
  ]);
}

/// The Plan [id] gets the name [name] (from the club's name in the menu),
/// online too.
void planRename(String id, String name) {
  final entry = planList().where((e) => e.id == id).firstOrNull;
  if (entry == null) return;
  _saveList([for (final e in planList()) e.id == id ? PlanEntry(e.id, name, e.password) : e]);
  unawaited(_sync(PlanEntry(entry.id, name, entry.password), _player.isEmpty ? (_ctx?.game.playerName ?? '') : _player));
}

/// Where this phone's backup is kept in each Plan it has a member in ([me]:
/// its account): the Plan's address and the member (see backupKey).
List<(String, String)> planBackupPlaces(String me) => [
      for (final entry in planList())
        if (_copyOf(entry).at case final at?)
          if (PlanBook.fromJson(_read(entry.storageKey)).memberOf(me) case final member?) (at, 'plan:${member.id}'),
    ];

/// The names in the Plan [id] that are not this phone's (the club's box in
/// the menu: "Were you in the club on another phone?").
List<String> planOthers(String id) {
  final entry = planList().where((e) => e.id == id).firstOrNull;
  if (entry == null) return const [];
  final me = _read(_meKey);
  return [for (final m in PlanBook.fromJson(_read(entry.storageKey)).members) if (m.uid == null || m.uid != me) m.name];
}

/// [name] in the Plan [id] is this phone's from now on: its person is back
/// on a new phone; the name this phone had there goes into it.
Future<void> planMoveHere(String id, String name, String player) async {
  final entry = planList().where((e) => e.id == id).firstOrNull;
  if (entry == null) return;
  final me = _read(_meKey) ?? await felgaRemote()?.me();
  if (me == null) return;
  _write(_meKey, me);
  final book = PlanBook.fromJson(_read(entry.storageKey));
  final target = book.members.where((m) => m.name == name && m.uid != me).firstOrNull;
  final who = book.memberOf(me)?.name ?? player;
  if (target == null || !book.moveTo(target.id, me)) return;
  book.note(who, 'moved', {'member': name});
  _write(entry.storageKey, book.toJson());
  if (_bookId == entry.id) _book = book;
  unawaited(_sync(entry, player));
}

/// "notifications" with a box ticked while this phone's member of the Plan
/// [entry] gets them (the club's box in the menu); null when this phone has
/// no member there. Ticked where the phone is not told things yet: asked now.
web.HTMLElement? planNotifications(PlanEntry entry, String player) {
  final book = PlanBook.fromJson(_read(entry.storageKey));
  final mine = _mine(book, player);
  if (mine == null) return null;
  return _check(tr('notifications'), !mine.quiet, (on) {
    final now = PlanBook.fromJson(_read(entry.storageKey));
    final me = _mine(now, player);
    if (me == null) return;
    me.quiet = !on;
    _write(entry.storageKey, now.toJson());
    if (_bookId == entry.id) _book = now;
    unawaited(_sync(entry, player));
    if (on && pushState() == PushState.off) {
      pushTurnOn().then((state) {
        if (state == PushState.on) planSetPush(pushToken()!, player);
      });
    }
  });
}

/// A new password for the Plan [id]: online the old one leads nowhere, the
/// members stay in. Null when it cannot be changed now.
Future<String?> _changePassword(ViewContext ctx, String id, {String? to}) async {
  final here = ctx.here();
  final entry = planList().where((e) => e.id == id).firstOrNull;
  if (entry == null) return null;
  final next = to ?? felgaNewPassword();
  final remote = felgaRemote();
  final copy = _copyOf(entry);
  if (remote != null && (copy.rev != 0 || copy.at != null)) {
    try {
      final at = copy.at;
      if (at == null || !await movePassword(remote, at, entry.name, entry.password, next, kind: planKind)) {
        throw StateError('not moved');
      }
    } on Object {
      if (here()) ctx.toast(tr('The Plan could not be reached: try again.'));
      return null;
    }
  }
  _saveList([for (final e in planList()) e.id == id ? PlanEntry(e.id, e.name, next) : e]);
  final book = _bookOf(entry)..password = next;
  _write(entry.storageKey, book.toJson());
  _syncSoon();
  return next;
}

/// The club's password of the Plan [id] was changed on this phone (pressed
/// in the club's box): the book says by whom, and the push job tells every
/// other member once.
void planToldPasswordChanged(String id, String player) {
  final entry = planList().where((e) => e.id == id).firstOrNull;
  if (entry == null) return;
  final book = _bookOf(entry);
  final mine = _mine(book, player);
  if (mine == null) return;
  book.passwordBy = PlanMark(mine.id, DateTime.now().millisecondsSinceEpoch);
  book.note(mine.name, 'password');
  _write(entry.storageKey, book.toJson());
  if (_bookId == entry.id) _book = book;
  _syncSoon();
}

/// [entry] off this phone: its place in the list, its book, its online
/// bookkeeping (online it stays for the others).
void _forget(PlanEntry entry) {
  _saveList([
    for (final e in planList())
      if (e.id != entry.id) e
  ]);
  _write(entry.storageKey, null);
  _write(_syncKey(entry.id), null);
  if (_bookId == entry.id) {
    _book = null;
    _bookId = null;
  }
  try {
    if (web.window.sessionStorage.getItem(_openKey) == entry.id) web.window.sessionStorage.removeItem(_openKey);
  } on Object {
    // The menu shows anyway.
  }
}

/// Leaves [entry]: off this phone; online this phone's name goes out.
void _leave(ViewContext ctx, PlanEntry entry) {
  final copy = _copyOf(entry);
  _forget(entry);
  ctx.showPage(MenuPage.home);
  ctx.toast(tr('You left the Plan'));
  () async {
    final remote = felgaRemote();
    if (remote == null || (copy.rev == 0 && copy.at == null)) return;
    try {
      final online = await putOnline(remote, entry.password, copy, kind: planKind);
      final at = online.at;
      if (at == null) return;
      final book = PlanBook.fromJson(online.book);
      final me = await remote.me();
      if (book.memberOf(me) case final gone?) book.note(gone.name, 'leave');
      book.members.removeWhere((m) => m.uid == me);
      await syncFelga(remote, at, online.withNow(book: book.toJson()), kind: planKind);
    } on Object {
      // No connection: the name stays until someone throws it out.
    }
  }();
}

web.HTMLButtonElement _cross(String label, void Function() onPressed) =>
    button('', cls: 'felga-reset-x', ariaLabel: label, onPressed: (_) => onPressed())
      ..append(svg('svg', attrs: {
        'viewBox': '0 0 24 24',
        'aria-hidden': 'true'
      }, children: [
        svg('path', attrs: {'d': 'M6 6 L18 18 M18 6 L6 18'}),
      ]));

web.HTMLElement _check(String name, bool on, void Function(bool on) onChange) {
  final box = el('input', attrs: {'type': 'checkbox', if (on) 'checked': ''}) as web.HTMLInputElement;
  box.onChange.listen((_) => onChange(box.checked));
  return el('label', cls: 'plan-check', children: [box, el('span', text: name)]);
}

/// The box for an address (of a training or a match).
/// A box for a match's round: up to two digits (empty: no round).
web.HTMLInputElement _roundInput(int? round) {
  final box = el('input', cls: 'plan-input plan-round-box', attrs: {
    'type': 'text',
    'value': round == null ? '' : '$round',
    'inputmode': 'numeric',
    'pattern': '[0-9]*',
    'maxlength': '2',
    'placeholder': tr('Round'),
    'aria-label': tr('Round'),
    'autocomplete': 'off',
    'enterkeyhint': 'done',
  }) as web.HTMLInputElement;
  // Digits only, whatever is pasted or typed.
  box.onInput.listen((_) {
    final digits = box.value.replaceAll(RegExp(r'[^0-9]'), '');
    final kept = digits.length > 2 ? digits.substring(0, 2) : digits;
    if (kept != box.value) box.value = kept;
  });
  return box;
}

/// The round typed in [box]: 1 to 99, else none.
int? _roundOf(web.HTMLInputElement box) {
  final n = int.tryParse(box.value.trim());
  return n != null && n >= 1 && n <= 99 ? n : null;
}

/// A match card's top left corner: its round ("5." over "Round"); nothing
/// when none was typed (its room kept, so the title stays in the middle).
web.HTMLElement _roundCorner(int? round) => el('span', cls: 'plan-round', children: [
      if (round != null) ...[
        el('span', cls: 'plan-days-n', text: '$round.'),
        el('span', cls: 'plan-days-word', text: tr('Round')),
      ],
    ]);

web.HTMLInputElement _placeInput(String place) => el('input', cls: 'plan-input plan-place', attrs: {
      'type': 'text',
      'value': place,
      'placeholder': tr('Address'),
      'aria-label': tr('Address'),
      'autocomplete': 'off',
      'maxlength': '120',
      'enterkeyhint': 'done',
    }) as web.HTMLInputElement;

/// The boxes of a training: its day (a chip each), its time and its address
/// - to add one, or to change one.
({web.HTMLElement days, int Function() day, web.HTMLInputElement time, web.HTMLInputElement place}) _trainingFields(
    {int day = DateTime.tuesday, String time = '19:00', String place = ''}) {
  var picked = day;
  final timeBox = _timeBox(time);
  final days = el('div', cls: 'chips plan-days');
  void drawDays() {
    days.textContent = '';
    for (var d = 1; d <= 7; d++) {
      final value = d;
      days.append(
          button(_dayShort(d), cls: 'chip${d == picked ? ' selected' : ''}', ariaLabel: _dayName(d), onPressed: (_) {
        picked = value;
        drawDays();
      }));
    }
  }

  drawDays();
  return (days: days, day: () => picked, time: timeBox, place: _placeInput(place));
}

/// The boxes of a match: its date, its time and its address.
({web.HTMLInputElement date, web.HTMLInputElement time, web.HTMLInputElement place}) _matchFields(
        {required String date, required String time, String place = '', String? min}) =>
    (
      date: el('input',
              cls: 'plan-input',
              attrs: {'type': 'date', 'value': date, if (min != null) 'min': min, 'aria-label': tr('Date')})
          as web.HTMLInputElement,
      time: _timeBox(time),
      place: _placeInput(place),
    );

/// A box for a time. The phone's own time picker takes no notice of a 5
/// minute step, so the box is ours: pressed, a popup with two wheels (the
/// hours, and the minutes 00, 05, 10 … 55), and Done puts the time picked in
/// the box.
web.HTMLInputElement _timeBox(String time) {
  final box = el('input', cls: 'plan-input plan-time-box', attrs: {
    'type': 'text',
    'value': _fiveMinutes(time),
    'readonly': '',
    'inputmode': 'none',
    'aria-label': tr('Time'),
  }) as web.HTMLInputElement;
  void open() => _pickTime(box.value, (picked) {
        if (picked == box.value) return;
        box.value = picked;
        box.dispatchEvent(web.Event('change'));
      });
  box.onClick.listen((_) => open());
  box.onKeyDown.listen((event) {
    if (event.key == 'Enter' || event.key == ' ') {
      event.preventDefault();
      open();
    }
  });
  return box;
}

/// [time] ("HH:MM") with its minutes to the nearest 5 (never past 23:55);
/// 19:00 if it is no time.
String _fiveMinutes(String time) {
  final parts = time.split(':');
  final hour = parts.isNotEmpty ? int.tryParse(parts[0]) : null;
  final minute = parts.length > 1 ? int.tryParse(parts[1]) : null;
  if (hour == null || minute == null) return '19:00';
  final total = math.min(((hour * 60 + minute) / 5).round() * 5, 23 * 60 + 55);
  return '${_two(total ~/ 60)}:${_two(total % 60)}';
}

/// The popup with the wheels: the hours 00-23 and the minutes by 5, [time]
/// in the middle band; Done hands [picked] the time in the band.
void _pickTime(String time, void Function(String time) picked) {
  final now = _fiveMinutes(time).split(':');
  final hours = scrollWheel([for (var h = 0; h < 24; h++) _two(h)], int.parse(now[0]), tr('Hours'));
  final minutes = scrollWheel([for (var m = 0; m < 60; m += 5) _two(m)], int.parse(now[1]) ~/ 5, tr('Minutes'));
  showModal(title: tr('Time'), body: [
    el('div', cls: 'time-wheels', children: [
      hours.view,
      el('span', cls: 'time-wheels-colon', text: ':'),
      minutes.view,
    ]),
    el('div', cls: 'felga-ask', children: [
      button(tr('Done'), cls: 'cta', onPressed: (_) {
        // Read the wheels while they are still on the page (gone, they
        // read 0).
        final time = '${_two(hours.index())}:${_two(minutes.index() * 5)}';
        closeModal();
        picked(time);
      }),
    ]),
  ]);
  hours.show();
  minutes.show();
}

/// [id]'s password changed to [to] (a new random one when none).
Future<String?> planChangePassword(ViewContext ctx, String id, {String? to}) => _changePassword(ctx, id, to: to);

/// The club's Felgalizacija with [password] changed (here or on another
/// phone): whoever came into it comes into the club's Plan too, and online.
void planFollowFelga(String password) {
  final plan = planList().where((e) => e.password == password).firstOrNull;
  if (plan != null && _takeClubMembers(plan)) _sync(plan, _player);
}

/// This phone's name in the Plan [entry] (null when it has none).
String? planMyName(PlanEntry entry, String player) => _mine(PlanBook.fromJson(_read(entry.storageKey)), player)?.name;

/// [name] - or the name of [uid], their account, when it has one - thrown
/// out of the Plan with [password] on this phone, as its x does; never
/// brought back in from the Felgalizacija. False when there is no such Plan
/// or name.
bool planThrowOut(String password, {required String name, String? uid}) {
  final entry = planList().where((e) => e.password == password).firstOrNull;
  if (entry == null) return false;
  final book = _bookOf(entry);
  final key = name.trim().toLowerCase();
  final member = (uid == null ? null : book.memberOf(uid)) ??
      book.members.where((m) => m.name.trim().toLowerCase() == key).firstOrNull;
  book.fromFelga
    ..add(key)
    ..addAll([if (member != null) member.name.trim().toLowerCase()]);
  if (member != null) book.members.remove(member);
  _write(entry.storageKey, book.toJson());
  _cameIn?.call();
  _sync(entry, _player);
  return member != null;
}

// ------------------------------------------------------------------ push

/// This phone's push address as it is now (looked at once each time the app
/// is opened: it can change) on its member in every Plan here.
void _pushNow(String player) {
  pushRefresh().then((token) {
    if (token != null) planSetPush(token, player);
  });
}

/// This phone's push address [token] on its member in every Plan here (where
/// it is not already), each then synced: the daily job finds it there.
void planSetPush(String token, String player) {
  for (final entry in planList()) {
    final book = _bookId == entry.id && _book != null ? _book! : PlanBook.fromJson(_read(entry.storageKey));
    final mine = _mine(book, player);
    if (mine == null || mine.push == token) continue;
    mine.push = token;
    _write(entry.storageKey, book.toJson());
    unawaited(_sync(entry, player));
  }
}

/// Under the top of the Plan, while this phone is not told things yet (and
/// its member did not turn the notifications off): a button that turns
/// them on - or why it cannot be. Turned on, "Notifications are on" comes
/// in its place, the line as tall, so nothing under it moves.
web.HTMLElement? _pushLine(PlanEntry entry) {
  final mine = _mine(_bookOf(entry), _player);
  if (mine == null || mine.quiet) return null;
  final line = el('div', cls: 'plan-push');
  void say(String text) => line
    ..textContent = ''
    ..append(el('p', cls: 'plan-push-note', text: text));
  switch (pushState()) {
    case PushState.on || PushState.unsupported:
      return null;
    case PushState.blocked:
      say(tr('Notifications are blocked on this phone: allow them for Dartle in its settings.'));
    case PushState.homeScreenFirst:
      say(tr('To get notifications on an iPhone, add Dartle to the Home Screen and open it from there.'));
    case PushState.off:
      late final web.HTMLButtonElement turnOn;
      turnOn = button(tr('Turn on notifications'), cls: 'cta secondary plan-push-btn', focusKey: 'plan-push',
          onPressed: (_) async {
        turnOn.disabled = true;
        final here = _ctx?.here();
        final now = await pushTurnOn();
        switch (now) {
          case PushState.on:
            planSetPush(pushToken()!, _player);
            say(tr('Notifications are on.'));
          case PushState.blocked:
            say(tr('Notifications are blocked on this phone: allow them for Dartle in its settings.'));
          default:
            turnOn.disabled = false;
            if (here?.call() ?? false) _ctx?.toast(tr('Notifications could not be turned on: try again.'));
        }
      });
      line.append(turnOn);
  }
  return line;
}

/// Opened from a notification: what it is about ([PlanNotice.at]) - a card
/// of This week or When training? - until it is on the screen (a Plan just
/// brought from online may draw it a moment later), for 10 seconds at most.
String? _goTo;
DateTime _goToUntil = DateTime(0);

/// A tap on a notification: the Plan at [address] (its place online) opens,
/// and in it [at] comes to the middle of the screen, lit for a moment. False
/// when this phone has no such Plan.
bool planOpenAt(ViewContext ctx, String address, String at) {
  final entry = planList().where((e) => e.password.isNotEmpty && planKind.key(e.password) == address).firstOrNull;
  if (entry == null) return false;
  _goTo = at.isEmpty ? null : at;
  _goToUntil = DateTime.now().add(const Duration(seconds: 10));
  _openPlan(ctx, entry);
  return true;
}

void _goToNow() {
  final at = _goTo;
  if (at == null) return;
  if (DateTime.now().isAfter(_goToUntil)) {
    _goTo = null;
    return;
  }
  final target = web.document.querySelector('.screen.plan [data-at="$at"]') as web.HTMLElement?;
  if (target == null) return;
  _goTo = null;
  target.scrollIntoView(web.ScrollIntoViewOptions(block: 'center', behavior: 'smooth'));
  target.classList.add('plan-flash');
  Timer(const Duration(milliseconds: 1800), () => target.classList.remove('plan-flash'));
}

/// The places under "Place": each chip reaches past the word's end by what
/// stands right of its name (the count, the room round it), so the name's
/// last letter is right under the word's last; the X's after the widest
/// of those.
void _alignPlaces(web.HTMLElement list) {
  final chips = list.querySelectorAll('.plan-pick-row');
  // The word's letters are spaced: its last one ends that much before its box.
  final label = list.querySelector('.plan-place-label');
  final spacing = label == null ? 0.0 : double.tryParse(web.window.getComputedStyle(label).letterSpacing.replaceAll('px', '')) ?? 0.0;
  var widest = 0.0;
  for (var i = 0; i < chips.length; i++) {
    final chip = chips.item(i) as web.HTMLElement;
    final name = chip.firstElementChild;
    if (name == null) continue;
    final tail = chip.getBoundingClientRect().right - name.getBoundingClientRect().right;
    chip.style.marginRight = '${spacing - tail}px';
    widest = math.max(widest, tail);
  }
  list.style.setProperty('--tail', '${widest}px');
}
