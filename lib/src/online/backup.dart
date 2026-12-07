import 'dart:convert';

import '../felga/felga_online.dart';

/// What is only this phone's (the favorites, the Countdown rounds) is kept
/// online too, with this phone's member of each club: someone back on a new
/// phone ("Are you Marko?") gets it all back.
///
/// It lies at a place of its own ([backupKey]: SHA-256 of the club's address
/// and the member), through the same online place as the clubs, so only the
/// club's members can find it. A backup is a map of the phone's storage keys
/// to what they hold.
String backupKey(String address, String member) => sha256Hex(utf8.encode('dartle-backup:$address:$member'));

/// The same backup always written the same way (the keys in order), so two
/// can be compared as text.
String encodeBackup(Map<String, String> backup) =>
    jsonEncode({for (final key in backup.keys.toList()..sort()) key: backup[key]});

Map<String, String> decodeBackup(String? text) {
  try {
    final json = jsonDecode(text ?? '');
    if (json is! Map) return {};
    return {
      for (final entry in json.entries)
        if (entry.key is String && entry.value is String) entry.key as String: entry.value as String,
    };
  } on Object {
    return {};
  }
}

/// Everything of [mine] and of [theirs]: maps key by key, lists with the
/// things of both (each once); anything else is [mine]'s.
Object? unionJson(Object? mine, Object? theirs) {
  if (mine is Map && theirs is Map) {
    return {
      for (final key in {...mine.keys, ...theirs.keys})
        key: mine.containsKey(key) && theirs.containsKey(key)
            ? unionJson(mine[key], theirs[key])
            : (mine.containsKey(key) ? mine[key] : theirs[key]),
    };
  }
  if (mine is List && theirs is List) {
    final seen = {for (final item in mine) jsonEncode(item)};
    return [...mine, for (final item in theirs) if (seen.add(jsonEncode(item))) item];
  }
  return mine ?? theirs;
}

/// A backup taken in: each key with what both have. A key in [keep] (the
/// player's name) stays this phone's; one that cannot be read stays as it is
/// here.
Map<String, String> mergeBackup(Map<String, String> mine, Map<String, String> theirs, {Set<String> keep = const {}}) {
  final out = <String, String>{...mine};
  theirs.forEach((key, value) {
    final here = mine[key];
    if (keep.contains(key)) return;
    if (here == null) {
      out[key] = value;
      return;
    }
    try {
      out[key] = jsonEncode(unionJson(jsonDecode(here), jsonDecode(value)));
    } on Object {
      // Not JSON: this phone's.
    }
  });
  return out;
}

/// What a phone remembers of its backup at a place: the [rev] it was last
/// seen as, and what was in it then ([sent]).
class BackupSeen {
  const BackupSeen(this.rev, this.sent);

  final int rev;
  final String sent;

  String toJson() => jsonEncode({'rev': rev, 'sent': sent});

  static BackupSeen? fromJson(String? text) {
    try {
      final json = jsonDecode(text ?? '') as Map<String, Object?>;
      return BackupSeen((json['rev'] as num).toInt(), json['sent'] as String);
    } on Object {
      return null;
    }
  }
}

/// [now] (what this phone has) and the backup at [key] brought together.
/// Only one phone writes a member's backup, so when this phone saw it last
/// and nothing changed here, nothing is asked online. The first time (a new
/// phone, a member just taken over) what is there comes in first; then what
/// is here goes up. Throws when the online place cannot be reached.
///
/// The answer: what this phone should have now ([now]), what to remember
/// ([seen]) and the backup that came in ([came]; null when none did).
Future<({Map<String, String> now, BackupSeen? seen, Map<String, String>? came})> syncBackup(
  FelgaRemote remote,
  String key,
  Map<String, String> now,
  BackupSeen? seen, {
  Set<String> keep = const {},
}) async {
  var mine = now;
  if (seen != null && seen.sent == encodeBackup(mine)) return (now: mine, seen: seen, came: null);
  final there = await remote.fetch(key);
  Map<String, String>? came;
  if (there != null && (seen == null || there.rev != seen.rev)) {
    came = decodeBackup(there.book);
    mine = mergeBackup(mine, came, keep: keep);
  }
  final text = encodeBackup(mine);
  final rev = there?.rev ?? 0;
  if (there != null && there.book == text) return (now: mine, seen: BackupSeen(rev, text), came: came);
  if (await remote.push(key, RemoteFelga('backup', text, rev + 1))) {
    return (now: mine, seen: BackupSeen(rev + 1, text), came: came);
  }
  // Refused (another write was quicker): looked at again next time.
  return (now: mine, seen: seen, came: came);
}
