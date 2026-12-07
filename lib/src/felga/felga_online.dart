import 'dart:convert';
import 'dart:math' as math;

import '../online/firebase.dart';
import '../storage/storage_service.dart';
import 'felga_ledger.dart';

/// Online, a Felgalizacija lives at its own address (64 random hex digits,
/// [newFelgaAddress]) that only its members' phones know. Its password is a
/// key to it: at the place of the password ([felgaKey]: its SHA-256, so the
/// place says nothing of the password) lies a note with the address. A new
/// password gets a new note and the old one is closed, so the old password
/// leads nowhere - and the members, who know the address, stay in. Nobody can
/// list the places (see firebase/database.rules.json).
///
/// (A Felgalizacija that went online before addresses lies at the place of
/// its password itself; the first phone with this version moves it.)
String felgaKey(String password) => felgaKind.key(password);

/// What kind of book is shared through the same online place (a
/// Felgalizacija, a Plan): where its password's note lies ([key]: SHA-256 of
/// the password with the kind's [salt]), how two copies of it are put
/// together ([merge]) and the password it holds ([passwordOf]).
class SharedKind {
  const SharedKind({required this.salt, required this.merge, required this.passwordOf});

  final String salt;
  final String Function(String base, String mine, String theirs) merge;
  final String? Function(String book) passwordOf;

  String key(String password) => sha256Hex(utf8.encode('$salt:$password'));
}

/// A Felgalizacija.
const SharedKind felgaKind = SharedKind(salt: 'dartle-felga', merge: _mergeFelga, passwordOf: _felgaPassword);

String _mergeFelga(String base, String mine, String theirs) =>
    FelgaLedger.merged(FelgaLedger.fromJson(base), FelgaLedger.fromJson(mine), FelgaLedger.fromJson(theirs)).toJson();

String? _felgaPassword(String book) => FelgaLedger.fromJson(book).password;

/// A new address: 64 random hex digits.
String newFelgaAddress([math.Random? random]) {
  final r = random ?? math.Random.secure();
  return [for (var i = 0; i < 64; i++) r.nextInt(16).toRadixString(16)].join();
}

/// What is online at a place: a Felgalizacija (its name, its book
/// [FelgaLedger.toJson]) or a password's note ([pointsTo], or [closed]); and
/// how many times it was written ([rev]: each write is the one before + 1, so
/// a phone that writes over a newer one is refused).
class RemoteFelga {
  const RemoteFelga(this.name, this.book, this.rev);

  /// The note of a password that leads to [address].
  RemoteFelga.note(this.name, String address, this.rev) : book = jsonEncode({'at': address});

  /// The note of a password that leads nowhere any more.
  const RemoteFelga.closed(this.name, this.rev) : book = '{"closed":true}';

  final String name;
  final String book;
  final int rev;

  Map<String, Object?>? get _json {
    try {
      final json = jsonDecode(book);
      return json is Map<String, Object?> ? json : null;
    } on Object {
      return null;
    }
  }

  /// The address this note leads to; null for a Felgalizacija (or a closed note).
  String? get pointsTo => _json?['at'] as String?;

  /// A note that leads nowhere any more (its password was changed).
  bool get closed => _json?['closed'] == true;

  bool get isNote => pointsTo != null || closed;
}

/// The place online the Felgalizacije are shared through.
abstract interface class FelgaRemote {
  /// This device's account (signing in the first time).
  Future<String> me();

  /// What is at [key]; null when there is nothing.
  Future<RemoteFelga?> fetch(String key);

  /// How many times [key] was written (its [RemoteFelga.rev]); null when
  /// nothing is there. A few bytes instead of the whole book: what the phones
  /// ask every few seconds, the book itself only when it changed.
  Future<int?> revOf(String key);

  /// Writes [next] at [key] (its [RemoteFelga.rev] one more than what is
  /// there, 1 for a new one). False when it is refused: another phone was
  /// quicker (or the online place is not set up for it).
  Future<bool> push(String key, RemoteFelga next);
}

/// What one phone has of a Felgalizacija: its name and book now, and what
/// they were when it last matched the one online ([rev], [baseName],
/// [baseBook]; rev 0: never online yet), and its address ([at]; null: not
/// online yet, or still at the place of its password).
class FelgaCopy {
  const FelgaCopy({required this.name, required this.book, this.rev = 0, this.baseName, this.baseBook, this.at});

  final String name;
  final String book;
  final int rev;
  final String? baseName;
  final String? baseBook;
  final String? at;

  /// Something changed here that is not online yet.
  bool get changed => rev == 0 || name != baseName || book != baseBook;

  FelgaCopy withNow({String? name, String? book}) => FelgaCopy(
      name: name ?? this.name, book: book ?? this.book, rev: rev, baseName: baseName, baseBook: baseBook, at: at);

  /// The same, at [address]; [rev] -1 makes the next look take in what is
  /// there (on top of what changed here since [baseBook]).
  FelgaCopy movedTo(String address, {int? rev}) => FelgaCopy(
      name: name, book: book, rev: rev ?? this.rev, baseName: baseName, baseBook: baseBook, at: address);

  /// This phone's book and name written online as [rev].
  FelgaCopy sentAs(int rev) => FelgaCopy(name: name, book: book, rev: rev, baseName: name, baseBook: book, at: at);

  /// [theirs] taken in: what changed here since the last match put on top of it.
  FelgaCopy on(RemoteFelga theirs, {SharedKind kind = felgaKind}) {
    final base = baseBook;
    final String book;
    if (rev == 0 || base == null) {
      book = theirs.book; // nothing to go by: the one online
    } else if (this.book == base) {
      book = theirs.book;
    } else {
      book = kind.merge(base, this.book, theirs.book);
    }
    return FelgaCopy(
      name: name != baseName && rev != 0 ? name : theirs.name,
      book: book,
      rev: theirs.rev,
      baseName: theirs.name,
      baseBook: theirs.book,
      at: at,
    );
  }

  /// What is kept on the phone besides the name and book.
  String metaJson() => jsonEncode({'rev': rev, 'baseName': baseName, 'baseBook': baseBook, if (at != null) 'at': at});

  static FelgaCopy fromMeta({required String name, required String book, String? meta}) {
    try {
      final json = jsonDecode(meta ?? '') as Map<String, Object?>;
      return FelgaCopy(
        name: name,
        book: book,
        rev: (json['rev'] as num?)?.toInt() ?? 0,
        baseName: json['baseName'] as String?,
        baseBook: json['baseBook'] as String?,
        at: json['at'] as String?,
      );
    } on Object {
      return FelgaCopy(name: name, book: book);
    }
  }
}

/// This phone ([me]) had a name in the book [before] and has none in [now]:
/// it was taken out (on another phone), so the Felgalizacija leaves this one.
/// A phone that never had a name in it (or took its own out here, so it is
/// already gone from [before]) is not.
bool felgaTakenOut(String before, String now, String me) =>
    FelgaLedger.fromJson(before).memberOf(me) != null && FelgaLedger.fromJson(now).memberOf(me) == null;

/// Brings [mine] and the one online at [key] together: what is new online
/// comes in, what is new here goes up (put on top of the newest one, never
/// over it). A new one goes online as it is. Throws when the online place
/// cannot be reached; the answer is what this phone should keep.
Future<FelgaCopy> syncFelga(FelgaRemote remote, String key, FelgaCopy mine, {SharedKind kind = felgaKind}) async {
  var copy = mine;
  // Nothing new here: first only how many times it was written (many phones
  // ask every few seconds) - the same as here, there is nothing to bring in.
  if (!copy.changed && await remote.revOf(key) == copy.rev) return copy;
  for (var attempt = 0; attempt < 3; attempt++) {
    final theirs = await remote.fetch(key);
    if (theirs == null) {
      if (await remote.push(key, RemoteFelga(copy.name, copy.book, 1))) return copy.sentAs(1);
      return copy; // refused with nothing there: not set up online
    }
    if (theirs.isNote) return copy; // not a Felgalizacija: never written over
    // Online a book no phone can read (broken, or not a book at all): never
    // taken in - read as an empty one it would empty this phone and then
    // every phone. This phone's own good copy goes over it instead.
    if (!bookReadable(theirs.book)) {
      if (!bookReadable(copy.book)) return copy;
      final next = theirs.rev + 1;
      if (await remote.push(key, RemoteFelga(copy.name, copy.book, next))) return copy.sentAs(next);
      continue;
    }
    if (theirs.rev != copy.rev) copy = copy.on(theirs, kind: kind);
    if (!copy.changed) return copy;
    final next = theirs.rev + 1;
    if (await remote.push(key, RemoteFelga(copy.name, copy.book, next))) return copy.sentAs(next);
    // Another phone was quicker: once more on top of what it wrote.
  }
  return copy;
}

/// A club's part (its Plan, or its Felgalizacija) kept on this phone more
/// than once - one online, under two entries: it was joined once more when
/// the club's password had changed on another phone and this phone's Plan
/// heard of it before its Felgalizacija did (up to 2026-12-07). Of
/// [entries] (each with its password, its address online - null when not
/// known yet - and [rev] of when it last matched the one online; 0: never
/// online), each such part: the entry kept - the first that has been online
/// (so it never goes up as a new one), else the first - its twins, which go,
/// and the password it keeps: that of the one that matched the one online
/// last (a newer password, when only a twin has heard of it yet). Two with
/// one password at two addresses are two of their own: never one.
List<({int keep, List<int> twins, String password})> twinsIn(List<({String password, String? at, int rev})> entries) {
  // Each part by its first entry: the entries that are it.
  final parts = <int, List<int>>{};
  final firstOf = <int, int>{};
  for (var i = 0; i < entries.length; i++) {
    final b = entries[i];
    for (var j = 0; j < i; j++) {
      final a = entries[j];
      if (firstOf.containsKey(j)) continue; // itself a twin: its first one is looked at
      final sameAddress = a.at != null && a.at == b.at;
      final samePassword = a.password.isNotEmpty && a.password == b.password && (a.at == null || b.at == null);
      if (sameAddress || samePassword) {
        firstOf[i] = j;
        (parts[j] ??= [j]).add(i);
        break;
      }
    }
  }
  return [
    for (final first in parts.keys.toList()..sort())
      () {
        final all = parts[first]!;
        final keep = all.firstWhere((i) => entries[i].rev > 0, orElse: () => first);
        var newest = keep;
        for (final i in all) {
          if (entries[i].rev > entries[newest].rev) newest = i;
        }
        return (keep: keep, twins: [for (final i in all) if (i != keep) i], password: entries[newest].password);
      }(),
  ];
}

/// Where [password] leads: the Felgalizacija and its address; null when it
/// leads nowhere (none has it, or it was changed). One from before addresses
/// is at the place of the password itself.
Future<({String at, RemoteFelga felga})?> findFelga(FelgaRemote remote, String password,
    {SharedKind kind = felgaKind}) async {
  final key = kind.key(password);
  final there = await remote.fetch(key);
  if (there == null || there.closed) return null;
  final at = there.pointsTo;
  final felga = at == null ? there : await remote.fetch(at);
  if (felga == null || felga.isNote) return null;
  // Its password now is another: this one leads nowhere.
  final now = kind.passwordOf(felga.book);
  if (now != null && now != password) return null;
  return (at: at ?? key, felga: felga);
}

/// Puts [mine] online: a new one at a new address ([address]), with a note
/// at the place of [password] that leads to it; one from before addresses
/// moved there the same way (what is at the old place taken in first). One
/// already at an address is just brought together with what is there.
Future<FelgaCopy> putOnline(FelgaRemote remote, String password, FelgaCopy mine,
    {String? address, SharedKind kind = felgaKind}) async {
  final at = mine.at;
  if (at != null) return syncFelga(remote, at, mine, kind: kind);
  final key = kind.key(password);
  var copy = mine;
  if (copy.rev != 0) {
    // At the place of its password: moved on by another phone, or here to move.
    final there = await remote.fetch(key);
    if (there != null && there.pointsTo != null) {
      return syncFelga(remote, there.pointsTo!, copy.movedTo(there.pointsTo!, rev: -1), kind: kind);
    }
    copy = await syncFelga(remote, key, copy, kind: kind);
  }
  final to = address ?? newFelgaAddress();
  if (!await remote.push(to, RemoteFelga(copy.name, copy.book, 1))) return mine;
  copy = copy.movedTo(to).sentAs(1);
  final before = await remote.fetch(key);
  await remote.push(key, RemoteFelga.note(copy.name, to, (before?.rev ?? 0) + 1));
  return copy;
}

/// [password] of the Felgalizacija at [at] becomes [next]: a note for [next]
/// that leads there, and the note of [password] closed. False (nothing
/// changed) when it cannot be done.
Future<bool> movePassword(FelgaRemote remote, String at, String name, String password, String next,
    {SharedKind kind = felgaKind}) async {
  if (!await remote.push(kind.key(next), RemoteFelga.note(name, at, 1))) return false;
  final key = kind.key(password);
  for (var attempt = 0; attempt < 3; attempt++) {
    final old = await remote.fetch(key);
    if (old == null || old.pointsTo != at) return true; // nothing of it to close
    if (await remote.push(key, RemoteFelga.closed(name, old.rev + 1))) return true;
  }
  return true;
}

/// The Felgalizacije in the Firebase Realtime Database, under `/felga/<key>`,
/// written by signed-in phones only.
class FirebaseFelgaRemote implements FelgaRemote {
  FirebaseFelgaRemote({
    required OnlineConfig config,
    required JsonHttp http,
    required FirebaseSession session,
    this.timeout = const Duration(seconds: 8),
  })  : _config = config,
        _http = http,
        _session = session;

  static const String path = 'felga';

  final OnlineConfig _config;
  final JsonHttp _http;
  final FirebaseSession _session;
  final Duration timeout;

  Future<({String id, String token})> _signedIn() => _session.signedIn().timeout(timeout);

  Uri _url(String key, String token) =>
      Uri.parse('${_config.databaseUrl}/$path/$key.json').replace(queryParameters: {'auth': token});

  @override
  Future<String> me() async => (await _signedIn()).id;

  @override
  Future<RemoteFelga?> fetch(String key) async {
    final session = await _signedIn();
    final reply = await _http.send('GET', _url(key, session.token)).timeout(timeout);
    if (!reply.ok) throw OnlineException('Felgalizacija answered ${reply.status}');
    final json = jsonDecode(reply.body);
    if (json == null) return null;
    if (json is! Map) throw const OnlineException('Felgalizacija is not readable');
    final name = json['name'], book = json['book'], rev = json['rev'];
    if (name is! String || book is! String || rev is! num) {
      throw const OnlineException('Felgalizacija is not readable');
    }
    return RemoteFelga(name, book, rev.toInt());
  }

  @override
  Future<int?> revOf(String key) async {
    final session = await _signedIn();
    final reply = await _http.send('GET', _url('$key/rev', session.token)).timeout(timeout);
    if (!reply.ok) throw OnlineException('Felgalizacija answered ${reply.status}');
    final json = jsonDecode(reply.body);
    if (json == null) return null;
    if (json is! num) throw const OnlineException('Felgalizacija is not readable');
    return json.toInt();
  }

  @override
  Future<bool> push(String key, RemoteFelga next) async {
    final session = await _signedIn();
    final reply = await _http
        .send('PUT', _url(key, session.token),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'name': next.name, 'book': next.book, 'rev': next.rev}))
        .timeout(timeout);
    if (reply.ok) return true;
    if (reply.status == 401 || reply.status == 403) return false;
    throw OnlineException('Felgalizacija answered ${reply.status}');
  }
}

/// The online place played on this device's own storage, with the same rule
/// (each write one more than the one before): for trying the app out locally
/// (and the tests) without touching the real one.
class StorageFelgaRemote implements FelgaRemote {
  StorageFelgaRemote(this._storage, {required this.uid});

  final StorageService _storage;
  final String uid;

  static String storageKeyOf(String key) => 'dartle.felga-test-online.$key';

  @override
  Future<String> me() async => uid;

  @override
  Future<RemoteFelga?> fetch(String key) async {
    final raw = await _storage.read(storageKeyOf(key));
    if (raw == null) return null;
    final json = jsonDecode(raw) as Map<String, Object?>;
    return RemoteFelga(json['name'] as String, json['book'] as String, (json['rev'] as num).toInt());
  }

  @override
  Future<int?> revOf(String key) async => (await fetch(key))?.rev;

  @override
  Future<bool> push(String key, RemoteFelga next) async {
    final now = await fetch(key);
    if (next.rev != (now?.rev ?? 0) + 1) return false;
    await _storage.write(storageKeyOf(key), jsonEncode({'name': next.name, 'book': next.book, 'rev': next.rev}));
    return true;
  }
}

/// SHA-256 of [message], as 64 hex digits (no package needed; kept to 32-bit
/// steps so it gives the same answer compiled to JavaScript).
String sha256Hex(List<int> message) {
  const k = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];
  const mask = 0xffffffff;
  int rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & mask;

  final bytes = [...message, 0x80];
  while (bytes.length % 64 != 56) {
    bytes.add(0);
  }
  final bits = message.length * 8; // under 2^32 bits: the high four bytes are 0
  bytes.addAll([0, 0, 0, 0, (bits >> 24) & 0xff, (bits >> 16) & 0xff, (bits >> 8) & 0xff, bits & 0xff]);

  final h = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];
  final w = List<int>.filled(64, 0);
  for (var chunk = 0; chunk < bytes.length; chunk += 64) {
    for (var i = 0; i < 16; i++) {
      final at = chunk + i * 4;
      w[i] = ((bytes[at] << 24) | (bytes[at + 1] << 16) | (bytes[at + 2] << 8) | bytes[at + 3]) & mask;
    }
    for (var i = 16; i < 64; i++) {
      final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
      final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & mask;
    }
    var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7];
    for (var i = 0; i < 64; i++) {
      final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      final ch = (e & f) ^ ((e ^ mask) & g);
      final t1 = (hh + s1 + ch + k[i] + w[i]) & mask;
      final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final t2 = (s0 + maj) & mask;
      hh = g;
      g = f;
      f = e;
      e = (d + t1) & mask;
      d = c;
      c = b;
      b = a;
      a = (t1 + t2) & mask;
    }
    h[0] = (h[0] + a) & mask;
    h[1] = (h[1] + b) & mask;
    h[2] = (h[2] + c) & mask;
    h[3] = (h[3] + d) & mask;
    h[4] = (h[4] + e) & mask;
    h[5] = (h[5] + f) & mask;
    h[6] = (h[6] + g) & mask;
    h[7] = (h[7] + hh) & mask;
  }
  return [for (final v in h) v.toRadixString(16).padLeft(8, '0')].join();
}

/// Whether [book] is a book at all (a Felgalizacija's or a Plan's): an object
/// with its list of members. Anything else online is never taken in.
bool bookReadable(String book) {
  try {
    final data = jsonDecode(book);
    return data is Map && data['members'] is List;
  } on Object {
    return false;
  }
}
