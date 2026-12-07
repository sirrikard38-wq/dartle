import 'dart:async';

import 'package:web/web.dart' as web;

import '../dartle.dart';
import 'countdown_screen.dart' show countdownArchiveKey, countdownRenamed;
import 'felga_screen.dart' show felgaBackupPlaces;
import 'online_setup.dart' show felgaRemote;
import 'plan_screen.dart' show planBackupPlaces;
import 'view_context.dart';

/// What of this phone is kept online with its member of each club (see
/// backupKey): the favorites and the Countdown rounds - and the player's
/// name, only to know whose rounds they are (it never changes this phone's).
const List<String> _backedUp = [
  Favorites.storageKey,
  Favorites.removedKey,
  countdownArchiveKey,
  GameController.playerNameKey,
];

/// Brought back from a backup: everything but the name.
const List<String> _restored = [Favorites.storageKey, Favorites.removedKey, countdownArchiveKey];

String _seenKey(String key) => 'dartle.backup.$key';

String? _read(String key) {
  try {
    return web.window.localStorage.getItem(key);
  } on Object {
    return null;
  }
}

void _write(String key, String value) {
  try {
    web.window.localStorage.setItem(key, value);
  } on Object {
    // Kept for this visit only.
  }
}

Map<String, String> _snapshot() => {
      for (final key in _backedUp)
        if (_read(key) case final value?) key: value,
    };

Timer? _soon;
var _busy = false, _again = false;

/// [backupNow] in a moment (many calls close together are one).
void backupSoon(ViewContext ctx, [Duration wait = const Duration(seconds: 2)]) {
  _soon?.cancel();
  _soon = Timer(wait, () => unawaited(backupNow(ctx)));
}

/// This phone's backup brought together with the one online in each club it
/// is a member of. Nothing is asked online while nothing changed here. A
/// backup that brings something new (the member back on a new phone) is
/// taken in, and the player is told.
Future<void> backupNow(ViewContext ctx) async {
  if (_busy) {
    _again = true;
    return;
  }
  final remote = felgaRemote();
  if (remote == null) return;
  _busy = true;
  try {
    final me = await remote.me();
    var back = false;
    for (final (address, member) in {...planBackupPlaces(me), ...felgaBackupPlaces(me)}) {
      final key = backupKey(address, member);
      final before = _snapshot();
      final result = await syncBackup(remote, key, before, BackupSeen.fromJson(_read(_seenKey(key))),
          keep: const {GameController.playerNameKey});
      for (final k in _restored) {
        final now = result.now[k];
        if (now != null && now != before[k]) {
          _write(k, now);
          back = true;
        }
      }
      // Rounds kept under the name the player had there: theirs here too.
      final name = result.came?[GameController.playerNameKey];
      if (name != null) countdownRenamed(name, ctx.game.playerName);
      if (result.seen case final seen?) _write(_seenKey(key), seen.toJson());
    }
    if (back) {
      await ctx.game.favorites.load();
      ctx.rerender();
      ctx.toast(tr('Your favorites and Countdown results are back'));
    }
  } on Object {
    // No connection: next time.
  } finally {
    _busy = false;
    if (_again) {
      _again = false;
      backupSoon(ctx);
    }
  }
}
