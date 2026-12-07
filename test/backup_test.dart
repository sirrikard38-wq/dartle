import 'dart:io';

import 'package:dartle/dartle.dart';
import 'package:test/test.dart';

/// Counts what is asked online.
class _Counting implements FelgaRemote {
  _Counting(this._inner);
  final FelgaRemote _inner;
  int fetches = 0, pushes = 0;

  @override
  Future<String> me() => _inner.me();
  @override
  Future<RemoteFelga?> fetch(String key) {
    fetches++;
    return _inner.fetch(key);
  }

  @override
  Future<int?> revOf(String key) => _inner.revOf(key);
  @override
  Future<bool> push(String key, RemoteFelga next) {
    pushes++;
    return _inner.push(key, next);
  }
}

/// The favorites and Countdown rounds of a phone are kept online with its
/// member of each club, and come back with "Are you Marko?" on a new phone.
void main() {
  const fav = Favorites.storageKey;
  const name = GameController.playerNameKey;
  const keep = {name};

  group('the backup', () {
    test('its place: the club address and the member, 64 hex digits', () {
      final key = backupKey('a' * 64, 'plan:7');
      expect(key, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(backupKey('a' * 64, 'plan:8'), isNot(key));
      expect(backupKey('b' * 64, 'plan:7'), isNot(key));
    });

    test('goes up once; nothing is asked online while nothing changed', () async {
      final remote = _Counting(StorageFelgaRemote(InMemoryStorageService(), uid: 'old'));
      final key = backupKey('a' * 64, 'plan:7');
      final mine = {fav: '{"40":["D20"]}', name: 'Marko'};
      final first = await syncBackup(remote, key, mine, null, keep: keep);
      expect(first.came, isNull);
      expect(first.seen!.rev, 1);
      expect(remote.pushes, 1);
      final again = await syncBackup(remote, key, mine, first.seen, keep: keep);
      expect(again.seen!.rev, 1);
      expect(remote.fetches, 1); // only the first time
      expect(remote.pushes, 1);
    });

    test('a new phone gets it all back, on top of what it has; its name stays', () async {
      final storage = InMemoryStorageService();
      final key = backupKey('a' * 64, 'plan:7');
      final old = StorageFelgaRemote(storage, uid: 'old');
      await syncBackup(old, key, {fav: '{"40":["D20"],"64":["T16 D8"]}', name: 'Marko'}, null, keep: keep);
      final fresh = StorageFelgaRemote(storage, uid: 'new');
      final got = await syncBackup(fresh, key, {fav: '{"32":["D16"]}', name: 'Mare'}, null, keep: keep);
      expect(got.came![name], 'Marko');
      expect(got.now[name], 'Mare');
      expect(decodeBackup(encodeBackup(got.now))[fav], '{"32":["D16"],"40":["D20"],"64":["T16 D8"]}');
      // And what it has now went up.
      final there = await fresh.fetch(key);
      expect(there!.rev, 2);
      expect(decodeBackup(there.book)[fav], contains('"32"'));
    });

    test('a favorite taken away here is not brought back by its own backup', () async {
      final remote = StorageFelgaRemote(InMemoryStorageService(), uid: 'me');
      final key = backupKey('a' * 64, 'felga:marko');
      final first = await syncBackup(remote, key, {fav: '{"40":["D20"],"32":["D16"]}'}, null);
      final second = await syncBackup(remote, key, {fav: '{"40":["D20"]}'}, first.seen);
      expect(second.came, isNull);
      expect(second.now[fav], '{"40":["D20"]}');
      expect(decodeBackup((await remote.fetch(key))!.book)[fav], '{"40":["D20"]}');
    });

    test('Countdown rounds of both, each once', () {
      const here = '{"players":{"marko":[{"s":"S1","h":2,"t":60,"at":1}]}}';
      const there = '{"players":{"marko":[{"s":"S1","h":2,"t":60,"at":1},{"s":"T20","h":3,"t":60,"at":2}],'
          '"ivo":[{"s":"D1","h":1,"t":60,"at":3}]}}';
      final merged = mergeBackup({'k': here}, {'k': there});
      final archive = CountdownArchive.fromJson(merged['k']);
      expect(archive.roundsOf('Marko'), hasLength(2));
      expect(archive.roundsOf('Ivo'), hasLength(1));
    });
  });

  group('in the app', () {
    final backup = File('lib/ui/backup_sync.dart').readAsStringSync();
    final club = File('lib/ui/club_screen.dart').readAsStringSync();

    test('favorites and Countdown rounds are kept; the name only to know whose rounds', () {
      expect(backup, contains('Favorites.storageKey'));
      expect(backup, contains('Favorites.removedKey'));
      expect(backup, contains('countdownArchiveKey'));
      expect(backup, contains('keep: const {GameController.playerNameKey}'));
      expect(backup, contains('countdownRenamed(name, ctx.game.playerName)'));
      expect(backup, contains('ctx.game.favorites.load()'));
      expect(backup, contains("tr('Your favorites and Countdown results are back')"));
    });

    test('with each club the phone is a member of', () {
      expect(backup, contains('...planBackupPlaces(me), ...felgaBackupPlaces(me)'));
      expect(File('lib/ui/plan_screen.dart').readAsStringSync(), contains("(at, 'plan:\${member.id}')"));
      expect(File('lib/ui/felga_screen.dart').readAsStringSync(), contains("(at, 'felga:\${member.name.trim().toLowerCase()}')"));
    });

    test('looked at from the menu, and right after joining or "Are you X?"', () {
      expect(File('lib/ui/menu_screen.dart').readAsStringSync(), contains('backupSoon(ctx);'));
      expect(RegExp(r'backupSoon\(ctx, const Duration\(milliseconds: 300\)\)').allMatches(club), hasLength(2));
    });

    test('joining still asks who you are, with every name of the club', () {
      expect(club, contains("tr('Are you one of the members of the club?')"));
      expect(club, contains('for (final (p, _) in parts) ...p.names,'));
      expect(club, contains('for (final (p, _) in parts) ...p.taken,'));
    });

    test('the log says who joined the club as whom', () {
      final felga = File('lib/ui/felga_screen.dart').readAsStringSync();
      expect(felga, contains("what = 'clubAs';"));
      expect(felga, contains("what = 'clubNew';"));
      expect(felga, contains("'clubAs' => tr('{who}: joined the club as {member}'"));
    });

    test('a phone that just joined is not taken for one taken out (no "joined again")', () {
      final felga = File('lib/ui/felga_screen.dart').readAsStringSync();
      expect(felga, contains('felgaTakenOut(copy.baseBook ?? copy.book, there.book, me)'));
    });

    test('a new name takes its Countdown rounds with it', () {
      final welcome = File('lib/ui/welcome_screen.dart').readAsStringSync();
      expect(welcome, contains('countdownRenamed(game.playerName,'));
    });
  });
}
