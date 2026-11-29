import 'dart:async';
import 'dart:convert';

import 'package:web/web.dart' as web;

import '../dartle.dart';
import 'dom.dart';
import 'felga_screen.dart';
import 'online_setup.dart';
import 'view_context.dart';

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

void _saveList(List<PlanEntry> list) =>
    _write(_listKey, jsonEncode([for (final e in list) {'id': e.id, 'name': e.name, 'password': e.password}]));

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

bool _syncing = false, _again = false;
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

/// [entry] and the one online brought together; what changed here while it
/// was on its way is kept too. With no connection: tried again later.
Future<void> _sync(PlanEntry entry, String player) async {
  if (_syncing) {
    _again = true;
    return;
  }
  final remote = felgaRemote();
  if (remote == null || !planList().any((e) => e.id == entry.id)) return;
  _syncing = true;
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
    _syncing = false;
    if (_again) {
      _again = false;
      _syncSoon(Duration.zero);
    }
  }
}

void _openPlan(ViewContext ctx, PlanEntry entry) {
  try {
    web.window.sessionStorage.setItem(_openKey, entry.id);
  } on Object {
    // The first one opens after a reload.
  }
  _book = null;
  _bookId = null;
  ctx.showPage(MenuPage.plan);
}

/// Someone typed [password] of a Plan not on this phone: found online, "Are
/// you one of the members of the Plan?" with every name nobody has taken,
/// and No (the player as a new name).
Future<void> _join(ViewContext ctx, String password) async {
  final remote = felgaRemote();
  if (remote == null) {
    ctx.toast(tr('No Plan has this password.'));
    return;
  }
  final ({String at, RemoteFelga felga})? found;
  final String me;
  try {
    found = await findFelga(remote, password, kind: planKind);
    me = await remote.me();
  } on Object {
    ctx.toast(tr('The Plan could not be reached: try again.'));
    return;
  }
  if (found == null) {
    ctx.toast(tr('No Plan has this password.'));
    return;
  }
  _write(_meKey, me);
  final online = found.felga;
  final at = found.at == planKind.key(password) ? null : found.at;
  final book = PlanBook.fromJson(online.book);

  void join(void Function() change) {
    change();
    final entry = PlanEntry(PlanBook.newId(), online.name, password);
    _saveList([...planList(), entry]);
    final copy = FelgaCopy(
        name: online.name, book: online.book, rev: online.rev, baseName: online.name, baseBook: online.book, at: at);
    _keepCopy(entry, copy.withNow(book: book.toJson()));
    _menuOpen = false;
    _openPlan(ctx, entry);
  }

  void asNew() => book.add(ctx.game.playerName, uid: me);
  final names = book.unsynced;
  if (book.memberOf(me) != null) {
    join(() {});
  } else if (names.isEmpty) {
    join(asNew);
  } else {
    felgaChoose(
      tr('Are you one of the members of the Plan?'),
      [
        for (final m in names) (m.name, () => join(() => m.uid = me)),
        (tr('No'), () => join(asNew)),
      ],
      secondLast: true,
      stacked: true,
    );
  }
}

// -------------------------------------------------------------------- menu

bool _menuOpen = false;

/// Whether this phone has a training or match in the next 7 days of [entry]
/// it has not answered yet (its button then glows).
bool _needsVote(PlanEntry entry, String player) {
  final book = PlanBook.fromJson(_read(entry.storageKey));
  final mine = _mine(book, player);
  if (mine == null) return false;
  final now = DateTime.now();
  return book.terms(now, now.add(const Duration(days: 7))).any((t) => book.voteOf(t.key, mine.id) == null);
}

/// The menu's buttons for Plan: one for each ("Plan" and its name) - with
/// none yet, "Add new Plan" - then a + that opens: the name of a new one, or
/// the password of one to join.
List<web.HTMLElement> buildPlanButtons(ViewContext ctx) {
  final list = planList();
  final player = ctx.game.playerName;
  for (final entry in list) {
    _sync(entry, player); // what the others voted, for the glow
  }
  web.HTMLElement lines(String name, [web.HTMLElement? under]) => el('span', cls: 'felga-btn-lines', children: [
        el('span', cls: 'felga-btn-word', text: tr('Plan')),
        if (under != null) under else if (name.isNotEmpty) el('span', cls: 'felga-btn-name', text: name),
      ]);
  final panel = el('div', cls: 'felga-join');

  void fillPanel({bool slide = false}) {
    late final ({web.HTMLElement line, web.HTMLInputElement input, void Function() fit}) name;
    name = felgaNameLine(
      label: tr('Name of the Plan'),
      room: () => ((name.input.closest('.felga-naming') as web.HTMLElement?)?.clientWidth ?? 0) - 120.0,
      onConfirm: (typed) {
        final entry = PlanEntry(PlanBook.newId(), typed, felgaNewPassword());
        final book = PlanBook(password: entry.password)..add(player);
        _write(entry.storageKey, book.toJson());
        _saveList([...planList(), entry]);
        _menuOpen = false;
        ctx.rerender();
        ctx.toast(tr('New Plan created'));
        Timer(const Duration(milliseconds: 600), () => _sync(entry, player));
      },
    );
    final password = el('input', cls: 'felga-name-input felga-pass-input', attrs: {
      'type': 'text',
      'maxlength': '10',
      'autocomplete': 'off',
      'autocapitalize': 'off',
      'autocorrect': 'off',
      'spellcheck': 'false',
      'enterkeyhint': 'go',
      'aria-label': tr('Password'),
    }) as web.HTMLInputElement;
    password.onKeyDown.listen((event) {
      if (event.key != 'Enter') return;
      event.preventDefault();
      final typed = password.value.trim();
      if (typed.isEmpty) return;
      final mine = planList().where((e) => e.password == typed).firstOrNull;
      if (mine != null) {
        ctx.toast(mine.name.isEmpty
            ? tr('Plan already added.')
            : tr('Plan already added, it is {name}', {'name': mine.name}));
        return;
      }
      password.blur();
      _join(ctx, typed);
    });
    final inner = el('div', cls: 'felga-join-inner', children: [
      el('div', cls: 'menu-btn felga-btn felga-naming', children: [lines('', name.line)]),
      el('p', cls: 'felga-or', text: tr('Or')),
      el('p', cls: 'felga-join-question', text: tr('Do you have a password to join?')),
      password,
    ]);
    panel
      ..textContent = ''
      ..append(inner);
    name.fit();
    if (slide) felgaSlideOpen(inner);
  }

  final plus = felgaTurningPlus(
    cls: 'menu-plus',
    focusKey: 'plan-add',
    open: _menuOpen,
    openLabel: tr('Close'),
    closedLabel: tr('Add a Plan'),
    onToggle: (open) {
      _menuOpen = open;
      if (open) {
        fillPanel(slide: true);
      } else {
        final inner = panel.firstElementChild;
        if (inner != null) felgaSlideShut(inner as web.HTMLElement);
      }
    },
  );
  if (_menuOpen) fillPanel();

  web.HTMLButtonElement planButton(PlanEntry entry) {
    late final web.HTMLButtonElement pressed;
    pressed = button('',
        cls: 'menu-btn felga-btn plan-btn${_needsVote(entry, player) ? ' needs-vote' : ''}',
        focusKey: 'plan-${entry.id}',
        ariaLabel: entry.name.isEmpty ? tr('Plan') : '${tr('Plan')} ${entry.name}',
        onPressed: (_) => pressThen(pressed, () {
              _menuOpen = false;
              _openPlan(ctx, entry);
            }))
      ..append(lines(entry.name));
    return pressed;
  }

  return [
    for (final entry in list) planButton(entry),
    if (list.isEmpty) button(tr('Add new Plan'), cls: 'felga-add-words', onPressed: (_) => plus.click()),
    plus,
    panel,
  ];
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

String _voteWord(PlanVote vote) => switch (vote) {
      PlanVote.yes => tr('Yes'),
      PlanVote.no => tr('No'),
      PlanVote.maybe => tr('Maybe'),
      PlanVote.ifNeeded => tr('I come if people are missing'),
    };

/// The terms whose names are open (by term key), kept while it is drawn again.
final Set<String> _openTerms = {};

/// The Plan open: this week's trainings and matches, each with this phone's
/// answer (Yes / No / Maybe / I come if people are missing) and everyone's;
/// the trainings of every week; the matches; who came (confirmed after each)
/// and how often everyone came; the members; Leave Plan.
web.HTMLElement buildPlanScreen(ViewContext ctx) {
  final entry = _open;
  if (entry == null) {
    Timer.run(() => ctx.showPage(MenuPage.home));
    return el('main', cls: 'screen felga plan');
  }
  _player = ctx.game.playerName;
  final body = el('div', cls: 'plan-body');
  late final web.HTMLElement screen;

  void changed() {
    final book = _bookOf(entry);
    _write(entry.storageKey, book.toJson());
    _syncSoon();
  }

  late final void Function() draw;
  draw = () {
    final book = _bookOf(entry);
    final mine = _mine(book, _player);
    final now = DateTime.now();
    body.textContent = '';

    // This week.
    final terms = book.terms(now, now.add(const Duration(days: 7)));
    body
      ..append(felgaArrow())
      ..append(el('h3', cls: 'felga-title', text: tr('This week')));
    if (terms.isEmpty) {
      body.append(el('p', cls: 'hint plan-empty', text: tr('No training or match in the next 7 days.')));
    }
    for (final term in terms) {
      final card = el('div', cls: 'plan-term${term.match ? ' match' : ''}');
      card.append(el('p', cls: 'plan-when', children: [
        el('span', cls: 'plan-kind', text: term.match ? tr('Match') : tr('Training')),
        el('span', text: _when(term.start)),
      ]));
      if (mine != null) {
        final my = book.voteOf(term.key, mine.id);
        card.append(el('div', cls: 'plan-votes', children: [
          for (final vote in PlanVote.values)
            button(_voteWord(vote), cls: 'plan-vote${my == vote ? ' on' : ''}', attrs: {'aria-pressed': '${my == vote}'},
                onPressed: (_) {
              book.vote(term.key, mine.id, vote);
              changed();
              draw();
            }),
        ]));
      } else {
        card.append(el('p', cls: 'hint', text: tr('Only members can answer.')));
      }
      // Everyone's answers: the counts, and the names behind them.
      final byVote = {for (final v in PlanVote.values) v: <String>[]};
      final none = <String>[];
      for (final m in book.members) {
        final v = book.voteOf(term.key, m.id);
        if (v == null) {
          none.add(m.name);
        } else {
          byVote[v]!.add(m.name);
        }
      }
      final open = _openTerms.contains(term.key);
      card.append(button(
          [for (final v in PlanVote.values) '${_voteWord(v)} ${byVote[v]!.length}', '${tr('No answer')} ${none.length}']
              .join(' · '),
          cls: 'plan-counts', attrs: {'aria-expanded': '$open'}, onPressed: (_) {
        if (!_openTerms.remove(term.key)) _openTerms.add(term.key);
        draw();
      }));
      if (open) {
        card.append(el('div', cls: 'plan-names', children: [
          for (final v in PlanVote.values)
            if (byVote[v]!.isNotEmpty) el('p', text: '${_voteWord(v)}: ${byVote[v]!.join(', ')}'),
          if (none.isNotEmpty) el('p', cls: 'plan-none', text: '${tr('No answer')}: ${none.join(', ')}'),
        ]));
      }
      body.append(card);
    }

    // The trainings of every week.
    body
      ..append(felgaArrow())
      ..append(el('h3', cls: 'felga-title', text: tr('Trainings every week')));
    final slots = [...book.slots]..sort((a, b) => a.weekday != b.weekday ? a.weekday - b.weekday : a.time.compareTo(b.time));
    for (final slot in slots) {
      body.append(el('div', cls: 'plan-line', children: [
        el('span', text: '${_dayName(slot.weekday)} · ${slot.time}'),
        _cross(tr('Delete this training'), () {
          felgaAsk(tr('Delete the training on {day} at {time}?', {'day': _dayName(slot.weekday), 'time': slot.time}), () {
            book.slots.removeWhere((s) => s.id == slot.id);
            changed();
            draw();
          });
        }),
      ]));
    }
    var day = DateTime.tuesday;
    final time = el('input', cls: 'plan-input', attrs: {'type': 'time', 'value': '19:00', 'aria-label': tr('Time')})
        as web.HTMLInputElement;
    final days = el('div', cls: 'chips plan-days');
    void drawDays() {
      days.textContent = '';
      for (var d = 1; d <= 7; d++) {
        final value = d;
        days.append(button(_dayShort(d), cls: 'chip${d == day ? ' selected' : ''}', ariaLabel: _dayName(d), onPressed: (_) {
          day = value;
          drawDays();
        }));
      }
    }

    drawDays();
    body.append(el('div', cls: 'plan-add', children: [
      days,
      el('div', cls: 'plan-add-row', children: [
        time,
        button(tr('Add training'), cls: 'cta plan-add-btn', onPressed: (_) {
          if (time.value.isEmpty) return;
          book.slots.add(PlanSlot(id: PlanBook.newId(), weekday: day, time: time.value));
          changed();
          draw();
        }),
      ]),
    ]));

    // The matches to come.
    body
      ..append(felgaArrow())
      ..append(el('h3', cls: 'felga-title', text: tr('Matches')));
    final today = planDate(now);
    final matches = [for (final m in book.matches) if (m.date.compareTo(today) >= 0) m]
      ..sort((a, b) => '${a.date} ${a.time}'.compareTo('${b.date} ${b.time}'));
    for (final match in matches) {
      final parts = match.date.split('-');
      final start = DateTime(int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2]),
          int.parse(match.time.split(':')[0]), int.parse(match.time.split(':')[1]));
      body.append(el('div', cls: 'plan-line', children: [
        el('span', text: _when(start)),
        _cross(tr('Delete this match'), () {
          felgaAsk(tr('Delete the match of {when}?', {'when': _when(start)}), () {
            book.matches.removeWhere((m) => m.id == match.id);
            changed();
            draw();
          });
        }),
      ]));
    }
    final date = el('input', cls: 'plan-input', attrs: {'type': 'date', 'value': today, 'min': today, 'aria-label': tr('Date')})
        as web.HTMLInputElement;
    final matchTime = el('input', cls: 'plan-input', attrs: {'type': 'time', 'value': '18:00', 'aria-label': tr('Time')})
        as web.HTMLInputElement;
    body.append(el('div', cls: 'plan-add', children: [
      el('div', cls: 'plan-add-row', children: [date, matchTime]),
      button(tr('Add match'), cls: 'cta plan-add-btn', onPressed: (_) {
        if (date.value.isEmpty || matchTime.value.isEmpty) return;
        book.matches.add(PlanMatch(id: PlanBook.newId(), date: date.value, time: matchTime.value));
        changed();
        draw();
      }),
    ]));

    // Who came: the terms of the last 3 weeks not confirmed yet, then everyone's count.
    body
      ..append(felgaArrow())
      ..append(el('h3', cls: 'felga-title', text: tr('Attendance')));
    final past = [
      for (final t in book.terms(now.subtract(const Duration(days: 21)), now))
        if (!book.confirmed(t.key)) t,
    ].reversed;
    for (final term in past) {
      final came = {
        for (final m in book.members)
          if (book.voteOf(term.key, m.id) == PlanVote.yes) m.id,
      };
      body.append(el('div', cls: 'plan-term plan-confirm', children: [
        el('p', cls: 'plan-when', children: [
          el('span', cls: 'plan-kind', text: term.match ? tr('Match') : tr('Training')),
          el('span', text: _when(term.start)),
        ]),
        el('p', cls: 'hint', text: tr('Who came?')),
        el('div', cls: 'plan-checks', children: [
          for (final m in book.members) _check(m.name, came.contains(m.id), (on) => on ? came.add(m.id) : came.remove(m.id)),
        ]),
        button(tr('Confirm'), cls: 'cta plan-add-btn', onPressed: (_) {
          book.confirm(term.key, came);
          changed();
          draw();
        }),
      ]));
    }
    if (book.came.isNotEmpty) {
      body.append(el('div', cls: 'felga-grid plan-stats', children: [
        el('span'),
        el('span', cls: 'felga-head', text: tr('Trainings')),
        el('span', cls: 'felga-head', text: tr('Matches')),
        for (final m in book.members) ...[
          el('span', cls: 'felga-cell name', text: m.name),
          el('span', cls: 'felga-cell num', text: () {
            final a = book.attendance(m);
            return '${a.trainings}/${a.trainingsOf}';
          }()),
          el('span', cls: 'felga-cell num', text: () {
            final a = book.attendance(m);
            return '${a.matches}/${a.matchesOf}';
          }()),
        ],
      ]));
    } else if (past.isEmpty) {
      body.append(el('p', cls: 'hint plan-empty', text: tr('After each training or match, confirm here who came.')));
    }

    // The members.
    body
      ..append(felgaArrow())
      ..append(el('h3', cls: 'felga-title', text: tr('Members')));
    for (final m in book.members) {
      body.append(el('div', cls: 'plan-line', children: [
        el('span', cls: 'plan-member', text: m.name),
        _cross(tr('Throw {name} out', {'name': m.name}), () {
          felgaAsk(tr('Do you want to throw {name} out of the Plan?', {'name': m.name}), () {
            book.members.removeWhere((x) => x.id == m.id);
            changed();
            draw();
          });
        }),
      ]));
    }
    late final ({web.HTMLElement line, web.HTMLInputElement input, void Function() fit}) newName;
    newName = felgaNameLine(
      label: tr('Name'),
      room: () => web.window.innerWidth - 170.0,
      onConfirm: (typed) {
        book.add(typed);
        changed();
        draw();
      },
    );
    body.append(el('div', cls: 'plan-new-member', children: [el('p', cls: 'hint', text: tr('Add a member')), newName.line]));
    newName.fit();
  };

  // What another phone changed comes in - checked at once and every 5 s -
  // drawn when nobody is typing.
  var later = false;
  bool typing() => web.document.activeElement?.tagName == 'INPUT';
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
    _top(ctx, entry),
    body,
    button(tr('Leave Plan'), cls: 'felga-delete', focusKey: 'plan-leave', onPressed: (_) {
      felgaAsk(tr('Are you sure you want to leave the Plan? You can always join again later with the password.'),
          () => _leave(ctx, entry));
    }),
  ]);
}

/// At the top, on the right: "settings +" - opened, the name of the Plan (a
/// new one typed on its line) and its password (pressed: copied), with
/// "Change password" under it.
web.HTMLElement _top(ViewContext ctx, PlanEntry entry) {
  final box = el('div', cls: 'plan-settings-box');
  void fill() {
    final now = planList().where((e) => e.id == entry.id).firstOrNull ?? entry;
    final name = felgaNameLine(
      label: tr('New name of the Plan'),
      value: now.name,
      room: () => web.window.innerWidth - 170.0,
      onConfirm: (typed) {
        _saveList([for (final e in planList()) e.id == entry.id ? PlanEntry(e.id, typed, e.password) : e]);
        _syncSoon();
        ctx.toast(tr('Name changed'));
      },
    );
    late final web.HTMLButtonElement shown;
    shown = button(now.password, cls: 'felga-password', ariaLabel: tr('Copy the password'), onPressed: (_) {
      felgaCopyText(shown.textContent ?? '');
      ctx.toast(tr('Copied'));
    });
    final change = button(tr('Change password'), cls: 'felga-change-pass', onPressed: (_) async {
      final next = await _changePassword(ctx, entry.id);
      if (next == null) return;
      shown.textContent = next;
      ctx.toast(tr('Password changed'));
    });
    final inner = el('div', cls: 'plan-settings', children: [
      el('p', cls: 'hint', text: tr('Name')),
      name.line,
      el('p', cls: 'hint', text: tr('password')),
      el('div', cls: 'felga-pass-row', children: [shown, change]),
    ]);
    box
      ..textContent = ''
      ..append(inner);
    name.fit();
    felgaSlideOpen(inner);
  }

  late final web.HTMLButtonElement plus;
  plus = felgaTurningPlus(
    cls: 'felga-pass-plus',
    focusKey: 'plan-settings',
    open: false,
    openLabel: tr('Close the settings'),
    closedLabel: tr('Open the settings'),
    onToggle: (open) {
      if (open) {
        fill();
      } else {
        final inner = box.firstElementChild;
        if (inner != null) felgaSlideShut(inner as web.HTMLElement);
      }
    },
  );
  return el('div', cls: 'plan-top', children: [
    el('p', cls: 'plan-title', text: entry.name.isEmpty ? tr('Plan') : entry.name),
    el('div', cls: 'plan-settings-line', children: [
      button(tr('settings'), cls: 'felga-pass-word', onPressed: (_) => plus.click()),
      plus,
    ]),
    box,
  ]);
}

/// A new password for the Plan [id]: online the old one leads nowhere, the
/// members stay in. Null when it cannot be changed now.
Future<String?> _changePassword(ViewContext ctx, String id) async {
  final entry = planList().where((e) => e.id == id).firstOrNull;
  if (entry == null) return null;
  final next = felgaNewPassword();
  final remote = felgaRemote();
  final copy = _copyOf(entry);
  if (remote != null && (copy.rev != 0 || copy.at != null)) {
    try {
      final at = copy.at;
      if (at == null || !await movePassword(remote, at, entry.name, entry.password, next, kind: planKind)) {
        throw StateError('not moved');
      }
    } on Object {
      ctx.toast(tr('The Plan could not be reached: try again.'));
      return null;
    }
  }
  _saveList([for (final e in planList()) e.id == id ? PlanEntry(e.id, e.name, next) : e]);
  final book = _bookOf(entry)..password = next;
  _write(entry.storageKey, book.toJson());
  _syncSoon();
  return next;
}

/// Leaves [entry]: off this phone; online this phone's name goes out.
void _leave(ViewContext ctx, PlanEntry entry) {
  final copy = _copyOf(entry);
  _saveList([for (final e in planList()) if (e.id != entry.id) e]);
  _write(entry.storageKey, null);
  _write(_syncKey(entry.id), null);
  _book = null;
  _bookId = null;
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
      book.members.removeWhere((m) => m.uid == me);
      await syncFelga(remote, at, online.withNow(book: book.toJson()), kind: planKind);
    } on Object {
      // No connection: the name stays until someone throws it out.
    }
  }();
}

web.HTMLButtonElement _cross(String label, void Function() onPressed) =>
    button('', cls: 'felga-reset-x', ariaLabel: label, onPressed: (_) => onPressed())
      ..append(svg('svg', attrs: {'viewBox': '0 0 24 24', 'aria-hidden': 'true'}, children: [
        svg('path', attrs: {'d': 'M6 6 L18 18 M18 6 L6 18'}),
      ]));

web.HTMLElement _check(String name, bool on, void Function(bool on) onChange) {
  final box = el('input', attrs: {'type': 'checkbox', if (on) 'checked': ''}) as web.HTMLInputElement;
  box.onChange.listen((_) => onChange(box.checked));
  return el('label', cls: 'plan-check', children: [box, el('span', text: name)]);
}
