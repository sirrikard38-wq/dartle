import 'dart:async';

import 'package:web/web.dart' as web;

import '../dartle.dart';
import 'backup_sync.dart';
import 'dart_shot.dart';
import 'dom.dart';
import 'felga_screen.dart';
import 'menu_add.dart';
import 'modal.dart';
import 'plan_screen.dart';
import 'view_context.dart';

// A club is a Plan and a Felgalizacija with one password: typed once, both
// come to the phone. Nothing new is kept for it - the two only share the
// password (online they still live apart, each at its own address, as the
// password gives one address for a Plan and another for a Felgalizacija).

/// One of a club's two parts found online by the club's password: the names
/// nobody has said "that is me" of, whether this phone's account is one of
/// its members already, the names (lower case) it would not take this phone
/// in as on its own - someone else's, thrown out, left ([clubFollowFelga]) -
/// and its join (the name pressed, or null: the player as a new name). [taken]:
/// the names of other phones - one pressed is someone back on a new phone,
/// asked first; never picked on its own. [here]: this phone has it already,
/// under the club's older password (changed on another phone, not heard of
/// here yet) - its join only gives it the new one: never a second one.
typedef ClubPart = ({
  List<String> names,
  List<String> taken,
  bool mine,
  bool here,
  Set<String> barred,
  void Function(String? name) join,
});

/// Whether [password] is a club's on this phone: a Plan and a Felgalizacija
/// both have it.
bool clubHas(String password) =>
    password.isNotEmpty &&
    planList().any((e) => e.password == password) &&
    felgaList().any((e) => e.password == password);

/// The Felgalizacije on this phone no Plan shares a password with.
List<FelgaEntry> _lonelyFelgas() => [
      for (final f in felgaList())
        if (!planList().any((p) => p.password == f.password)) f,
    ];

/// Whether a Plan with [password] can still be made one club with a
/// Felgalizacija on this phone.
bool clubLinkable(String password) => !clubHas(password) && _lonelyFelgas().isNotEmpty;

/// The Plan [planId] takes the password of a Felgalizacija (asked which, when
/// there are more): from now on the two are one club. The members' phones
/// learn it as any new password.
void clubLink(ViewContext ctx, String planId) {
  final felgas = _lonelyFelgas();
  void linkTo(FelgaEntry felga) {
    final name = felga.name.isEmpty ? 'Felgalizacija' : felga.name;
    felgaAsk(tr('Make the Plan and the Felgalizacija {name} one club?', {'name': name}), () async {
      final here = ctx.here();
      final done = await planChangePassword(ctx, planId, to: felga.password);
      if (done == null) return;
      ctx.rerender();
      if (here()) ctx.toast(tr('One club now: one password for both'));
    }, note: tr('The Plan gets the password of the Felgalizacija.'));
  }

  if (felgas.length == 1) {
    linkTo(felgas.single);
  } else if (felgas.isNotEmpty) {
    felgaChoose(tr('Which Felgalizacija is of this club?'), [
      for (final f in felgas) (f.name.isEmpty ? 'Felgalizacija' : f.name, () => linkTo(f)),
    ], stacked: true);
  }
}

/// A new password for the Plan [planId] or the Felgalizacija [felgaId] - and
/// for the other part of its club, the same one. Null when it cannot be
/// changed now.
Future<String?> clubChangePassword(ViewContext ctx, {String? planId, String? felgaId}) async {
  final old = planId != null
      ? planList().where((e) => e.id == planId).firstOrNull?.password
      : felgaList().where((e) => e.id == felgaId).firstOrNull?.password;
  if (old == null) return null;
  final plan = planList().where((e) => e.password == old).firstOrNull;
  final felga = felgaList().where((e) => e.password == old).firstOrNull;
  final next = felgaNewPassword();
  // The one pressed first: when it cannot be reached, the other keeps its too.
  if (planId != null) {
    if (await planChangePassword(ctx, planId, to: next) == null) return null;
    if (felga != null) await felgaChangePassword(ctx, felga.id, to: next);
  } else {
    if (await felgaChangePassword(ctx, felgaId!, to: next) == null) return null;
    if (plan != null) await planChangePassword(ctx, plan.id, to: next);
  }
  return next;
}

/// Under the menu's + "New club": the word Club with a line under it - the
/// name of the new club is typed there, the dart (or Enter) makes its Plan
/// and its Felgalizacija, with one password. For 4 s it can be undone.
web.HTMLElement clubNewPanel(ViewContext ctx) {
  late final ({web.HTMLElement line, web.HTMLInputElement input, void Function() fit}) name;
  name = felgaNameLine(
    label: tr('Name of the club'),
    // The whole name always seen, the dart right of it in the button too.
    room: () => ((name.input.closest('.felga-naming') as web.HTMLElement?)?.clientWidth ?? 0) - 120.0,
    onConfirm: (typed) {
      final password = felgaNewPassword();
      final plan = planCreate(ctx, typed, password);
      final felga = felgaCreate(ctx, typed, password);
      menuAdd = MenuAdd.none;
      ctx.rerender();
      var undone = false;
      felgaUndoBar(tr('New club created'), lasts: const Duration(seconds: 4), () {
        undone = true;
        planUnmake(plan);
        felgaUnmake(felga);
        ctx.rerender();
      });
      // Not undone: online, so its password lets the others in.
      Timer(const Duration(milliseconds: 4500), () {
        if (undone) return;
        planGoOnline(plan, ctx.game.playerName);
        felgaGoOnline(felga);
      });
    },
  );
  final inner = el('div', cls: 'felga-join-inner', children: [
    el('div', cls: 'menu-btn felga-btn felga-naming', children: [
      el('span', cls: 'felga-btn-lines', children: [
        el('span', cls: 'felga-btn-word', text: tr('Club')),
        name.line,
      ]),
    ]),
  ]);
  // Sized once it is on the page.
  Timer.run(name.fit);
  return inner;
}

/// Under the menu's + "Join club": "The club's password", a box for it, and
/// under it the dart of the welcome screen; the dart (or Enter) flies into its
/// tiny circle, wiggles, and the club's Plan and Felgalizacija are looked for
/// online.
web.HTMLElement clubJoinPanel(ViewContext ctx) {
  final password = el('input', cls: 'felga-name-input felga-pass-input', attrs: {
    'type': 'text',
    'maxlength': '10',
    'autocomplete': 'off',
    'autocapitalize': 'off',
    'autocorrect': 'off',
    'spellcheck': 'false',
    'enterkeyhint': 'go',
    'aria-label': tr("The club's password"),
  }) as web.HTMLInputElement;
  late final web.HTMLElement stage;
  // Under the dart: "Missed code" after a password no club has (its line
  // always kept, so nothing under it moves when it is written).
  final missed = el('p', cls: 'club-missed', attrs: {'role': 'status', 'aria-live': 'polite'});
  var shooting = false;
  Future<void> go() async {
    if (shooting) return; // the dart is already on its way
    final typed = password.value.trim();
    if (typed.isEmpty) {
      password.focus();
      return;
    }
    shooting = true;
    missed.textContent = '';
    // The keyboard stays up while the dart flies: were it to go now, the
    // whole page would slide down under the dart and the shot be lost. The
    // dart (and the line under it) is only brought into sight when the
    // keyboard hides it - pressed with the keyboard's own Go key, say.
    _bringIntoSight(missed);
    // Looked for first: a club found, the dart hits the tiny circle; none,
    // the circle where it always is, the dart drops half a centimetre below it.
    await joinClub(ctx, typed, aim: (found) async {
      stage.classList.toggle('missed', !found);
      await playDartShot(stage);
      if (found) {
        password.blur(); // the shot seen: the keyboard goes, under the box that opens now
      } else {
        missed.textContent = tr('Missed code'); // the keyboard stays, to type it again
      }
    });
    // Still here (a wrong password, say): the dart back, ready again.
    stage.classList
      ..remove('shooting')
      ..remove('stuck');
    Timer(const Duration(milliseconds: 200), () => stage.classList.remove('missed')); // once the circle is gone
    shooting = false;
  }

  stage = buildDartStage(label: tr('Join club'), focusKey: 'club-go', stageClass: 'club-join-dart', onPressed: go);
  // Pressing the dart does not take the focus off the password, so the
  // keyboard does not drop (as with the tick of a Felgalizacija name).
  (stage.querySelector('.dart-go') as web.HTMLElement).onMouseDown.listen((event) => event.preventDefault());
  password.onKeyDown.listen((event) {
    if (event.key != 'Enter') return;
    event.preventDefault();
    go();
  });
  password.onInput.listen((_) => missed.textContent = '');
  return el('div', cls: 'felga-join-inner', children: [
    el('p', cls: 'felga-join-question', text: tr("The club's password")),
    password,
    stage,
    missed,
  ]);
}

/// Passwords already looked for in this visit ([clubFollowFelga]).
final Set<String> _looked = {};

/// The Plan [planId] has a password whose Felgalizacija this phone has not
/// got - joined with an older password, or the Plan was made one club with
/// its Felgalizacija on another phone since. Looked for online (once a
/// visit) and added to the menu at once: everyone in the club's Plan is in
/// its Felgalizacija too - with their name there nobody has taken, or as a
/// new name. Not when the name is someone else's there, or was thrown out of
/// it, or left it: they join it with the club's password ("Join club").
Future<void> clubFollowFelga(ViewContext ctx, String planId, {required bool Function() onMenu}) async {
  final plan = planList().where((e) => e.id == planId).firstOrNull;
  if (plan == null) return;
  final password = plan.password;
  if (password.isEmpty || felgaList().any((e) => e.password == password) || !_looked.add(password)) return;
  final ClubPart? felga;
  try {
    felga = await felgaFind(ctx, password);
  } on Object {
    _looked.remove(password); // no connection: looked for again later
    return;
  }
  if (felga == null || felgaList().any((e) => e.password == password)) return;
  // This phone has it already, under the club's older password: it only
  // takes the new one - nothing added, nothing said; the menu shows the
  // club whole at once.
  if (felga.here) {
    felga.join(null);
    if (onMenu()) ctx.rerender();
    return;
  }
  // A question up (the club being joined, its names asked): the answer
  // joins it - looked for again on the next menu, should there be none.
  if (isModalOpen) {
    _looked.remove(password);
    return;
  }
  final mine = {
    for (final n in [ctx.game.playerName, planMyName(plan, ctx.game.playerName) ?? ''])
      if (n.trim().isNotEmpty) n.trim().toLowerCase(),
  };
  final pick = felga.mine ? null : felga.names.where((n) => mine.contains(n.trim().toLowerCase())).firstOrNull;
  if (!felga.mine && pick == null && (mine.isEmpty || mine.any(felga.barred.contains))) return;
  felga.join(pick);
  // Said on the menu only (not on a page gone to meanwhile).
  if (!onMenu()) return;
  ctx.rerender();
  ctx.toast(tr("The club's Felgalizacija added"));
}

/// [password] is of a club this phone is already in: nothing to join, a
/// joke instead - with the name they have in the club's Plan (or on the
/// welcome screen). Its button closes the "Join club" panel.
void _alreadyMember(ViewContext ctx, String password) {
  final plan = planList().where((e) => e.password == password).firstOrNull;
  final name = (plan == null ? null : planMyName(plan, ctx.game.playerName)) ?? ctx.game.playerName;
  felgaChoose(tr('Hey {name}, you are already a member of this club! Less drinking, more darts!', {'name': name}), [
    (
      tr('Off to throw!'),
      () {
        menuAdd = MenuAdd.none;
        ctx.rerender();
      }
    ),
  ]);
}

/// Scrolls the page just enough that [element] is not under the keyboard
/// (outside what the screen shows of the page); nothing when it is seen.
void _bringIntoSight(web.HTMLElement element) {
  final view = web.window.visualViewport;
  if (view == null) return;
  final under = element.getBoundingClientRect().bottom - (view.offsetTop + view.height) + 8;
  if (under > 0) web.window.scrollBy(web.ScrollToOptions(top: under, behavior: 'instant'));
}

/// [password] typed: the club's Plan and Felgalizacija this phone has not got
/// yet come to it. "Are you one of the members of the club?" is asked once,
/// with the names of both; a name the other part does not have, that part
/// asks after it with its own names. Then both are in the menu. [aim], once
/// it is known whether a club has the password, is waited for before
/// anything is asked (the dart hits, or misses - and then says so itself).
Future<void> joinClub(ViewContext ctx, String password, {Future<void> Function(bool found)? aim}) async {
  // Left the menu while the club was looked for (or the dart flew): nothing
  // asked or said on the screen gone to.
  final here = ctx.here();
  var hasPlan = planList().any((e) => e.password == password);
  var hasFelga = felgaList().any((e) => e.password == password);
  if (hasPlan && hasFelga) {
    await aim?.call(true);
    if (!here()) return;
    _alreadyMember(ctx, password);
    return;
  }
  ClubPart? plan, felga;
  try {
    if (!hasPlan) plan = await planFind(ctx, password);
    if (!hasFelga) felga = await felgaFind(ctx, password);
  } on Object {
    if (here()) ctx.toast(tr('The club could not be reached: try again.'));
    return;
  }
  if (!here()) return;
  // On this phone already, under the club's older password (changed on
  // another phone, not heard of here yet): it only takes the one typed.
  if (plan != null && plan.here) {
    plan.join(null);
    plan = null;
    hasPlan = true;
  }
  if (felga != null && felga.here) {
    felga.join(null);
    felga = null;
    hasFelga = true;
  }
  if (plan == null && felga == null) {
    if (hasPlan || hasFelga) {
      await aim?.call(true);
      if (here()) _alreadyMember(ctx, password);
    } else if (aim != null) {
      await aim(false);
    } else {
      ctx.toast(tr('No club has this password.'));
    }
    return;
  }
  await aim?.call(true);
  if (!here()) return;
  final parts = <(ClubPart, String)>[
    if (plan != null) (plan, tr('Are you one of the members of the Plan?')),
    if (felga != null) (felga, tr('Are you one of the members of the Felgalizacija?')),
  ];

  void done() {
    // Notifications asked for at once, still inside the last tap.
    if (plan != null) planPushOnJoin(ctx.game.playerName);
    menuAdd = MenuAdd.none;
    ctx.rerender();
    ctx.toast(tr('You joined the club'));
    backupSoon(ctx, const Duration(milliseconds: 300)); // back on a new phone: their things come too
  }

  // A name of another phone pressed: someone back on a new phone - asked
  // first (No: the names again, [again]).
  void sure(String name, void Function() go, void Function() again) {
    if (!parts.any((p) => p.$1.taken.contains(name))) return go();
    felgaChoose(
      tr('Are you {name}?', {'name': name}),
      [(tr('Yes'), go), (tr('No'), again)],
      secondLast: true,
      note: tr('{name} moves to this phone, and the log shows it.', {'name': name}),
    );
  }

  // The parts still to ask, one after the other, each with its own names.
  void askEach(List<(ClubPart, String)> left) {
    if (left.isEmpty) return done();
    final (part, question) = left.first;
    final rest = left.sublist(1);
    felgaChoose(
      question,
      [
        for (final n in [...part.names, ...part.taken])
          (
            n,
            () => sure(n, () {
                  part.join(n);
                  askEach(rest);
                }, () => askEach(left)),
          ),
        (
          tr('No'),
          () {
            part.join(null);
            askEach(rest);
          }
        ),
      ],
      secondLast: true,
      stacked: true,
    );
  }

  final names = <String>{
    for (final (p, _) in parts) ...p.names,
    for (final (p, _) in parts) ...p.taken,
  }.toList();
  if (names.isEmpty) {
    for (final (p, _) in parts) {
      p.join(null);
    }
    return done();
  }

  // Once, with every name: each part that has the name pressed (or no names
  // to pick from, or knows this phone already) is joined; the others ask.
  void picked(String? name) {
    final left = <(ClubPart, String)>[];
    for (final (p, q) in parts) {
      final has = name != null && (p.names.contains(name) || p.taken.contains(name));
      if (p.mine || (p.names.isEmpty && p.taken.isEmpty) || name == null || has) {
        p.join(has ? name : null);
      } else {
        left.add((p, q));
      }
    }
    askEach(left);
  }

  void askAll() => felgaChoose(
        tr('Are you one of the members of the club?'),
        [
          for (final n in names) (n, () => sure(n, () => picked(n), askAll)),
          (tr('No'), () => picked(null)),
        ],
        secondLast: true,
        stacked: true,
      );
  askAll();
}

/// [name] (with [uid], their account, when they have one) thrown out of the
/// club of [password] - pressed in its Plan ([planId]) or its Felgalizacija
/// ([felgaId]): out of both, and the club gets a new password, so the old one
/// lets them back into neither. Their phone drops both when it next looks.
Future<void> clubThrowOut(ViewContext ctx, String password,
    {required String name, String? uid, String? planId, String? felgaId}) async {
  felgaThrowOut(password, name: name, uid: uid);
  planThrowOut(password, name: name, uid: uid);
  final here = ctx.here();
  final next = await clubChangePassword(ctx, planId: planId, felgaId: felgaId);
  if (next != null && here()) ctx.toast(tr('Password changed'));
}

/// The club's box ([clubHead]) open in the menu, and the club being renamed
/// (by password): kept, so a menu drawn again shows them as they were.
String? _boxOpen, _renaming;

/// A club's name in the menu, over its Plan and its Felgalizacija. The name
/// and the + right of it both open its box (2026-12-08): the club's password
/// (pressed: copied), "Change password" (asked first), "Change club name"
/// (a line for the new name glides open under it; the dart or Enter gives
/// both parts that name), "notifications" - this phone's, ticked while it
/// gets them - and, a little apart, the names of other phones.
web.HTMLElement clubHead(ViewContext ctx, {required String password, required String name}) {
  PlanEntry? plan() => planList().where((e) => e.password == password).firstOrNull;
  FelgaEntry? felga() => felgaList().where((e) => e.password == password).firstOrNull;
  // Kept by the focus over a redraw (its parts' ids, never the password).
  final key = plan()?.id ?? felga()?.id ?? '';
  final renameBox = el('div', cls: 'felga-rename-box menu-club-rename');
  void showRename(bool open, {bool slide = true}) {
    final old = renameBox.firstElementChild;
    if (!open) {
      _renaming = null;
      if (old != null) felgaSlideShut(old as web.HTMLElement);
      return;
    }
    _renaming = password;
    final line = felgaNameLine(
      label: tr('New name of the club'),
      value: name,
      room: () => web.window.innerWidth - 140.0,
      onConfirm: (typed) {
        _renaming = null;
        if (plan() case final p?) planRename(p.id, typed);
        if (felga() case final f?) felgaRename(f.id, typed);
        ctx.rerender();
      },
    );
    final row = el('div', cls: 'felga-rename', children: [line.line]);
    renameBox
      ..textContent = ''
      ..append(row);
    line.fit();
    if (slide) {
      felgaSlideOpen(row);
      line.input.focus(web.FocusOptions(preventScroll: true)); // the page stays where it is
    }
  }

  // The + is an X while the name or the box is open; pressed, it closes it.
  late final web.HTMLButtonElement plus;
  void turn(bool open) {
    plus.classList.toggle('open', open);
    plus
      ..setAttribute('aria-expanded', '$open')
      ..setAttribute('aria-label', open ? tr('Close') : tr('Password and notifications'));
  }

  late final void Function(bool open, {bool slide}) showBox;
  // The name opens and closes the box, as the + does (2026-12-08).
  final title = button(name,
      cls: 'menu-club-title',
      focusKey: 'club-name-$key',
      attrs: {'aria-expanded': '${_boxOpen == password}'},
      onPressed: (_) {
        final opening = _boxOpen != password;
        showBox(opening);
        turn(opening);
      });

  final box = el('div', cls: 'menu-club-box');
  showBox = (bool open, {bool slide = true}) {
    final old = box.firstElementChild;
    title.setAttribute('aria-expanded', '$open');
    if (!open) {
      _boxOpen = null;
      _renaming = null;
      if (old != null) felgaSlideShut(old as web.HTMLElement);
      return;
    }
    _boxOpen = password;
    if (_renaming != password) renameBox.textContent = '';
    var now = password;
    late final web.HTMLButtonElement shown;
    shown = button(now, cls: 'felga-password', ariaLabel: tr('Copy the password'), onPressed: (_) {
      felgaCopyText(now);
      felgaNoteCopied(now);
      ctx.toast(tr('Copied'));
    });
    var changing = false;
    // Asked first: the password changes for every member of the club.
    final change = button(tr('Change password'), cls: 'felga-change-pass', onPressed: (_) {
      if (changing) return;
      felgaAsk(tr('Change the password of the club?'), () async {
        changing = true;
        final p = plan();
        final here = ctx.here();
        final next = await clubChangePassword(ctx, planId: p?.id, felgaId: p == null ? felga()?.id : null);
        changing = false;
        if (next == null) return;
        if (p != null) planToldPasswordChanged(p.id, ctx.game.playerName);
        now = next;
        _boxOpen = next;
        shown.textContent = next;
        if (here()) ctx.toast(tr('Password changed'));
      }, note: tr('It changes for every member of the club.'));
    });
    final p = plan();
    final f = felga();
    final notes = p == null ? null : planNotifications(p, ctx.game.playerName, ctx);
    // Back on a new phone, joined as someone new: their old name is theirs
    // again (asked first; the log of the Felgalizacija says so).
    final others = <String>{if (p != null) ...planOthers(p.id), if (f != null) ...felgaOthers(f.id)}.toList();
    void moveHere(String name) => felgaChoose(
          tr('Are you {name}?', {'name': name}),
          [
            (
              tr('Yes'),
              () async {
                final player = ctx.game.playerName;
                final here = ctx.here();
                if (p != null) await planMoveHere(p.id, name, player);
                if (f != null) await felgaMoveHere(f.id, name, player);
                ctx.rerender();
                if (here()) ctx.toast(tr('You are {name} again', {'name': name}));
                backupSoon(ctx, const Duration(milliseconds: 300));
              }
            ),
            (tr('No'), () {}),
          ],
          secondLast: true,
          note: tr('{name} moves to this phone, and the log shows it.', {'name': name}),
        );
    final back = others.isEmpty
        ? null
        : button(tr('Were you in the club on another phone?'), cls: 'felga-pass-word menu-club-back', onPressed: (_) {
            felgaChoose(
              tr('Which name was yours?'),
              [for (final n in others) (n, () => moveHere(n)), (tr('Close'), () {})],
              secondLast: true,
              stacked: true,
            );
          });
    // Under "Change password": "Change club name", a line for the new name
    // gliding open right under it (pressed again: shut).
    final renameWord = button(tr('Change club name'),
        cls: 'felga-change-pass menu-club-rename-word', onPressed: (_) => showRename(_renaming != password));
    final inner = el('div', cls: 'menu-club-settings', children: [
      el('p', cls: 'label menu-club-pass-word', text: clubHas(password) ? tr('club password') : tr('password')),
      shown,
      change,
      renameWord,
      renameBox,
      if (notes != null) el('div', cls: 'plan-remind-line', children: [notes]),
      // A Plan not in a club yet, and a Felgalizacija on this phone is not
      // either: pressed, the Plan takes its password - one club.
      if (p != null && clubLinkable(password))
        button(tr('link with Felgalizacija'), cls: 'felga-pass-word plan-link-word', onPressed: (_) => clubLink(ctx, p.id)),
      if (back != null) back,
    ]);
    box
      ..textContent = ''
      ..append(inner);
    if (slide) felgaSlideOpen(inner);
  };

  plus = felgaTurningPlus(
    cls: 'felga-pass-plus menu-club-plus',
    focusKey: 'club-box-$key',
    open: _boxOpen == password,
    openLabel: tr('Close'),
    closedLabel: tr('Password and notifications'),
    onToggle: (open) => showBox(open),
  );
  if (_boxOpen == password) showBox(true, slide: false);
  if (_boxOpen == password && _renaming == password) showRename(true, slide: false);

  return el('div', cls: 'menu-club-head', children: [
    el('div', cls: 'menu-club-row', children: [title, plus]),
    box,
  ]);
}
