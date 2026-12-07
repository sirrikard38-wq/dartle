import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:web/web.dart' as web;

import '../dartle.dart';
import 'dart_icon.dart';
import 'dart_shot_timing.dart';
import 'dom.dart';
import 'keyboard.dart';
import 'menu_add.dart';
import 'modal.dart';
import 'online_setup.dart';
import 'plan_screen.dart';
import 'sound.dart';
import 'swipes.dart';
import 'screen_overlays.dart';
import 'view_context.dart';
import 'club_screen.dart';

/// Where Felgalizacija is kept (this device only).
const String _key = 'dartle.felga.v1';

FelgaLedger? _ledger;

/// Whose book [_ledger] is.
String? _ledgerId;

/// The name box is open (after +, until X).
bool _adding = false;


/// A -1 or +1 pressed: for [_flashTime] that button, the name and the felgas
/// of that name flash white with black letters (soft, blurred edges), with
/// fireworks, and fade back. Each press has its own: one pressed while
/// another still shows does not cut it short.
class _Flash {
  _Flash(this.member, this.by, {this.gold = false});

  final FelgaMember member;
  final int by;

  /// The +1 that put [member] first (alone at the top): it flashes gold.
  final bool gold;
  final DateTime at = DateTime.now();

  Duration get age => DateTime.now().difference(at);
}

final List<_Flash> _flashes = [];
const Duration _flashTime = Duration(milliseconds: 1500);

/// The presses still showing, the oldest first.
List<_Flash> _live() => _flashes..removeWhere((f) => f.age >= _flashTime);

/// The latest press still showing that [where] picks; null for none.
_Flash? _latest(bool Function(_Flash f) where) => _live().where(where).lastOrNull;

/// The book of the Felgalizacija open.
FelgaLedger get _book {
  final open = _open;
  if (_ledgerId != open.id) {
    _ledger = null;
    _ledgerId = open.id;
  }
  return _ledger ??= FelgaLedger.fromJson(() {
    try {
      return web.window.localStorage.getItem(open.storageKey);
    } on Object {
      return null;
    }
  }());
}

void _save(FelgaLedger ledger) {
  try {
    web.window.localStorage.setItem(_open.storageKey, ledger.toJson());
  } on Object {
    // Kept for this visit only.
  }
  // Someone new here is in the club's Plan at once too.
  planFollowFelga(_open.password);
  _syncSoon();
}

// ------------------------------------------------------------------ online

/// Where a Felgalizacija's online bookkeeping is kept ([FelgaCopy.metaJson]).
String _syncKey(String id) => 'dartle.felga-sync.$id';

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

/// What this phone has of [entry].
FelgaCopy _copyOf(FelgaEntry entry) => FelgaCopy.fromMeta(
    name: entry.name, book: _read(entry.storageKey) ?? FelgaLedger().toJson(), meta: _read(_syncKey(entry.id)));

/// Keeps [copy] as what this phone has of [entry] (its name, and the password
/// in its book - changed on another phone - in the list).
void _keepCopy(FelgaEntry entry, FelgaCopy copy) {
  _write(entry.storageKey, copy.book);
  _write(_syncKey(entry.id), copy.metaJson());
  final password = FelgaLedger.fromJson(copy.book).password ?? entry.password;
  if (copy.name != entry.name || password != entry.password) {
    _saveList([for (final e in felgaList()) e.id == entry.id ? FelgaEntry(e.id, copy.name, password) : e]);
  }
}

/// The Felgalizacije being brought together with the one online now, and
/// those to be once more when that is done (each on its own: one changed
/// while another is on its way is not left waiting).
final Set<String> _syncing = {}, _syncAgain = {};
Timer? _syncTimer;

/// The open page, told that something came in from another phone: [book]
/// changed, [name] changed.
void Function({required bool book, required bool name})? _cameIn;

/// Something changed: online in a moment (many quick presses go as one).
void _syncSoon([Duration wait = const Duration(milliseconds: 400)]) {
  _syncTimer?.cancel();
  _syncTimer = Timer(wait, _syncOpen);
}

Future<void> _syncOpen() => _sync(_open);

/// [entry] and the one online brought together (see [putOnline]): the first
/// time it gets its address online and its password a note that leads there.
/// With no connection nothing happens: the next change or check tries again.
/// What changed here while it was on its way is kept too.
Future<void> _sync(FelgaEntry entry) async {
  if (_syncing.contains(entry.id)) {
    _syncAgain.add(entry.id);
    return;
  }
  final remote = felgaRemote();
  if (remote == null || !felgaList().any((e) => e.id == entry.id)) return;
  _syncing.add(entry.id);
  try {
    var before = _copyOf(entry);
    final start = FelgaLedger.fromJson(before.book);
    var ready = false;
    // Its password goes in its book (so every member's phone knows it) ...
    if (start.password == null) {
      start.password = entry.password;
      ready = true;
    }
    // ... and, going online the first time, its maker's name is their account's.
    _myUid ??= await remote.me();
    if (before.rev == 0 && start.claimByName(_playerName, _myUid!)) {
      start.note(_playerName, 'claim', {'member': start.memberOf(_myUid!)!.name});
      ready = true;
    }
    if (ready) {
      before = before.withNow(book: start.toJson());
      _write(entry.storageKey, before.book);
      if (_ledgerId == entry.id) _ledger?.takeFrom(start);
    }
    final after = await putOnline(remote, entry.password, before);
    final nowEntry = felgaList().where((e) => e.id == entry.id).firstOrNull;
    if (nowEntry == null) return; // deleted meanwhile
    final open = _open.id == entry.id;
    if (felgaTakenOut(before.book, after.book, await remote.me())) {
      _drop(nowEntry);
      if (open) _gone?.call(nowEntry);
      return;
    }
    final now = _copyOf(nowEntry);
    final book = now.book == before.book
        ? after.book
        : FelgaLedger.merged(
                FelgaLedger.fromJson(before.book), FelgaLedger.fromJson(now.book), FelgaLedger.fromJson(after.book))
            .toJson();
    final name = now.name == before.name ? after.name : now.name;
    _keepCopy(nowEntry, after.withNow(book: book, name: name));
    final passwordIn = FelgaLedger.fromJson(book).password != FelgaLedger.fromJson(now.book).password;
    final bookIn = book != now.book, nameIn = name != now.name || passwordIn;
    if (bookIn && _ledgerId == entry.id) _ledger?.takeFrom(FelgaLedger.fromJson(book));
    // A +1 or -1 pressed on another phone, while it is open here: the same
    // flash and fireworks as one pressed here (gold for the +1 that puts a
    // name first) and, for a +1, the boing.
    if (open && bookIn && !web.document.hidden) {
      final steps =
          FelgaLedger.freshSteps(FelgaLedger.fromJson(now.book), FelgaLedger.fromJson(book), DateTime.now());
      final shown = _ledgerId == entry.id ? _ledger : null;
      for (final step in steps) {
        final member = shown?.members.where((m) => m.name == step.args['member']).firstOrNull;
        if (member == null) continue;
        final by = step.what == 'plus' ? 1 : -1;
        final others = shown!.members.where((m) => m != member).fold(0, (most, m) => math.max(most, m.points));
        _flashes.add(_Flash(member, by, gold: by > 0 && member.points > others && member.points - 1 <= others));
      }
      if (steps.any((s) => s.what == 'plus')) playFelgaBoingFromAfar();
    }
    if (open && (bookIn || nameIn)) _cameIn?.call(book: bookIn, name: nameIn);
  } on Object {
    // No connection (or not set up online): tried again later.
  } finally {
    _syncing.remove(entry.id);
    // Someone who came in on another phone: in the club's Plan too.
    planFollowFelga(entry.password);
    if (_syncAgain.remove(entry.id)) Timer.run(() => _sync(entry));
  }
}

/// The open page, told that its Felgalizacija left this phone (its name
/// was taken out on another one).
void Function(FelgaEntry entry)? _gone;

/// [entry] off this phone: its place in the list, its book, its online
/// bookkeeping (online it stays for the others).
void _drop(FelgaEntry entry) {
  _saveList([for (final e in felgaList()) if (e.id != entry.id) e]);
  _write(entry.storageKey, null);
  _write(_syncKey(entry.id), null);
  if (_ledgerId == entry.id) {
    _ledger = null;
    _ledgerId = null;
  }
}

/// "You are no longer a member of the Felgalizacija ...".
String _takenOutText(FelgaEntry entry) => entry.name.isEmpty
    ? tr('You are no longer a member of the Felgalizacija.')
    : tr('You are no longer a member of the Felgalizacija {name}.', {'name': entry.name});

DateTime _lastMenuCheck = DateTime.fromMillisecondsSinceEpoch(0);

/// From the menu: each Felgalizacija on this phone that is online looked at;
/// one this phone's name was taken out of (on another phone) leaves the
/// phone, with a message, and the menu is drawn without it ([stillShown]).
Future<void> _checkTakenOut(ViewContext ctx, bool Function() stillShown) async {
  final now = DateTime.now();
  if (now.difference(_lastMenuCheck) < const Duration(seconds: 10)) return;
  _lastMenuCheck = now;
  final remote = felgaRemote();
  if (remote == null) return;
  final online = [for (final e in felgaList()) if (_copyOf(e).rev > 0) e];
  if (online.isEmpty) return; // never online: no need to sign in
  try {
    final me = await remote.me();
    var dropped = false;
    for (final entry in online) {
      final copy = _copyOf(entry);
      final place = copy.at ?? felgaKey(entry.password);
      // Not written since: nobody could have taken this phone out (a few
      // bytes asked, not the whole book).
      if (!copy.changed && await remote.revOf(place) == copy.rev) continue;
      final there = await remote.fetch(place);
      // Against what was online when they last matched: a name this phone
      // has just taken (joined, not online yet) is not one taken out of it.
      if (there == null || there.isNote || !felgaTakenOut(copy.baseBook ?? copy.book, there.book, me)) continue;
      _drop(entry);
      ctx.toast(_takenOutText(entry));
      dropped = true;
    }
    if (dropped && stillShown()) ctx.rerender();
  } on Object {
    // No connection: looked at the next time.
  }
}

/// The open page's "Log change", drawn again (a line written from the top
/// of the page: the password copied or changed, a new name).
void Function()? _redrawLog;

/// This phone's account, once it is known (signed in).
String? _myUid;

/// Who does something here, as the log writes it: this phone's name in
/// [book] - or the player's name, before it has one.
String _who(FelgaLedger book) =>
    (_myUid == null ? null : book.memberOf(_myUid!)?.name) ?? (_playerName.isEmpty ? '?' : _playerName);

/// The player's name (for "that is me"), set when a page is built.
String _playerName = '';

/// Typing (a box has the cursor, or the money keys are up): the page is not
/// drawn again under the fingers - it is when the typing is over.
bool get _typing =>
    web.document.activeElement?.tagName == 'INPUT' ||
    (web.document.body?.classList.contains('money-pad-open') ?? false);

/// Someone typed the club's [password] and this phone has no Felgalizacija
/// with it: the one online (null when none has it; it throws when it cannot
/// be reached), with the names nobody has said "that is me" of. Its join
/// (with the name pressed, or null: the player as a new name - or back, when
/// this phone's account is one of its members already) puts it on this phone
/// and online; it is not opened.
Future<ClubPart?> felgaFind(ViewContext ctx, String password) async {
  final remote = felgaRemote();
  if (remote == null) return null;
  final found = await findFelga(remote, password);
  if (found == null) return null;
  final me = await remote.me();
  final RemoteFelga online = found.felga;
  // One from before addresses (at the place of its password) moves when it goes online.
  final at = found.at == felgaKey(password) ? null : found.at;
  // On this phone already: under the club's older password (changed on
  // another phone, and this phone's Plan heard of it first, say), or joined
  // meanwhile. Never added once more.
  FelgaEntry? had() =>
      felgaList().where((e) => e.password == password || (at != null && _copyOf(e).at == at)).firstOrNull;
  final book = FelgaLedger.fromJson(online.book);
  final mine = book.memberOf(me) != null;
  return (
    here: had() != null,
    names: mine ? <String>[] : [for (final m in book.unsynced) m.name],
    taken: mine ? <String>[] : [for (final m in book.members) if (m.uid != null && m.uid != me) m.name],
    // Someone else's name, or one thrown out or gone: not taken in on its own.
    barred: {
      for (final m in book.members)
        if (m.uid != null && m.uid != me) m.name.trim().toLowerCase(),
      for (final l in book.log)
        if (l.what == 'remove') (l.args['member'] ?? '').trim().toLowerCase() else if (l.what == 'leave') l.who.trim().toLowerCase(),
    },
    mine: mine,
    join: (String? name) {
      // Already here: it only takes this password (nothing in its log).
      if (had() case final entry?) {
        final now = FelgaEntry(entry.id, entry.name, password);
        if (entry.password != password) _saveList([for (final e in felgaList()) e.id == entry.id ? now : e]);
        _sync(now);
        return;
      }
      final member = name == null ? null : book.unsynced.where((m) => m.name == name).firstOrNull;
      final String what;
      if (mine) {
        what = 'back';
      } else if (member != null) {
        member.uid = me;
        what = 'clubAs';
      } else if (name != null && book.moveTo(name, me)) {
        what = 'moved'; // back on a new phone
      } else {
        book.add(book.freeName(ctx.game.playerName), uid: me);
        what = 'clubNew';
      }
      _myUid = me;
      _playerName = ctx.game.playerName;
      book.note(ctx.game.playerName, what, {'member': book.memberOf(me)?.name ?? ctx.game.playerName});
      final entry = FelgaEntry('${DateTime.now().millisecondsSinceEpoch}', online.name, password);
      _saveList([...felgaList(), entry]);
      final copy = FelgaCopy(
          name: online.name, book: online.book, rev: online.rev, baseName: online.name, baseBook: online.book, at: at);
      _keepCopy(entry, copy.withNow(book: book.toJson()));
      _sync(entry); // the name now this phone's (or the new one) online
    },
  );
}

/// Felgalizacija: the club's money at the top; the names by felgas with their
/// fines (a felga is 0,50 €); under a long arrow the names, each with -1 and
/// +1, and under them a + that opens a box for a new name (confirmed with the
/// tick; the + turns into an X, which closes it); under another arrow what
/// each paid (a box adds to it), still to pay and paid; the club money (added
/// above zero, spent below); and the history of the felgas.
///
/// A change does not draw the whole page again: each part is filled anew in
/// its place, and the box for a new name stays as it is - so the phone's
/// keyboard stays up and the page does not jump.
web.HTMLElement buildFelgaScreen(ViewContext ctx) {
  // None left to show: the menu.
  if (felgaList().isEmpty) Timer.run(() => ctx.showPage(MenuPage.home));
  final ledger = _book;

  web.HTMLElement part() => el('div', cls: 'felga-part');
  // The second part (the names with -1 and +1, the + and the box for a new
  // name): all of it a tenth smaller.
  web.HTMLElement smallPart() => el('div', cls: 'felga-part felga-small');
  final moneyPart = el('div', cls: 'felga-money-rows'), owesPart = part(), namesPart = smallPart();
  final newNamePart = smallPart(), togglePart = smallPart(), paidPart = part(), resetPart = part(), historyPart = part();
  void fill(web.HTMLElement into, List<web.HTMLElement> children) {
    into.textContent = '';
    for (final child in children) {
      into.append(child);
    }
  }

  late final void Function() refresh;
  void changed() {
    _save(ledger);
    refresh();
  }

  // "Log change": what was done, by whom, by date.
  final logPart = el('div', cls: 'felga-part felga-log-part');
  void note(String what, [Map<String, String> args = const {}]) {
    ledger.note(_who(ledger), what, args);
    _drawLog(logPart, ledger);
  }

  _redrawLog = () => _drawLog(logPart, ledger);

  // The box for a new name: 10 letters wide, wider as a longer name is typed,
  // in the middle of the screen, its tick to the right of it; Enter or the
  // tick adds the name and the box is empty and ready for the next one.
  void openNameBox({required bool focus, bool slide = false}) {
    final input = el('input', cls: 'felga-input', attrs: {
      'type': 'text',
      'maxlength': '40',
      'autocomplete': 'off',
      'enterkeyhint': 'done',
      'aria-label': tr('Name'),
    }) as web.HTMLInputElement;
    void fit() => fitToText(input, minCh: 10, room: () => web.window.innerWidth - 130.0);
    fit();
    // The new name comes in over the +; the page moves up by its row at once,
    // so the +, the box and everything under them stay where they are on the
    // screen (no late jump of the page to keep the box in sight).
    void confirm() {
      // A name that is there already: two of one name would become one.
      if (ledger.hasName(input.value)) {
        ctx.toast(tr('{name} is already in it.', {'name': input.value.trim()}));
        return;
      }
      if (input.value.trim().isNotEmpty) {
        final before = input.getBoundingClientRect().top;
        ledger.add(input.value);
        note('add', {'member': input.value.trim()});
        input.value = '';
        fit();
        changed();
        final moved = input.getBoundingClientRect().top - before;
        if (moved.abs() >= 0.5) web.window.scrollBy(web.ScrollToOptions(top: moved, behavior: 'instant'));
      }
      input.focus(web.FocusOptions(preventScroll: true));
    }

    input.onInput.listen((_) => fit());
    input.onKeyDown.listen((event) {
      if (event.key == 'Enter') {
        event.preventDefault();
        confirm();
      }
    });
    final tick = button('', cls: 'felga-tick', ariaLabel: tr('Confirm the name'), onPressed: (_) => confirm())
      ..append(svg('svg', attrs: {'viewBox': '0 0 24 24', 'aria-hidden': 'true'}, children: [
        svg('path', attrs: {'d': 'M4 12.5 L9.5 18 L20 6'}),
      ]));
    // Pressed, the tick leaves the typing in the box (the keyboard stays up).
    tick.onMouseDown.listen((event) => event.preventDefault());
    final row = el('div', cls: 'felga-new', children: [el('span'), input, tick]);
    fill(newNamePart, [row]);
    if (slide) _slideOpen(row);
    if (focus) input.focus();
  }

  // A flash goes on where it was if a part is filled again meanwhile.
  T flash<T extends web.HTMLElement>(T element, _Flash? press) {
    if (press != null) {
      element.classList.add('flash');
      if (press.gold) element.classList.add('gold');
      element.style.animationDelay = '-${press.age.inMilliseconds}ms';
    }
    return element;
  }

  // Felgas never go below 0: a -1 on 0 does nothing.
  web.HTMLElement step(FelgaMember member, int by) => flash(
      button(by > 0 ? '+1' : '-1',
          cls: 'felga-step',
          ariaLabel: by > 0
              ? tr('{name}: one point more', {'name': member.name})
              : tr('{name}: one point less', {'name': member.name}),
          onPressed: (_) {
            // The most felgas of the others: a +1 that goes past it (from a
            // tie or from behind) puts this name first - in gold.
            int others() => ledger.members.where((m) => m != member).fold(0, (most, m) => math.max(most, m.points));
            if (!ledger.step(member, by, DateTime.now())) return;
            if (by > 0) playFelgaBoing(); // every +1: boing
            final first = by > 0 && member.points > others() && member.points - 1 <= others();
            note(by > 0 ? 'plus' : 'minus', {'member': member.name});
            _flashes.add(_Flash(member, by, gold: first));
            changed();
          }),
      _latest((f) => f.member == member && f.by == by));

  // A money box: four digits wide (wider for a longer number), the grey €
  // after it, written with a dot for thousands and a comma for decimals while
  // it is typed. It opens no phone keyboard but the page's own number keys
  // (a phone keyboard cannot be given a minus or a comma): they rise from the
  // foot of the screen with − and , in their bottom left corner. The cursor
  // always goes to the end. The number is confirmed ([onConfirm]) with the
  // tick of those keys, or when the box is left.
  web.HTMLElement moneyBox(String label, void Function(int cents) onConfirm) {
    final input = el('input', cls: 'money-input', attrs: {
      'type': 'text',
      'inputmode': 'none',
      'autocomplete': 'off',
      'aria-label': label,
    }) as web.HTMLInputElement;
    void fit() => input.style.width = '${math.max(4, input.value.length)}ch';
    void toEnd() => Timer.run(() {
          final end = input.value.length;
          input.setSelectionRange(end, end);
        });
    fit();
    var last = '';
    // Typed on a real keyboard (a computer): a minus anywhere turns the sign,
    // a dot at the end is the decimal comma.
    input.onInput.listen((_) {
      var text = input.value;
      final minuses = '-'.allMatches(text).length;
      final digits = text.replaceAll('-', '');
      if (minuses > '-'.allMatches(last).length) {
        text = last.startsWith('-') ? digits : '-$digits';
      } else {
        text = minuses > 0 && last.startsWith('-') ? '-$digits' : digits;
      }
      if (text.endsWith('.')) text = '${text.substring(0, text.length - 1)},';
      input.value = last = formatTypedEuro(text);
      fit();
    });
    var confirming = false;
    void confirm() {
      if (confirming) return;
      final cents = parseEuroCents(input.value);
      input.value = last = '';
      fit();
      if (cents == null || cents == 0) return;
      confirming = true;
      onConfirm(cents);
    }

    input.onFocus.listen((_) {
      toEnd();
      _pad.open(input, (change) {
        input.value = last = formatTypedEuro(change(input.value));
        fit();
        toEnd();
      });
    });
    input.onClick.listen((_) => toEnd());
    input.onBlur.listen((_) {
      _pad.close(input);
      confirm();
    });
    input.onKeyDown.listen((event) {
      if (event.key == 'Enter') {
        event.preventDefault();
        input.blur();
      }
    });
    return el('label', cls: 'money', children: [input, el('span', cls: 'euro', text: '€')]);
  }

  // While the + is open: a line under a name, over it, to type a new name;
  // taken when the keyboard goes down (the box is left) or with Enter.
  web.HTMLElement memberLine(FelgaMember member) {
    final input = el('input', cls: 'felga-member-input', attrs: {
      'type': 'text',
      'maxlength': '40',
      'autocomplete': 'off',
      'enterkeyhint': 'done',
      'aria-label': tr('New name of {name}', {'name': member.name}),
    }) as web.HTMLInputElement
      ..value = member.name;
    void take() {
      final typed = input.value.trim();
      if (typed.isEmpty || typed == member.name) {
        input.value = member.name;
        return;
      }
      if (ledger.hasName(typed, except: member)) {
        ctx.toast(tr('{name} is already in it.', {'name': typed}));
        input.value = member.name;
        return;
      }
      final was = member.name;
      ledger.rename(member, typed);
      note('rename', {'from': was, 'to': member.name});
      changed();
    }

    input.onKeyDown.listen((event) {
      if (event.key != 'Enter') return;
      event.preventDefault();
      take();
      input.blur();
    });
    input.onBlur.listen((_) => take());
    return input;
  }

  // The + under the names: pressed, it turns into an X (over a second), the
  // box for a new name glides open under it and an x comes right of each
  // name's +1 (to take them out); the X takes them away.
  web.HTMLElement toggleButton() => _turningPlus(
        cls: 'felga-toggle',
        focusKey: 'felga-toggle',
        open: _adding,
        openLabel: tr('Stop adding names'),
        closedLabel: tr('Add a name'),
        onToggle: (open) {
          _adding = open;
          namesPart.classList.toggle('removing', open);
          if (open) {
            openNameBox(focus: true, slide: true);
          } else {
            final row = newNamePart.firstElementChild;
            if (row != null) _slideShut(row as web.HTMLElement);
          }
        },
      );

  // Where each row of the two sorted lists is, before a change...
  Map<String, double> rowTops() {
    final tops = <String, double>{};
    for (final part in [owesPart, paidPart]) {
      final cells = part.querySelectorAll('[data-row]');
      for (var i = 0; i < cells.length; i++) {
        final cell = cells.item(i) as web.HTMLElement;
        tops.putIfAbsent(cell.getAttribute('data-row')!, () => cell.getBoundingClientRect().top);
      }
    }
    return tops;
  }

  // ...and after it each row glides from where it was to its new place: two
  // names that change places move towards each other at the same time.
  void slideRows(Map<String, double> before) {
    if (before.isEmpty || wantsLessMotion) return;
    final moved = <web.HTMLElement>[];
    for (final part in [owesPart, paidPart]) {
      final cells = part.querySelectorAll('[data-row]');
      for (var i = 0; i < cells.length; i++) {
        final cell = cells.item(i) as web.HTMLElement;
        final was = before[cell.getAttribute('data-row')];
        if (was == null) continue;
        final dy = was - cell.getBoundingClientRect().top;
        if (dy.abs() < 1) continue;
        cell.style
          ..transition = 'none'
          ..transform = 'translateY(${dy}px)';
        moved.add(cell);
      }
    }
    if (moved.isEmpty) return;
    moved.first.getBoundingClientRect(); // so that the start is drawn
    for (final cell in moved) {
      cell.style
        ..transition = 'transform 450ms cubic-bezier(0.4, 0, 0.2, 1)'
        ..transform = '';
    }
  }

  refresh = () {
    _drawLog(logPart, ledger);
    final before = rowTops();
    final anyone = ledger.members.isNotEmpty;
    // The two sums one under the other, at the top on the right ([_topPart]).
    fill(moneyPart, [
      el('span', cls: 'felga-money-words', text: tr('Money in the club')),
      el('strong', text: formatEuro(ledger.currentCents)),
      el('span', cls: 'felga-money-words', text: tr('Owed to the club')),
      el('strong', text: formatEuro(ledger.owedTotalCents)),
    ]);
    // Right under the money: the felgas and the fines, most first, each
    // place numbered on the left (1. at the top). The numbers stay where they
    // are; the rest of a row moves when the order changes.
    fill(owesPart, [
      if (anyone) ...[
        el('div', cls: 'felga-grid owes', children: [
          el('span'),
          el('span'),
          el('span', cls: 'felga-head felgas', text: 'Felga'),
          el('span', cls: 'felga-head', text: tr('Fine')),
          for (final (place, member) in ledger.byPoints.indexed) ...[
            el('span', cls: 'felga-cell place', text: '${place + 1}.'),
            // First (and every name level with it): a small crown over the name.
            el('span', cls: 'felga-cell name', attrs: {'data-row': 'o:${member.name}'}, children: [
              el('span', cls: 'felga-leader-name', children: [
                textNode(member.name),
                if (member.points > 0 && member.points == ledger.byPoints.first.points) _crown(),
              ]),
            ]),
            flash(
                el('span', cls: 'felga-cell num felgas', attrs: {'data-row': 'o:${member.name}'}, children: [
                  el('span', children: [
                    textNode('${member.points}'),
                    // Every press still showing has its own fireworks.
                    for (final press in _live())
                      if (press.member == member) _sparks(inward: press.by < 0, stars: press.gold, age: press.age),
                  ]),
                ]),
                _latest((f) => f.member == member)),
            // The fine, and right of it, while the flash lasts, +1 or -1 (what
            // was pressed) fading in and out with it - outside the list, so
            // the list stays in the middle.
            el('span', cls: 'felga-cell num fine', attrs: {'data-row': 'o:${member.name}'}, children: [
              textNode(formatEuro(ledger.owedCents(member))),
              if (_latest((f) => f.member == member) case final press?)
                flash(el('span', cls: 'felga-delta', text: press.by > 0 ? '+1' : '-1'), press),
            ]),
          ],
        ]),
        _arrow(),
      ],
    ]);
    // The names, with -1 and +1 one under the other (as wide as the longest
    // name), and right of +1 an x to take the name out - seen only while the
    // + is open (an X); its room is always kept (an empty column on the left
    // too), so nothing moves. Under them the box for a new one, and the +.
    // In a club the x throws out of the whole club.
    final inClub = clubHas(_open.password);
    fill(namesPart, [
      if (anyone)
        el('div', cls: 'felga-names', children: [
          for (final member in ledger.byName) ...[
            el('span'),
            step(member, -1),
            el('span', cls: 'felga-name-cell', children: [
              flash(el('span', cls: 'felga-name', text: member.name), _latest((f) => f.member == member)),
              memberLine(member),
            ]),
            step(member, 1),
            button('',
                cls: 'felga-remove',
                ariaLabel: inClub
                    ? tr('Throw {name} out of the club', {'name': member.name})
                    : tr('Throw {name} out', {'name': member.name}), onPressed: (_) {
              _ask(
                  inClub
                      ? tr('Do you want to throw {name} out of the club?', {'name': member.name})
                      : tr('Do you want to throw {name} out of the Felgalizacija?', {'name': member.name}), () {
                ledger.remove(member);
                note('remove', {'member': member.name});
                _flashes.removeWhere((f) => f.member == member);
                changed();
                // In a club: out of the whole club - its Plan too - and a new
                // club password.
                if (inClub) {
                  clubThrowOut(ctx, _open.password, name: member.name, uid: member.uid, felgaId: _open.id);
                  return;
                }
                // Someone thrown out: a new password, so the old one lets
                // nobody back in (the others stay in and see the new one).
                final here = ctx.here();
                clubChangePassword(ctx, felgaId: _open.id).then((next) {
                  if (next != null && here()) ctx.toast(tr('Password changed'));
                });
              });
            })
              ..append(svg('svg', attrs: {'viewBox': '0 0 24 24', 'aria-hidden': 'true'}, children: [
                svg('path', attrs: {'d': 'M6 6 L18 18 M18 6 L6 18'}),
              ])),
          ],
        ]),
    ]);
    fill(togglePart, [toggleButton()]);
    // What each paid, whoever owes the most first: a number in the box is
    // added to Paid (or taken off, below zero), and the box is empty again.
    fill(paidPart, [
      if (anyone) ...[
        _arrow(),
        el('h3', cls: 'felga-title', text: tr('Payments')),
        el('div', cls: 'felga-grid paid', children: [
          el('span'),
          el('span'),
          el('span', cls: 'felga-head', text: tr('Owed')),
          el('span', cls: 'felga-head', text: tr('Paid')),
          for (final member in ledger.byName) ...[
            el('span', cls: 'felga-cell name', text: member.name, attrs: {'data-row': 'p:${member.name}'}),
            moneyBox(tr('{name} paid', {'name': member.name}), (cents) {
              member.paidCents += cents;
              note('paid', {'member': member.name, 'cents': '$cents'});
              changed();
            })
              ..setAttribute('data-row', 'p:${member.name}'),
            el('span',
                cls: 'felga-cell num',
                text: formatEuro(ledger.debtCents(member)),
                attrs: {'data-row': 'p:${member.name}'}),
            el('span',
                cls: 'felga-cell num',
                text: formatEuro(member.paidCents),
                attrs: {'data-row': 'p:${member.name}'}),
          ],
        ]),
      ],
    ]);
    // Reset, asked twice: the numbers above back to 0; the felgas by date
    // stay, added up in a line "From ... to ..." (or added to the line of the
    // same days, or deleted for good).
    fill(resetPart, [
      button(tr('Reset'), cls: 'felga-reset-all', focusKey: 'felga-reset', onPressed: (_) {
        _ask(tr('Are you sure you want to reset all the data?'), () {
          _ask(
              tr('Are you really 100% million billion percent sure? Only the Felgalizacija\'s numbers of now are '
                  'reset: the felgas in the history are not deleted.'), () {
            void reset(FelgaResetKeep keep) {
              ledger.reset(DateTime.now(), keep: keep);
              note('reset');
              _flashes.clear(); // no flash goes on over the zeros
              changed();
            }

            final same = ledger.sameDaysAs(DateTime.now());
            if (same == null) {
              reset(FelgaResetKeep.record);
              return;
            }
            _choose(tr('There is already a record from {from} to {to}. Add these to it, or delete them forever?',
                {'from': same.from, 'to': same.to}), [
              (tr('Add them up'), () => reset(FelgaResetKeep.merge)),
              (tr('Delete forever'), () => reset(FelgaResetKeep.discard)),
            ]);
          });
        });
      }),
    ]);
    // Felgas by date: today's in the middle, under the day; under them, a
    // little apart, each day before as a line "Felgas 23.11.2026" on the right
    // (the latest first) that opens its names; then "History" and a line
    // "From ... to ..." for each reset, the latest first.
    final days = ledger.currentDays, resets = ledger.periods;
    final today = felgaDate(DateTime.now());
    final byDate = _byDate(days);
    final todays = byDate[today];
    final earlier = [for (final e in byDate.entries) if (e.key != today) e];
    // A line gone: saved; the part drawn again only if its list is empty now.
    void gone() {
      _save(ledger);
      final left = _byDate(ledger.currentDays).keys.where((d) => d != today);
      if (ledger.periods.isEmpty || left.isEmpty) refresh();
    }

    fill(historyPart, [
      if (days.isNotEmpty || resets.isNotEmpty) ...[
        _arrow(),
        el('h3', cls: 'felga-title', text: tr('Felgas by date')),
        el('div', cls: 'felga-history', children: [
          if (todays != null) ...[
            el('p', cls: 'felga-day-date', text: today),
            _dayGrid(todays, ledger.priceCents),
          ],
          if (earlier.isNotEmpty)
            el('div', cls: 'felga-days', children: [
              for (final MapEntry(key: date, value: names) in earlier)
                _dayLine(date, names, ledger.priceCents, onDelete: () {
                  ledger.deleteDay(date);
                  note('deleteDay', {'date': date});
                  gone();
                }),
            ]),
          if (resets.isNotEmpty)
            el('div', cls: 'felga-resets', children: [
              el('p', cls: 'felga-history-label', text: tr('History')),
              for (final reset in resets)
                _resetLine(reset, onDelete: () {
                  ledger.deletePeriod(reset);
                  note('deletePeriod', {'from': reset.from, 'to': reset.to});
                  gone();
                }),
            ]),
        ]),
      ],
    ]);
    slideRows(before);
  };

  refresh();
  namesPart.classList.toggle('removing', _adding);
  if (_adding) openNameBox(focus: false);

  // Shared online: what another phone changed comes in - checked at once and
  // every 5 s while the page is open and seen - and is drawn in its place
  // (not while typing: then when the typing ends).
  _playerName = ctx.game.playerName;
  var drawLater = false, renameLater = false;
  late final web.HTMLElement screen;
  void draw() {
    if (renameLater) {
      renameLater = drawLater = false;
      ctx.rerender();
    } else if (drawLater) {
      drawLater = false;
      refresh();
    }
  }

  // Taken out on another phone: gone from this one, back to the menu.
  _gone = (entry) {
    try {
      web.window.sessionStorage.removeItem(_openKey);
    } on Object {
      // The menu shows anyway.
    }
    ctx.toast(_takenOutText(entry));
    if (screen.isConnected) ctx.showPage(MenuPage.home);
  };
  _cameIn = ({required bool book, required bool name}) {
    if (!screen.isConnected) return;
    drawLater |= book;
    renameLater |= name;
    if (!_typing) draw();
  };
  Timer.periodic(const Duration(seconds: 5), (timer) {
    if (!screen.isConnected) {
      timer.cancel();
      return;
    }
    if (!_typing) draw();
    if (!web.document.hidden) _syncOpen();
  });
  _syncSoon(Duration.zero);

  return screen = el('main', cls: 'screen felga', children: [
    _topPart(ctx, moneyPart, _open, price: () => ledger.priceCents, onPrice: (cents, all) {
      ledger.setPrice(cents, applyToAll: all);
      note(all ? 'priceAll' : 'price', {'cents': '$cents'});
      changed();
    }),
    owesPart,
    namesPart,
    togglePart,
    newNamePart,
    paidPart,
    resetPart,
    historyPart,
    logPart,
    // At the very foot, on the right: the Felgalizacija off this phone only,
    // asked once.
    button(tr('Leave Felgalizacija'), cls: 'felga-delete', focusKey: 'felga-delete', onPressed: (_) {
      _ask(
          tr('Are you sure you want to leave the Felgalizacija? You can always join again later with the password.'),
          () => _deleteOpen(ctx));
    }),
  ]);
}

/// Whether each day of the log is open (by its date); a day not in it is open
/// when it is today.
final Map<String, bool> _logOpen = {};

/// "Log change": under its arrow and title, a line for each day (the latest
/// first, today's open) that opens what was done on it - the time, who and
/// what - the latest first.
void _drawLog(web.HTMLElement into, FelgaLedger ledger) =>
    drawChangeLog(into, ledger.log, _logText, _logOpen, title: tr('Log change'));

/// A log of changes ([log]) drawn into [into]: under its arrow and [title],
/// a line for each day (the latest first, today's open unless [open] says
/// otherwise) that opens what was done on it - the time and [text] of each
/// line, the latest first. The Felgalizacija's and the Plan's.
void drawChangeLog(web.HTMLElement into, List<FelgaLogEntry> log, String Function(FelgaLogEntry entry) text,
    Map<String, bool> open,
    {required String title}) {
  into.textContent = '';
  if (log.isEmpty) return;
  final byDay = <String, List<FelgaLogEntry>>{};
  for (final entry in log.reversed) {
    (byDay[felgaDate(entry.at)] ??= []).add(entry);
  }
  final today = felgaDate(DateTime.now());
  String two(int n) => n.toString().padLeft(2, '0');
  final list = el('div', cls: 'felga-log');
  for (final MapEntry(key: date, value: lines) in byDay.entries) {
    final day = el('div', cls: 'felga-log-day');
    web.HTMLElement body() => el('div', cls: 'felga-log-lines', children: [
          for (final entry in lines)
            el('p', cls: 'felga-log-line', children: [
              el('span', cls: 'felga-log-time', text: '${two(entry.at.hour)}:${two(entry.at.minute)}'),
              el('span', cls: 'felga-log-text', text: text(entry)),
            ]),
        ]);
    web.HTMLElement? shown = (open[date] ?? date == today) ? body() : null;
    late final web.HTMLButtonElement head;
    head = button(date, cls: 'felga-reset-link', attrs: {'aria-expanded': '${shown != null}'}, onPressed: (_) {
      final was = shown;
      if (was == null) {
        open[date] = true;
        final opened = body();
        shown = opened;
        day.append(opened);
        _slideOpen(opened);
      } else {
        open[date] = false;
        shown = null;
        _slideShut(was);
      }
      head.setAttribute('aria-expanded', '${shown != null}');
    });
    day.append(head);
    if (shown case final body?) day.append(body);
    list.append(day);
  }
  into
    ..append(_arrow())
    ..append(el('h3', cls: 'felga-title', text: title))
    ..append(list);
}

/// One line of the log in words: "Riko: +1 felga to Tin".
String _logText(FelgaLogEntry entry) {
  final a = entry.args;
  final who = entry.who;
  final member = a['member'] ?? '';
  String amount() => formatEuro(int.tryParse(a['cents'] ?? '') ?? 0);
  return switch (entry.what) {
    'plus' => tr('{who}: +1 felga to {member}', {'who': who, 'member': member}),
    'minus' => tr('{who}: -1 felga to {member}', {'who': who, 'member': member}),
    'add' => tr('{who}: added {member}', {'who': who, 'member': member}),
    'remove' => tr('{who}: threw {member} out', {'who': who, 'member': member}),
    'rename' => tr('{who}: renamed {from} to {to}', {'who': who, 'from': a['from'] ?? '', 'to': a['to'] ?? ''}),
    'paid' => tr('{who}: entered {amount} paid by {member}', {'who': who, 'amount': amount(), 'member': member}),
    'price' => tr('{who}: felga cost set to {amount}', {'who': who, 'amount': amount()}),
    'priceAll' => tr('{who}: felga cost set to {amount}, for every felga', {'who': who, 'amount': amount()}),
    'reset' => tr('{who}: reset', {'who': who}),
    'deleteDay' => tr('{who}: deleted the felgas of {date}', {'who': who, 'date': a['date'] ?? ''}),
    'deletePeriod' => tr('{who}: deleted the record {from} - {to}', {'who': who, 'from': a['from'] ?? '', 'to': a['to'] ?? ''}),
    'name' => tr('{who}: renamed the Felgalizacija to {to}', {'who': who, 'to': a['to'] ?? ''}),
    'password' => tr('{who}: changed the password', {'who': who}),
    'copy' => tr('{who}: copied the password', {'who': who}),
    'joinAs' => tr('{who}: joined as {member}', {'who': who, 'member': member}),
    'joinNew' => tr('{who}: joined as a new member', {'who': who}),
    'clubAs' => tr('{who}: joined the club as {member}', {'who': who, 'member': member}),
    'clubNew' => tr('{who}: joined the club as a new member', {'who': who}),
    'back' => tr('{who}: joined again', {'who': who}),
    'claim' => tr('{who}: linked to {member}', {'who': who, 'member': member}),
    'moved' => tr('{who}: is {member} again, on a new phone', {'who': who, 'member': member}),
    'leave' => tr('{who}: left', {'who': who}),
    _ => '$who: ${entry.what}',
  };
}

/// The days of [days] (the latest first), each with its names, the most
/// felgas first.
Map<String, List<FelgaDay>> _byDate(List<FelgaDay> days) {
  final byDate = <String, List<FelgaDay>>{};
  for (final day in days) {
    (byDate[day.date] ??= []).add(day);
  }
  for (final names in byDate.values) {
    names.sort((a, b) => b.count.compareTo(a.count));
  }
  return byDate;
}

/// Deletes the Felgalizacija open from this phone - its book and its place in
/// the list - and goes to the menu ("You left the Felgalizacija"). Online it stays
/// for the others: this phone's name is taken out of it and its password
/// changed (see [_leaveOnline]).
void _deleteOpen(ViewContext ctx) {
  final entry = _open;
  final copy = _copyOf(entry);
  _drop(entry);
  try {
    web.window.sessionStorage.removeItem(_openKey);
  } on Object {
    // Kept for this visit only.
  }
  _flashes.clear();
  _openResets.clear();
  _adding = false;
  ctx.showPage(MenuPage.home);
  ctx.toast(tr('You left the Felgalizacija'));
  // Kept until it is done online (no connection now: done later).
  _saveLeaves([..._leaves(), (password: entry.password, name: entry.name, book: copy.book, meta: copy.metaJson())]);
  _leaveOnline(entry, copy);
}

/// Where the leavings not yet done online are kept (this phone only).
const String _leavesKey = 'dartle.felga-leaving';

typedef _Leave = ({String password, String name, String book, String meta});

List<_Leave> _leaves() {
  try {
    return [
      for (final e in (jsonDecode(_read(_leavesKey) ?? '[]') as List<Object?>).cast<Map<String, Object?>>())
        (password: e['password'] as String, name: e['name'] as String, book: e['book'] as String, meta: e['meta'] as String),
    ];
  } on Object {
    return const [];
  }
}

void _saveLeaves(List<_Leave> leaves) => _write(
    _leavesKey,
    leaves.isEmpty
        ? null
        : jsonEncode([
            for (final l in leaves) {'password': l.password, 'name': l.name, 'book': l.book, 'meta': l.meta},
          ]));

bool _leavingNow = false;

/// The leavings left over (left with no connection, or the app closed too
/// soon) done again: from the menu, until they are done.
Future<void> _retryLeaves() async {
  if (_leavingNow) return;
  final waiting = _leaves();
  if (waiting.isEmpty) return;
  _leavingNow = true;
  try {
    for (final l in waiting) {
      await _leaveOnline(FelgaEntry('leaving', l.name, l.password), FelgaCopy.fromMeta(name: l.name, book: l.book, meta: l.meta));
    }
  } finally {
    _leavingNow = false;
  }
}

/// This phone left [entry] (its [copy] as it was): online, its name is taken
/// out - and with it the name's link to this phone's account - then the
/// password changed: the old one leads nowhere, the members stay in and see
/// the new one. Once done (or never online: nothing to do), it is no longer
/// kept to be done again ([_retryLeaves]).
Future<void> _leaveOnline(FelgaEntry entry, FelgaCopy copy) async {
  void done() => _saveLeaves([for (final l in _leaves()) if (l.password != entry.password) l]);
  final remote = felgaRemote();
  if (remote == null) return; // not online here: tried again later
  if (copy.rev == 0 && copy.at == null) return done();
  if (!_leavingPasswords.add(entry.password)) return; // already on its way
  try {
    var online = await putOnline(remote, entry.password, copy);
    final at = online.at;
    if (at == null) return;
    final me = await remote.me();
    // First the name out (the link goes with it) ...
    final book = FelgaLedger.fromJson(online.book);
    final mine = book.memberOf(me);
    if (mine != null) {
      book.note(mine.name, 'leave');
      book.remove(mine);
      online = await syncFelga(remote, at, online.withNow(book: book.toJson()));
      if (online.changed) return; // not written yet: again later
    }
    // ... then a new password - not in a club: its Plan (which this phone
    // stays in) keeps the password, and the two would no longer be one club.
    // Their name gone, they are not taken back in on their own.
    final next = _newPassword();
    if (planList().any((p) => p.password == entry.password)) return done();
    if (await movePassword(remote, at, online.name, entry.password, next)) {
      final now = FelgaLedger.fromJson(online.book)..password = next;
      await syncFelga(remote, at, online.withNow(book: now.toJson()));
    }
    done();
  } on Object {
    // No connection: done again later.
  } finally {
    _leavingPasswords.remove(entry.password);
  }
}

/// The leavings on their way now (by password): each done once at a time.
final Set<String> _leavingPasswords = {};

/// A new password for the Felgalizacija [id] (online too: the old one leads
/// nowhere, the members stay in); the new one, or null when it cannot be
/// changed now ("could not be reached").
Future<String?> _changePassword(ViewContext ctx, String id, {String? to}) async {
  final here = ctx.here();
  var entry = felgaList().where((e) => e.id == id).firstOrNull;
  if (entry == null) return null;
  final next = to ?? _newPassword();
  final remote = felgaRemote();
  var copy = _copyOf(entry);
  if (remote != null && (copy.rev != 0 || copy.at != null)) {
    try {
      if (copy.at == null) {
        await _sync(entry); // moved to its address first
        copy = _copyOf(entry);
      }
      final at = copy.at;
      if (at == null || !await movePassword(remote, at, entry.name, entry.password, next)) {
        throw const OnlineException('password not moved');
      }
    } on Object {
      if (here()) ctx.toast(tr('The Felgalizacija could not be reached: try again.'));
      return null;
    }
  }
  entry = felgaList().where((e) => e.id == id).firstOrNull;
  if (entry == null) return null;
  _saveList([for (final e in felgaList()) e.id == id ? FelgaEntry(e.id, e.name, next) : e]);
  // In its book too: every member's phone learns it.
  if (_open.id == id) {
    final ledger = _book..password = next;
    ledger.note(_who(ledger), 'password');
    _save(ledger);
    _redrawLog?.call();
  } else {
    final book = FelgaLedger.fromJson(_read(entry.storageKey))..password = next;
    book.note(_who(book), 'password');
    _write(entry.storageKey, book.toJson());
  }
  return next;
}

/// At the foot of the screen for [lasts]: [message] and Undo ([undo] runs).
void _undoBar(String message, void Function() undo, {Duration lasts = const Duration(seconds: 10)}) {
  final bar = el('div', cls: 'undo-bar', attrs: {'role': 'status', 'aria-live': 'polite'});
  late final Timer timer;
  void gone() {
    bar.classList.remove('show');
    Timer(const Duration(milliseconds: 450), () => bar.remove());
  }

  bar
    ..append(el('span', text: message))
    ..append(button(tr('Undo'), cls: 'undo-btn', onPressed: (_) {
      timer.cancel();
      gone();
      undo();
    }));
  web.document.body!.append(bar);
  // The screen's showing: going to another screen, it goes with this one.
  Timer(const Duration(milliseconds: 16), () {
    bindToScreen(bar);
    bar.classList.add('show');
  });
  timer = Timer(lasts, gone);
}

/// The number keys of the money boxes, the page's own (a phone keyboard cannot
/// be given a minus or a comma): they rise from the foot of the screen while a
/// money box is typed in.
///
///     1  2  3  ⌫
///     4  5  6
///     7  8  9  ✓
///     −  ,  0
///
/// − turns the number below zero and back, , is the decimal comma, ⌫ takes the
/// last one away and ✓ confirms. Pressed, they leave the typing in the box.
class _MoneyPad {
  web.HTMLElement? _element;
  web.HTMLInputElement? _input;
  void Function(String Function(String text) change)? _apply;
  Timer? _hide;
  Timer? _watch;

  web.HTMLElement get _pad => _element ??= _build();

  web.HTMLElement _build() {
    web.HTMLElement key(String label, String aria, void Function() press, {String cls = ''}) {
      final b = button(label, cls: 'key pad-key money-pad-key $cls', ariaLabel: aria, onPressed: (_) => press());
      return b;
    }

    void change(String Function(String text) how) => _apply?.call(how);
    web.HTMLElement digit(int n) => key('$n', '$n', () => change((t) => '$t$n'));
    final pad = el('div', cls: 'money-pad', attrs: {'role': 'group', 'aria-label': tr('Number pad')}, children: [
      digit(1), digit(2), digit(3),
      key('', tr('Delete the last digit'), () => change((t) => t.isEmpty ? t : t.substring(0, t.length - 1)),
          cls: 'tall')
        ..append(undoIcon()),
      digit(4), digit(5), digit(6),
      digit(7), digit(8), digit(9),
      key('✓', tr('Done'), () => _input?.blur(), cls: 'tall done'),
      key('−', tr('Turn the sign'), () => change((t) => t.startsWith('-') ? t.substring(1) : '-$t')),
      key(',', tr('Decimal comma'), () => change((t) => t.contains(',') ? t : '$t,')),
      digit(0),
    ]);
    // A press anywhere on the keys leaves the typing in the box.
    pad.onMouseDown.listen((event) => event.preventDefault());
    return pad;
  }

  /// Shows the keys for [input]; [apply] changes what is in it.
  void open(web.HTMLInputElement input, void Function(String Function(String text) change) apply) {
    _hide?.cancel();
    _input = input;
    _apply = apply;
    final pad = _pad;
    if (!pad.isConnected) web.document.body!.append(pad);
    bindToScreen(pad); // another screen: the keys go with this one at once
    // Next frame, so that it slides up.
    Timer.run(() {
      pad.classList.add('open');
      web.document.body!.classList.add('money-pad-open');
      // The box stays in sight above the keys.
      Timer(const Duration(milliseconds: 200), () {
        if (_input == input) {
          input.scrollIntoView(web.ScrollIntoViewOptions(block: 'center', behavior: 'smooth'));
        }
      });
    });
    // Gone with its box (another page): the keys go too.
    _watch?.cancel();
    _watch = Timer.periodic(const Duration(milliseconds: 400), (_) {
      if (!(_input?.isConnected ?? false)) _close();
    });
  }

  /// [input] was left: the keys go down, unless another box takes them at once.
  void close(web.HTMLInputElement input) {
    if (_input != input) return;
    _hide?.cancel();
    _hide = Timer(const Duration(milliseconds: 60), _close);
  }

  void _close() {
    _watch?.cancel();
    _input = null;
    _apply = null;
    _element?.classList.remove('open');
    web.document.body?.classList.remove('money-pad-open');
  }
}

final _MoneyPad _pad = _MoneyPad();

/// One Felgalizacija on this device: its own book, the name its maker gave it
/// (none for the first one there was) and its password, which others join it
/// with.
class FelgaEntry {
  FelgaEntry(this.id, this.name, this.password);

  final String id;
  final String name;
  final String password;

  /// Where its book is kept: the first one where it always was.
  String get storageKey => id == _firstId ? _key : 'dartle.felga.$id';
}

const String _firstId = 'main';

/// Where the list of Felgalizacije is kept (this device only).
const String _listKey = 'dartle.felgas.v1';

/// Which one is open (for this visit, so a reload opens it again).
const String _openKey = 'dartle.felga-open';

/// The signs a password is made of: letters, digits and a few others, none
/// that can be taken for another (no 0 and O, 1, l and I).
const String _passwordSigns = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789!#%&*+=?@';

/// A new password: 10 signs drawn at random.
String _newPassword() {
  final random = math.Random.secure();
  return [for (var i = 0; i < 10; i++) _passwordSigns[random.nextInt(_passwordSigns.length)]].join();
}

/// The Felgalizacije on this device, in the order they were made - none until
/// one is made (or joined). The book kept before there was a list becomes the
/// first one (no name); one kept before passwords gets one now.
List<FelgaEntry> felgaList() {
  var list = <FelgaEntry>[];
  var changed = false;
  var listed = false;
  try {
    final saved = web.window.localStorage.getItem(_listKey);
    listed = saved != null;
    if (saved != null) {
      list = [
        for (final e in (jsonDecode(saved) as List<Object?>).cast<Map<String, Object?>>())
          FelgaEntry(e['id'] as String, e['name'] as String? ?? '', e['password'] as String? ?? ''),
      ];
    }
  } on Object {
    list = [];
  }
  if (!listed && _hasOldBook()) {
    list = [FelgaEntry(_firstId, '', _newPassword())];
    changed = true;
  }
  list = [
    for (final e in list)
      if (e.password.isEmpty) FelgaEntry(e.id, e.name, _newPassword()) else e,
  ];
  if (changed || list.any((e) => !_savedPasswords.contains(e.password))) _saveList(list);
  return list;
}

/// A book kept before there was a list of Felgalizacije.
bool _hasOldBook() {
  try {
    return web.window.localStorage.getItem(_key) != null;
  } on Object {
    return false;
  }
}

/// The passwords as last saved (so the list is saved only when one is new).
Set<String> _savedPasswords = {};

void _saveList(List<FelgaEntry> list) {
  _savedPasswords = {for (final e in list) e.password};
  try {
    web.window.localStorage.setItem(
        _listKey, jsonEncode([for (final e in list) {'id': e.id, 'name': e.name, 'password': e.password}]));
  } on Object {
    // Kept for this visit only.
  }
}

FelgaEntry get _open {
  String? id;
  try {
    id = web.window.sessionStorage.getItem(_openKey);
  } on Object {
    id = null;
  }
  final list = felgaList();
  // None at all (the last one deleted, the page opened again): an empty one
  // that is in no list - the screen goes to the menu at once.
  return list.where((e) => e.id == id).firstOrNull ?? list.firstOrNull ?? FelgaEntry(_firstId, '', '');
}

/// Opens [entry]'s page.
void openFelga(ViewContext ctx, FelgaEntry entry) {
  try {
    web.window.sessionStorage.setItem(_openKey, entry.id);
  } on Object {
    // The first one opens after a reload.
  }
  _ledger = null;
  _ledgerId = null;
  _flashes.clear();
  _openResets.clear();
  _adding = false;
  ctx.showPage(MenuPage.felga);
}




/// A + that turns into an X (over a second) when pressed, and back.
web.HTMLButtonElement _turningPlus({
  required String cls,
  required String focusKey,
  required bool open,
  required String openLabel,
  required String closedLabel,
  required void Function(bool open) onToggle,
}) {
  late final web.HTMLButtonElement plus;
  plus = button('',
      cls: '$cls turning-plus${open ? ' open' : ''}',
      focusKey: focusKey,
      ariaLabel: open ? openLabel : closedLabel,
      attrs: {'aria-expanded': '$open'},
      onPressed: (_) {
        final now = !plus.classList.contains('open');
        plus.classList.toggle('open', now);
        plus
          ..setAttribute('aria-expanded', '$now')
          ..setAttribute('aria-label', now ? openLabel : closedLabel);
        onToggle(now);
      })
    ..append(svg('svg', cls: 'felga-plus', attrs: {'viewBox': '0 0 24 24', 'aria-hidden': 'true'}, children: [
      svg('path', attrs: {'d': 'M12 3 V21 M3 12 H21'}),
    ]));
  return plus;
}

/// The menu's buttons for Felgalizacija: one for each (the word, and under it
/// the name its maker gave it, the two in the middle one under the other).
/// The menu's one + adds one ([felgaNewPanel]).
List<MenuClubItem> buildFelgaButtons(ViewContext ctx) {
  felgaMendTwins(); // a club has one Felgalizacija
  final list = felgaList();
  // One this phone was taken out of (on another phone) leaves the menu; one
  // it left with no connection is left online now.
  _playerName = ctx.game.playerName;
  _retryLeaves();
  _checkTakenOut(ctx, () => web.document.querySelector('.screen.menu') != null);

  // Goes down and up (quickly) before its Felgalizacija opens.
  web.HTMLButtonElement felgaButton(FelgaEntry entry) {
    late final web.HTMLButtonElement pressed;
    pressed = button('',
        cls: 'menu-btn felga-btn',
        focusKey: 'felga-${entry.id}',
        ariaLabel: entry.name.isEmpty ? 'Felgalizacija' : 'Felgalizacija ${entry.name}',
        onPressed: (_) => pressThen(pressed, () {
              menuAdd = MenuAdd.none;
              openFelga(ctx, entry);
            }))
      ..append(_felgaLines('')); // the club's name is the heading over it
    return pressed;
  }

  return [for (final entry in list) (club: entry.password, name: entry.name, button: felgaButton(entry))];
}

web.HTMLElement _felgaLines(String name, [web.HTMLElement? under]) => el('span', cls: 'felga-btn-lines', children: [
      el('span', cls: 'felga-btn-word', text: 'Felgalizacija'),
      if (under != null) under else if (name.isNotEmpty) el('span', cls: 'felga-btn-name', text: name),
    ]);

/// A new Felgalizacija of a new club: [name], [password], its maker its first
/// member. Online once [felgaGoOnline] (so it can still be undone first).
FelgaEntry felgaCreate(ViewContext ctx, String name, String password) {
  final entry = FelgaEntry('${DateTime.now().millisecondsSinceEpoch}', name, password);
  _playerName = ctx.game.playerName;
  _write(entry.storageKey, (FelgaLedger()..add(ctx.game.playerName)).toJson());
  _saveList([...felgaList(), entry]);
  return entry;
}

/// [entry], made a moment ago, as if it had never been made.
void felgaUnmake(FelgaEntry entry) {
  _saveList([for (final e in felgaList()) if (e.id != entry.id) e]);
  _write(entry.storageKey, null);
}

/// [entry] online, so its password lets others in (unless it was undone).
void felgaGoOnline(FelgaEntry entry) {
  if (felgaList().any((e) => e.id == entry.id)) _sync(entry);
}

/// A Felgalizacija on this phone twice ([twinsIn]: joined once more when
/// the club's password changed on another phone): one of it goes. The one
/// kept gets the newest password, and what a twin had that is not online
/// yet; open, the one kept is. Online nothing changes. Before the menu's
/// buttons are made.
void felgaMendTwins() {
  final list = felgaList();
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
        book = FelgaLedger.merged(FelgaLedger.fromJson(base), FelgaLedger.fromJson(twin.book), FelgaLedger.fromJson(book))
            .toJson();
      }
      try {
        if (web.window.sessionStorage.getItem(_openKey) == list[t].id) {
          web.window.sessionStorage.setItem(_openKey, kept.id);
        }
      } on Object {
        // The menu shows anyway.
      }
      _drop(list[t]);
    }
    if (book != copies[part.keep].book) {
      _write(kept.storageKey, book);
      if (_ledgerId == kept.id) _ledger = null;
    }
    if (part.password != kept.password) {
      _saveList([for (final e in felgaList()) e.id == kept.id ? FelgaEntry(e.id, e.name, part.password) : e]);
    }
  }
}

/// At the top: on the left "felga cost", the cost of a felga and a +
/// (pressed: a line for the new cost glides open under the top - the dart
/// or Enter, then asked whether for the felgas already counted too); on the
/// right Money in the club and Owed to the club ([money]: the words end
/// under each other, the amounts too, the € under the €). The name, the
/// password and the notifications are the club's, in the menu.
web.HTMLElement _topPart(ViewContext ctx, web.HTMLElement money, FelgaEntry entry,
    {required int Function() price, required void Function(int cents, bool applyToAll) onPrice}) {
  final costBox = el('div', cls: 'felga-rename-box');
  final costNow = el('span', cls: 'felga-cost-now', text: formatEuro(price()));
  late final web.HTMLButtonElement costPlus;
  costPlus = _turningPlus(
    cls: 'felga-pass-plus',
    focusKey: 'felga-cost',
    open: false,
    openLabel: tr('Close'),
    closedLabel: tr('Change the cost of a felga'),
    onToggle: (open) {
      if (!open) {
        final row = costBox.firstElementChild;
        if (row != null) _slideShut(row as web.HTMLElement);
        return;
      }
      final line = _nameLine(
        label: tr('Cost of a felga'),
        value: formatTypedEuro(formatEuro(price()).replaceAll('€', '')),
        decimal: true,
        suffix: '€',
        room: () => 160.0,
        onConfirm: (typed) {
          final cents = parseEuroCents(typed);
          if (cents == null || cents <= 0) return;
          void apply(bool all) {
            onPrice(cents, all);
            costNow.textContent = formatEuro(cents);
            costPlus.click(); // closes the line
          }

          _choose(tr('Apply to all felgas already entered?'), [
            (tr('Yes'), () => apply(true)),
            (tr('No'), () => apply(false)),
          ], secondLast: true);
        },
      );
      final row = el('div', cls: 'felga-rename', children: [line.line]);
      costBox
        ..textContent = ''
        ..append(row);
      line.fit();
      _slideOpen(row);
    },
  );
  final costWord = button(tr('felga cost'), cls: 'felga-pass-word', onPressed: (_) => costPlus.click());
  return el('div', cls: 'felga-top-area', children: [
    el('div', cls: 'felga-top', children: [
      el('div', cls: 'felga-pass', children: [
        el('div', cls: 'felga-pass-line felga-cost-line', children: [costWord, costNow, costPlus]),
      ]),
      el('div', cls: 'felga-money', children: [money]),
    ]),
    costBox,
  ]);
}

/// The Felgalizacija [id] gets the name [name] (from the club's name in the
/// menu): in its log, and online too.
void felgaRename(String id, String name) {
  final entry = felgaList().where((e) => e.id == id).firstOrNull;
  if (entry == null) return;
  _saveList([for (final e in felgaList()) e.id == id ? FelgaEntry(e.id, name, e.password) : e]);
  final book = FelgaLedger.fromJson(_read(entry.storageKey));
  book.note(_who(book), 'name', {'to': name});
  _write(entry.storageKey, book.toJson());
  if (_ledgerId == id) _ledger = null;
  unawaited(_sync(FelgaEntry(entry.id, name, entry.password)));
}

/// Where this phone's backup is kept in each Felgalizacija it has a member
/// in ([me]: its account): the address and the member (see backupKey).
List<(String, String)> felgaBackupPlaces(String me) => [
      for (final entry in felgaList())
        if (_copyOf(entry).at case final at?)
          if (FelgaLedger.fromJson(_read(entry.storageKey)).memberOf(me) case final member?)
            (at, 'felga:${member.name.trim().toLowerCase()}'),
    ];

/// The names in the Felgalizacija [id] that are not this phone's (the
/// club's box in the menu: "Were you in the club on another phone?").
List<String> felgaOthers(String id) {
  final entry = felgaList().where((e) => e.id == id).firstOrNull;
  if (entry == null) return const [];
  return [
    for (final m in FelgaLedger.fromJson(_read(entry.storageKey)).members)
      if (m.uid == null || m.uid != (_myUid ?? _read('dartle.plan-me'))) m.name
  ];
}

/// [name] in the Felgalizacija [id] is this phone's from now on: its person
/// is back on a new phone; the name this phone had there goes into it (its
/// felgas, what it paid), and the log says so.
Future<void> felgaMoveHere(String id, String name, String player) async {
  final entry = felgaList().where((e) => e.id == id).firstOrNull;
  if (entry == null) return;
  final remote = felgaRemote();
  if (remote == null) return;
  _myUid ??= await remote.me();
  final book = FelgaLedger.fromJson(_read(entry.storageKey));
  final who = book.memberOf(_myUid!)?.name ?? player;
  if (book.memberOf(_myUid!)?.name == name || !book.moveTo(name, _myUid!)) return;
  book.note(who, 'moved', {'member': name});
  _write(entry.storageKey, book.toJson());
  if (_ledgerId == entry.id) _ledger = null;
  unawaited(_sync(entry));
}

/// The password of the Felgalizacija with [password] copied (from the
/// club's box in the menu): its log says who copied it, as before.
void felgaNoteCopied(String password) {
  final entry = felgaList().where((e) => e.password == password).firstOrNull;
  if (entry == null) return;
  final book = FelgaLedger.fromJson(_read(entry.storageKey));
  book.note(_who(book), 'copy');
  _write(entry.storageKey, book.toJson());
  if (_ledgerId == entry.id) _ledger = null;
  unawaited(_sync(entry));
}

/// A name on a line ([_nameLine]): the line, its box, and [fit] to size it.
typedef _NameLine = ({web.HTMLElement line, web.HTMLInputElement input, void Function() fit});

/// A name typed on a line that grows with it, and right of it, once the box
/// is pressed, a small dart pointing at it. The dart pressed (or Enter), it
/// flies into the name and quivers there, like the dart of the welcome screen;
/// then [onConfirm] gets the name. [room]: the width the name may take.
_NameLine _nameLine({
  required String label,
  required void Function(String name) onConfirm,
  double Function()? room,
  String value = '',
  bool decimal = false,
  String? suffix,
}) {
  final input = el('input', cls: 'felga-name-input', attrs: {
    'type': 'text',
    'maxlength': decimal ? '8' : '30',
    'autocomplete': 'off',
    'enterkeyhint': 'done',
    if (decimal) 'inputmode': 'decimal',
    'aria-label': label,
  }) as web.HTMLInputElement
    ..value = value;
  // A cost: written as euros are while it is typed (a dot becomes the comma).
  if (decimal) {
    input.onInput.listen((_) {
      final text = input.value.replaceAll('.', ',');
      input.value = formatTypedEuro(text.startsWith('-') ? text.substring(1) : text);
    });
  }
  void fit() => fitToText(input, minCh: 8, room: room);
  final line = el('span', cls: 'felga-name-line${value.isEmpty ? '' : ' ready'}');
  var shooting = false;
  void shoot() {
    final typed = input.value.trim();
    if (typed.isEmpty || shooting) {
      input.focus();
      return;
    }
    shooting = true;
    if (web.window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
      onConfirm(typed);
      return;
    }
    line.classList.add('shot');
    // Gone to another screen while the dart flew: nothing done there.
    final at = screenSerial;
    Timer(const Duration(milliseconds: dartFlightMs), () {
      line.classList.add('stuck');
      Timer(const Duration(milliseconds: dartWiggleMs), () {
        if (screenSerial == at) onConfirm(typed);
      });
    });
  }

  final dart = button('', cls: 'felga-name-dart', ariaLabel: tr('Confirm the name'), onPressed: (_) => shoot())
    ..appendChild(dartIcon() as web.Node);
  // Pressed, the dart leaves the typing in the box (the keyboard stays up).
  dart.onMouseDown.listen((event) => event.preventDefault());
  input.onFocus.listen((_) => line.classList.add('ready'));
  input.onInput.listen((_) => fit());
  input.onKeyDown.listen((event) {
    if (event.key != 'Enter') return;
    event.preventDefault();
    shoot();
  });
  line.append(input);
  if (suffix != null) line.append(el('span', cls: 'felga-name-suffix', text: suffix));
  line.append(dart);
  return (line: line, input: input, fit: fit);
}

/// Puts [text] on the clipboard.
void _copy(String text) {
  try {
    web.window.navigator.clipboard.writeText(text);
    return;
  } on Object {
    // An older way, below.
  }
  final area = el('textarea', attrs: {'readonly': ''}) as web.HTMLTextAreaElement;
  area
    ..value = text
    ..style.position = 'fixed'
    ..style.opacity = '0';
  web.document.body!.append(area);
  area.select();
  web.document.execCommand('copy');
  area.remove();
}

/// The resets whose numbers are open in the history (by id).
final Set<String> _openResets = {};

/// A question in a popup with Yes and No; [yes] runs on Yes.
void _ask(String question, void Function() yes, {String? note}) =>
    _choose(question, [(tr('Yes'), yes), (tr('No'), () {})], secondLast: true, note: note);

/// A question in a popup with its [answers] side by side, each running its
/// own; the popup closes on any. [secondLast]: the last one is the quiet one.
/// [stacked]: one under the other. [note]: a quieter line under the answers,
/// on the right - and then the question in the middle.
void _choose(String question, List<(String, void Function())> answers,
    {bool secondLast = false, bool stacked = false, String? note}) {
  showModal(title: tr('Reset'), showTitle: false, body: [
    if (note != null) el('p', cls: 'modal-line felga-ask-centered', text: question) else modalLine(question),
    el('div', cls: stacked ? 'felga-ask felga-ask-list' : 'felga-ask', children: [
      for (final (i, (label, run)) in answers.indexed)
        button(label, cls: secondLast && i == answers.length - 1 ? 'cta secondary' : 'cta', onPressed: (_) {
          closeModal();
          run();
        }),
    ]),
    if (note != null) el('p', cls: 'hint felga-ask-note', text: note),
  ]);
}

/// A line in the history, on the right: a button ([label]) and an X right of
/// it. The button opens (and closes) [numbers] under it - in its place, and
/// nothing else on the page is drawn again, so nothing above it moves. The X
/// asks [question], and the line goes in fireworks; the lines under it glide
/// up into its place ([onDelete] takes it out of the book).
web.HTMLElement _recordLine({
  required String id,
  required String label,
  required web.HTMLElement Function() numbers,
  required String question,
  required void Function() onDelete,
}) {
  final line = el('div', cls: 'felga-reset-line', attrs: {'data-reset': id});
  web.HTMLElement? shown = _openResets.contains(id) ? numbers() : null;
  late final web.HTMLButtonElement open;
  open = button(label, cls: 'felga-reset-link', attrs: {'aria-expanded': '${shown != null}'}, onPressed: (_) {
    final was = shown;
    if (was == null) {
      _openResets.add(id);
      final grown = numbers();
      shown = grown;
      line.append(grown);
      _slideOpen(grown);
    } else {
      _openResets.remove(id);
      shown = null;
      _slideShut(was);
    }
    open.setAttribute('aria-expanded', '${shown != null}');
  });
  final cross = button('', cls: 'felga-reset-x', ariaLabel: tr('Delete this record'), onPressed: (_) {
    _ask(question, () {
      _openResets.remove(id);
      _goInFireworks(line, onDelete);
    });
  })
    ..append(svg('svg', attrs: {'viewBox': '0 0 24 24', 'aria-hidden': 'true'}, children: [
      svg('path', attrs: {'d': 'M6 6 L18 18 M18 6 L6 18'}),
    ]));
  line
    ..append(el('div', cls: 'felga-reset-row', children: [open, cross]))
    ..append(shown ?? el('span', attrs: {'hidden': ''}));
  return line;
}

/// A reset: "From 01.11.2026 to 21.11.2026"; opened, every name with their
/// felgas, what they owed and what they paid, the most felgas first.
web.HTMLElement _resetLine(FelgaPeriod reset, {required void Function() onDelete}) {
  final totals = [...reset.totals]..sort((a, b) => b.felgas.compareTo(a.felgas));
  return _recordLine(
    id: reset.id,
    label: tr('From {from} to {to}', {'from': reset.from, 'to': reset.to}),
    numbers: () => el('div', cls: 'felga-reset-totals', children: [
      el('span'),
      el('span', cls: 'felga-head felgas', text: 'Felga'),
      el('span', cls: 'felga-head', text: tr('Owed')),
      el('span', cls: 'felga-head', text: tr('Paid')),
      for (final t in totals) ...[
        el('span', cls: 'felga-cell name', text: t.name),
        el('span', cls: 'felga-cell num felgas', text: '${t.felgas}'),
        el('span', cls: 'felga-cell num', text: formatEuro(t.owedCents)),
        el('span', cls: 'felga-cell num', text: formatEuro(t.paidCents)),
      ],
    ]),
    question: tr('Do you want to delete this record from planet Earth forever, really 100%?'),
    onDelete: onDelete,
  );
}

/// A day before today: "Felgas 23.11.2026"; opened, its names.
web.HTMLElement _dayLine(String date, List<FelgaDay> names, int price, {required void Function() onDelete}) =>
    _recordLine(
      id: 'day:$date',
      label: tr('Felgas {date}', {'date': date}),
      numbers: () => _dayGrid(names, price),
      question: tr('Are you sure you want to delete the felgas of {date}?', {'date': date}),
      onDelete: onDelete,
    );

/// A day's names, the most felgas first: name, felgas, what they cost.
web.HTMLElement _dayGrid(List<FelgaDay> names, int price) => el('div', cls: 'felga-grid history', children: [
      for (final day in names) ...[
        el('span', cls: 'felga-cell name', text: day.name),
        el('span', cls: 'felga-cell num felgas', text: '${day.count}'),
        el('span', cls: 'felga-cell num', text: formatEuro(day.count * price)),
      ],
    ]);

// Gliding open and shut, smoothly also on a slow phone: the page is laid out
// once, at the start - the box is at once at its full height (or out) - and
// what changes while it glides is only drawn, never laid out again: what is
// round it slides into place (`translate`) - under it, and above it too where
// the page is centred (the menu) - the box goes along with what it is in, is
// uncovered from the top down (its mask grows, with a soft lower edge) and
// fades in. (Growing its height instead lays the whole page out on every
// frame, and a phone then shows only a few of them: 25%, 50%, 100%.)

const int _openMs = 420, _shutMs = 360;
const String _glide = 'cubic-bezier(0.4, 0, 0.2, 1)';

/// The soft lower edge of the uncovered part of a box, px.
const double _softPx = 18;

/// What is round [box] on the page and can move when it comes or goes: the
/// boxes before and after it, and before and after each box it is in (not
/// the fixed or floating ones).
List<web.HTMLElement> _around(web.HTMLElement box) {
  final out = <web.HTMLElement>[];
  web.Element? at = box;
  while (at != null && at != web.document.body && at != web.document.documentElement) {
    final parent = at.parentElement;
    for (var other = parent?.firstElementChild; other != null; other = other.nextElementSibling) {
      if (other == at) continue;
      final position = web.window.getComputedStyle(other).position;
      if (position != 'fixed' && position != 'absolute') out.add(other as web.HTMLElement);
    }
    at = parent;
  }
  return out;
}

List<double> _tops(List<web.HTMLElement> boxes) => [for (final b in boxes) b.getBoundingClientRect().top];

double _topOf(web.Element? box) => box?.getBoundingClientRect().top ?? 0;

/// [boxes] drawn [from] px away (each its own) from where they are, then
/// gliding to their place over [ms].
void _slideIntoPlace(List<web.HTMLElement> boxes, List<double> from, int ms) {
  final moving = <web.HTMLElement>[];
  for (var i = 0; i < boxes.length; i++) {
    if (from[i].abs() < 0.5) continue;
    boxes[i].style
      ..transition = 'none'
      ..setProperty('translate', '0 ${from[i]}px');
    moving.add(boxes[i]);
  }
  if (moving.isEmpty) return;
  web.document.body?.getBoundingClientRect(); // the start is drawn first
  for (final b in moving) {
    final glide = _glideMark(b);
    b.style
      ..transition = 'translate ${ms}ms $_glide'
      ..setProperty('translate', '0 0');
    // Tidied when its glide is really over - on a phone it starts a frame or
    // two late, and tidying it on the clock cut its last bit short (a jerk).
    _whenGlided(b, 'translate', ms, () {
      if (!_stillGlide(b, glide)) return; // another glide took it over
      b.style
        ..transition = ''
        ..removeProperty('translate');
    });
  }
}

int _glides = 0;

/// Marks [box] as in a new glide (one that starts on it while another is on
/// its way takes it over); the mark.
String _glideMark(web.HTMLElement box) {
  final mark = '${++_glides}';
  box.setAttribute('data-glide', mark);
  return mark;
}

bool _stillGlide(web.HTMLElement box, String mark) => box.getAttribute('data-glide') == mark;

/// [done] once [box]'s [property] has glided to its end - or, should the
/// browser never say so, well after [ms].
void _whenGlided(web.HTMLElement box, String property, int ms, void Function() done) {
  var over = false;
  late final StreamSubscription<web.TransitionEvent> listening;
  void finish() {
    if (over) return;
    over = true;
    listening.cancel();
    done();
  }

  listening = const web.EventStreamProvider<web.TransitionEvent>('transitionend').forElement(box).listen((event) {
    if (event.target == box && event.propertyName.endsWith(property)) finish();
  });
  Timer(Duration(milliseconds: ms + 1000), finish);
}

/// [box]'s mask: uncovered from the top down to [px] (its lower 18 px soft);
/// null: no mask.
void _mask(web.HTMLElement box, double? px) {
  for (final prefix in const ['', '-webkit-']) {
    if (px == null) {
      for (final p in const ['mask-image', 'mask-size', 'mask-repeat', 'mask-position']) {
        box.style.removeProperty('$prefix$p');
      }
      continue;
    }
    box.style
      ..setProperty('${prefix}mask-image', 'linear-gradient(to bottom, #000 calc(100% - ${_softPx}px), transparent 100%)')
      ..setProperty('${prefix}mask-repeat', 'no-repeat')
      ..setProperty('${prefix}mask-position', '0 0')
      ..setProperty('${prefix}mask-size', '100% ${px}px');
  }
}

/// The box's own glide: its mask, its fading and its moving with what it is in.
String _boxTransition(int ms, {required int fadeMs}) => 'mask-size ${ms}ms $_glide, -webkit-mask-size ${ms}ms $_glide, '
    'translate ${ms}ms $_glide, opacity ${fadeMs}ms ease';

/// [box] (just put in) comes in: uncovered from the top down and fading in,
/// while what is round it glides to make room (and it with what it is in).
void _slideOpen(web.HTMLElement box) {
  if (wantsLessMotion) return;
  final around = _around(box);
  final now = _tops(around), parentNow = _topOf(box.parentElement);
  final shown = box.style.display;
  box.style.display = 'none';
  final before = _tops(around), parentBefore = _topOf(box.parentElement);
  box.style.display = shown;
  final height = box.getBoundingClientRect().height;
  _mask(box, 0);
  box.style
    ..transition = 'none'
    ..opacity = '0'
    ..setProperty('translate', '0 ${parentBefore - parentNow}px');
  _slideIntoPlace(around, [for (var i = 0; i < around.length; i++) before[i] - now[i]], _openMs);
  box.getBoundingClientRect();
  final glide = _glideMark(box);
  box.style
    ..transition = _boxTransition(_openMs, fadeMs: _openMs)
    ..opacity = '1'
    ..setProperty('translate', '0 0');
  _mask(box, height + _softPx);
  _whenGlided(box, 'opacity', _openMs, () {
    if (!_stillGlide(box, glide)) return;
    box.style
      ..transition = ''
      ..opacity = ''
      ..removeProperty('translate');
    _mask(box, null);
  });
}

/// [box] goes: covered from the bottom up and fading out, while what is round
/// it glides into its place (and it with what it is in - so it never lies
/// over what moves); then it is taken out.
void _slideShut(web.HTMLElement box) {
  if (wantsLessMotion) {
    box.remove();
    return;
  }
  final around = _around(box);
  final before = _tops(around), parentBefore = _topOf(box.parentElement);
  final rect = box.getBoundingClientRect();
  final page = web.document.documentElement!;
  final longer = page.scrollHeight; // the page as it was
  // Out of the page where it is (what is round it takes its place).
  box.style
    ..position = 'absolute'
    ..left = '${box.offsetLeft}px'
    ..top = '${box.offsetTop}px'
    ..width = '${rect.width}px'
    ..boxSizing = 'border-box'
    ..margin = '0'
    ..pointerEvents = 'none';
  // Its place for absolute boxes can differ from where it was: put it back.
  final off = rect.top - box.getBoundingClientRect().top;
  if (off.abs() >= 0.5) box.style.top = '${box.offsetTop + off}px';
  box.style.display = 'none'; // the page without it
  final shorter = page.scrollHeight;
  box.style.display = '';
  // The page as long as it was until it is over (a dot at its old end, out of
  // the way of everything): the screen never jumps because the page got
  // shorter at once. Only when it did.
  final keep = el('div', attrs: {
    'aria-hidden': 'true',
    'style': 'position: absolute; left: 0; width: 1px; height: 1px; pointer-events: none; top: ${longer - 1}px',
  });
  web.document.body?.append(keep);
  final now = _tops(around), parentNow = _topOf(box.parentElement);
  _mask(box, rect.height);
  box.style
    ..transition = 'none'
    ..opacity = '1'
    ..setProperty('translate', '0 0');
  _slideIntoPlace(around, [for (var i = 0; i < around.length; i++) before[i] - now[i]], _shutMs);
  box.getBoundingClientRect();
  // It fades out a little ahead of the covering, so nothing of it is seen
  // where the boxes under it come up.
  box.style
    ..transition = _boxTransition(_shutMs, fadeMs: (_shutMs * 0.7).round())
    ..opacity = '0'
    ..setProperty('translate', '0 ${parentNow - parentBefore}px');
  _mask(box, 0);
  // The dot moves up to where the page ends now, as the boxes glide.
  keep.style
    ..transition = 'top ${_shutMs}ms $_glide'
    ..top = '${shorter - 1}px';
  // Gone once it is out of sight (it fades ahead of the rest); the dot when
  // the boxes are in their place.
  _whenGlided(box, 'opacity', _shutMs, () => box.remove());
  _whenGlided(keep, 'top', _shutMs, () => keep.remove());
}

/// A deleted reset: fireworks round [line] as it fades out; then it goes
/// ([gone] runs) and the lines under it glide up into its place over a
/// second.
void _goInFireworks(web.HTMLElement line, void Function() gone) {
  final calm = wantsLessMotion;
  line.classList.add('going');
  if (!calm) {
    // Over the line, but not in it: the sparks fly on after it is gone.
    final at = line.getBoundingClientRect();
    final sky = el('div', cls: 'felga-line-sky', attrs: {
      'aria-hidden': 'true',
      'style': 'left: ${at.left}px; top: ${at.top}px; width: ${at.width}px; height: ${at.height}px',
    }, children: [
      for (final x in const [12, 50, 88]) el('span', cls: 'felga-line-burst', attrs: {'style': 'left: $x%'}, children: [_sparks()]),
    ]);
    web.document.body!.append(sky);
    bindToScreen(sky); // another screen: the sparks go with this one
    Timer(const Duration(milliseconds: 1600), () => sky.remove());
  }
  Timer(Duration(milliseconds: calm ? 0 : 700), () {
    final below = <web.HTMLElement>[];
    var sibling = line.nextElementSibling;
    while (sibling != null) {
      below.add(sibling as web.HTMLElement);
      sibling = sibling.nextElementSibling;
    }
    final tops = [for (final b in below) b.getBoundingClientRect().top];
    line.remove();
    gone();
    if (calm) return;
    for (var i = 0; i < below.length; i++) {
      final dy = tops[i] - below[i].getBoundingClientRect().top;
      below[i].style
        ..transition = 'none'
        ..transform = 'translateY(${dy}px)';
    }
    if (below.isEmpty) return;
    below.first.getBoundingClientRect();
    for (final b in below) {
      b.style
        ..transition = 'transform 1s cubic-bezier(0.4, 0, 0.2, 1)'
        ..transform = '';
    }
  });
}

/// A small gold crown (over the name at the top of the felgas).
web.HTMLElement _crown() => el('span', cls: 'felga-crown', attrs: {'aria-label': tr('First'), 'role': 'img'}, children: [
      svg('svg', attrs: {'viewBox': '0 0 24 16', 'aria-hidden': 'true'}, children: [
        svg('path', attrs: {'d': 'M2 15 L3.5 4 L8.5 9 L12 1.5 L15.5 9 L20.5 4 L22 15 Z'}),
      ]),
    ]);

/// Fireworks: 36 sparks flying out of the flash, not in a perfect circle - a
/// third of them go out to 0.8 cm from the middle, a third to 0.9 cm, a third
/// to 1 cm (1 cm is 37.8 CSS pixels), their directions a little uneven too.
/// For a -1 ([inward]) they run backwards: they appear out there, smoothly,
/// and fly into the box.
///
/// [stars]: the +1 that puts a name first - 14 small gold stars instead,
/// turning as they fly out a little further.
web.HTMLElement _sparks({bool inward = false, bool stars = false, Duration age = Duration.zero}) => stars
    ? el('span', cls: 'felga-burst stars', attrs: {
        'aria-hidden': 'true',
        'style': 'animation-delay: -${age.inMilliseconds}ms'
      }, children: [
        for (var i = 0; i < 14; i++)
          el('i', attrs: {
            'style': '--a: ${(i * 360 / 14).round() + const [0, 6, -5][i % 3]}deg; '
                '--d: ${const [36.0, 44.0, 40.0][i % 3]}px; --s: ${const [1.0, 0.75, 0.9][i % 3]}',
          }),
      ])
    : el('span',
        cls: 'felga-burst${inward ? ' inward' : ''}',
        attrs: {'aria-hidden': 'true', 'style': 'animation-delay: -${age.inMilliseconds}ms'},
        children: [
          for (var i = 0; i < 36; i++)
            el('i', attrs: {
              'style': '--a: ${i * 10 + const [0, 4, -3][i % 3]}deg; '
                  '--d: ${const [30.2, 37.8, 34.0][i % 3]}px',
            }),
        ]);

/// A very long grey arrow across the screen (5 mm from each edge): the
/// feathers on the left, the point on the right. It parts the sections.
web.HTMLElement _arrow() => el('div', cls: 'felga-arrow', attrs: {'aria-hidden': 'true'}, children: [
      svg('svg', cls: 'arrow-feathers', attrs: {'viewBox': '0 0 30 20'}, children: [
        svg('path', attrs: {'d': 'M1 1 L29 10 L1 19 L12 10 Z M12 10 H30'}),
      ]),
      el('span', cls: 'arrow-shaft'),
    ]);

// ------------------------------------------------- shared with the Plan page

/// The pieces of this page the Plan page is made of too, so both look and
/// move alike.
web.HTMLElement felgaArrow() => _arrow();

web.HTMLButtonElement felgaTurningPlus({
  required String cls,
  required String focusKey,
  required bool open,
  required String openLabel,
  required String closedLabel,
  required void Function(bool open) onToggle,
}) =>
    _turningPlus(
        cls: cls, focusKey: focusKey, open: open, openLabel: openLabel, closedLabel: closedLabel, onToggle: onToggle);

({web.HTMLElement line, web.HTMLInputElement input, void Function() fit}) felgaNameLine({
  required String label,
  required void Function(String name) onConfirm,
  double Function()? room,
  String value = '',
}) =>
    _nameLine(label: label, onConfirm: onConfirm, room: room, value: value);

void felgaSlideOpen(web.HTMLElement box) => _slideOpen(box);
void felgaSlideShut(web.HTMLElement box) => _slideShut(box);
void felgaAsk(String question, void Function() yes, {String? note}) => _ask(question, yes, note: note);
void felgaChoose(String question, List<(String, void Function())> answers,
        {bool secondLast = false, bool stacked = false, String? note}) =>
    _choose(question, answers, secondLast: secondLast, stacked: stacked, note: note);
void felgaCopyText(String text) => _copy(text);
String felgaNewPassword() => _newPassword();
void felgaUndoBar(String message, void Function() undo, {Duration lasts = const Duration(seconds: 10)}) =>
    _undoBar(message, undo, lasts: lasts);

/// [id]'s password changed to [to] (a new random one when none).
Future<String?> felgaChangePassword(ViewContext ctx, String id, {String? to}) => _changePassword(ctx, id, to: to);

/// [name] - or the name of [uid], their account, when it has one - thrown
/// out of the Felgalizacija with [password] on this phone, as its x does (in
/// the log as thrown out, so they are not taken back in on their own). False
/// when there is no such Felgalizacija or name.
bool felgaThrowOut(String password, {required String name, String? uid}) {
  final entry = felgaList().where((e) => e.password == password).firstOrNull;
  if (entry == null) return false;
  final ledger = (_ledgerId == entry.id ? _ledger : null) ?? FelgaLedger.fromJson(_read(entry.storageKey));
  final key = name.trim().toLowerCase();
  final member = (uid == null ? null : ledger.memberOf(uid)) ??
      ledger.members.where((m) => m.name.trim().toLowerCase() == key).firstOrNull;
  if (member == null) return false;
  ledger.remove(member);
  ledger.note(_who(ledger), 'remove', {'member': member.name});
  _flashes.removeWhere((f) => f.member == member);
  _write(entry.storageKey, ledger.toJson());
  _redrawLog?.call();
  _sync(entry);
  return true;
}
