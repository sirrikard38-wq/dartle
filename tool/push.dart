// The Plan's push notifications, sent by a GitHub job every 30 minutes
// (.github/workflows/push.yml):
//
//  * from 12:00 (Croatian time), once a day: everyone who has not voted
//    yet is reminded ([planReminders]);
//  * between 08:00 and 22:00: a training agreed since is told to everyone
//    ([planAnnouncements]), and so is a week whose training was called off
//    ([planCancellations]); on Thursdays from noon, a match with fewer than
//    4 yes ([planShortHanded]) - each marked as told in its Plan, online;
//  * at any hour: "I'm late" to a training, to everyone else coming to it
//    ([planLate]), marked as told the same way.
//
// It reads every Plan online with the project's service account (the
// GitHub secret FIREBASE_SERVICE_ACCOUNT, which never leaves GitHub) and
// sends through Firebase Cloud Messaging. Run by hand with a name
// (PUSH_TEST_TO), it only sends a test notification to that member.
import 'dart:convert';
import 'dart:io';

import 'package:dartle/dartle.dart';
import 'package:googleapis_auth/auth_io.dart';
import 'package:http/http.dart' as http;

const String project = 'dartle-a5145';
const String appLink = 'https://sirrikard38-wq.github.io/dartle/';

Future<void> main() async {
  final account = Platform.environment['FIREBASE_SERVICE_ACCOUNT'] ?? '';
  if (account.trim().isEmpty) {
    _say('warning', 'No FIREBASE_SERVICE_ACCOUNT secret: nothing sent.');
    return;
  }
  final database = (jsonDecode(File('web/online.json').readAsStringSync()) as Map)['databaseUrl'] as String;
  final client = await clientViaServiceAccount(ServiceAccountCredentials.fromJson(account), const [
    'https://www.googleapis.com/auth/firebase.database',
    'https://www.googleapis.com/auth/firebase.messaging',
    'https://www.googleapis.com/auth/userinfo.email',
  ]);
  try {
    await _run(client, database, (Platform.environment['PUSH_TEST_TO'] ?? '').trim());
  } on Object catch (e) {
    _say('error', 'Stopped: ${e.runtimeType}: ${'$e'.split('\n').first}');
    rethrow;
  } finally {
    client.close();
    _say('notice', _summary());
  }
}

// What the run did, in numbers only (the repository is public: never a
// name, a password or an address), shown on the run's page and readable
// through the API without signing in.
final List<String> _done = [];
var _sent = 0;
final Map<String, int> _failed = {};

void _say(String level, String text) => stdout.writeln('::$level title=Plan notifications::$text');

String _summary() {
  final notSent = _failed.values.fold(0, (a, b) => a + b);
  final why = [for (final MapEntry(:key, :value) in _failed.entries) '$key x$value'].join(', ');
  return [..._done, 'Sent: $_sent.', if (notSent > 0) 'Not sent: $notSent ($why).'].join(' ');
}

Future<void> _run(http.Client client, String database, String testTo) async {
  final now = zagrebTime(DateTime.now().toUtc());
  stdout.writeln('Croatian time: $now');
  final places = await _get(client, '$database/felga.json');
  if (places is! Map) {
    stdout.writeln('Nothing online.');
    _done.add('Nothing online.');
    return;
  }
  // Every Plan online: its address, name, book and how many times it was written.
  final plans = <({String key, String name, PlanBook book, int rev})>[];
  for (final MapEntry(:key, :value) in places.entries) {
    if (value is! Map || value['book'] is! String || value['rev'] is! num) continue;
    try {
      final data = jsonDecode(value['book'] as String);
      if (data is! Map || data['kind'] != 'plan') continue;
      plans.add((
        key: '$key',
        name: '${value['name'] ?? 'Plan'}',
        book: PlanBook.fromJson(value['book'] as String),
        rev: (value['rev'] as num).toInt(),
      ));
    } on Object {
      continue; // not a Plan, or unreadable
    }
  }
  stdout.writeln('${plans.length} Plans online.');
  final members = [for (final p in plans) ...p.book.members];
  String two(int n) => n.toString().padLeft(2, '0');
  _done.add('Croatian time ${two(now.hour)}:${two(now.minute)}. Plans online: ${plans.length}. '
      'Members: ${members.length}, with notifications on: ${members.where((m) => m.push != null).length} '
      '(turned off in the app: ${members.where((m) => m.push != null && m.quiet).length}).');

  if (testTo.isNotEmpty) {
    var sent = 0;
    for (final plan in plans) {
      for (final m in plan.book.members) {
        if (m.push != null && m.name.trim().toLowerCase() == testTo.toLowerCase()) {
          if (await _send(client, plan.key, PlanNotice(
              token: m.push!, title: 'Plan · ${plan.name}', body: 'Probna obavijest: radi! 🎯', tag: 'test'))) {
            sent++;
          }
        }
      }
    }
    stdout.writeln('Test: $sent sent to "$testTo".');
    final named = members.where((m) => m.name.trim().toLowerCase() == testTo.toLowerCase());
    _done.add('Test: members with the name given: ${named.length}, '
        'with notifications on: ${named.where((m) => m.push != null).length}.');
    return;
  }

  // The reminder, once a day from noon.
  if (remindNow(now)) {
    final day = planDate(now);
    final log = '$database/pushlog/$day.json';
    if (await _get(client, log) == null) {
      var sent = 0;
      for (final plan in plans) {
        for (final notice in planReminders(plan.book, plan.name, now)) {
          if (await _send(client, plan.key, notice)) sent++;
        }
      }
      await client.put(Uri.parse(log), body: jsonEncode({'at': DateTime.now().toUtc().toIso8601String(), 'sent': sent}));
      stdout.writeln('Reminders: $sent sent.');
      _done.add('Noon reminder: $sent.');
    } else {
      stdout.writeln('Reminders: already sent today.');
      _done.add('Noon reminder: sent earlier today.');
    }
  } else {
    _done.add('Noon reminder: only from 12 to 21.');
  }

  // Between 08:00 and 22:00: trainings agreed since, weeks called off and
  // (Thursdays, from noon) matches short of players, and a club password
  // someone changed - each told once,
  // marked as told in the Plan online first.
  if (announceNow(now)) {
    for (final plan in plans) {
      final agreed = planAnnouncements(plan.book, plan.name, now);
      final off = planCancellations(plan.book, plan.name, now);
      final short = remindNow(now) ? planShortHanded(plan.book, plan.name, now) : (notices: <PlanNotice>[], told: <String>[]);
      final password = planPasswordChanges(plan.book, plan.name, now);
      final told = [
        for (final term in agreed.terms)
          if (plan.book.slotOf(term) case final slot?) slot.id,
        ...off.told,
        ...short.told,
        ...password.told,
      ];
      if (told.isEmpty) continue;
      if (!await _markTold(client, database, plan.key, told)) continue; // changed meanwhile: next time
      var sent = 0;
      for (final notice in [...agreed.notices, ...off.notices, ...short.notices, ...password.notices]) {
        if (await _send(client, plan.key, notice)) sent++;
      }
      stdout.writeln('Plan ${plan.key.substring(0, 6)}…: ${told.length} told, $sent sent.');
      _done.add('Told once: ${told.length}.');
    }
  }

  // "I'm late": at any hour, to everyone else coming to that training -
  // marked as told in the Plan online first.
  for (final plan in plans) {
    final late = planLate(plan.book, plan.name, now);
    if (late.told.isEmpty) continue;
    if (!await _markTold(client, database, plan.key, late.told)) continue; // changed meanwhile: next time
    var sent = 0;
    for (final notice in late.notices) {
      if (await _send(client, plan.key, notice)) sent++;
    }
    stdout.writeln('Plan ${plan.key.substring(0, 6)}…: ${late.told.length} late, $sent sent.');
    _done.add("I'm late: ${late.told.length}.");
  }
}

/// Marks [told] ([PlanBook.announced]) in the Plan at [key] - on the book as
/// it is online now, written only if nobody wrote it in between (else false,
/// and it is tried again on the next run).
Future<bool> _markTold(http.Client client, String database, String key, List<String> told) async {
  final url = Uri.parse('$database/felga/$key.json');
  final read = await client.get(url, headers: {'X-Firebase-ETag': 'true'});
  final tag = read.headers['etag'];
  final record = jsonDecode(read.body);
  if (read.statusCode != 200 || tag == null || record is! Map) return false;
  final book = PlanBook.fromJson(record['book'] as String)..announced.addAll(told);
  final wrote = await client.put(url,
      headers: {'if-match': tag},
      body: jsonEncode({'name': record['name'], 'book': book.toJson(), 'rev': (record['rev'] as num).toInt() + 1}));
  return wrote.statusCode == 200;
}

Future<Object?> _get(http.Client client, String url) async {
  final reply = await client.get(Uri.parse(url));
  if (reply.statusCode != 200) throw HttpException('GET ${reply.statusCode}', uri: Uri.parse(url));
  return jsonDecode(reply.body);
}

/// One notification through Firebase Cloud Messaging, a tap on it opening
/// the Plan at [address] where it is about; false when it did not
/// go (an address no longer in use, say).
Future<bool> _send(http.Client client, String address, PlanNotice notice) async {
  final reply = await client.post(
    Uri.parse('https://fcm.googleapis.com/v1/projects/$project/messages:send'),
    headers: {'content-type': 'application/json'},
    body: jsonEncode({
      'message': {
        'token': notice.token,
        // Data only: the app's service worker shows it (web/sw.js).
        'data': {
          'title': notice.title,
          'body': notice.body,
          'tag': notice.tag,
          'link': planNoticeLink(appLink, address, notice.at),
        },
        'webpush': {
          'headers': {'Urgency': 'high', 'TTL': '43200'},
        },
      },
    }),
  );
  if (reply.statusCode != 200) {
    // Why, as Firebase says it ("404 UNREGISTERED": the phone no longer
    // has that address) - never the address itself.
    var why = '${reply.statusCode}';
    try {
      final error = (jsonDecode(reply.body) as Map)['error'] as Map;
      final details = error['details'];
      final code = details is List
          ? details.whereType<Map<String, Object?>>().map((d) => d['errorCode']).whereType<String>().firstOrNull
          : null;
      why = '$why ${code ?? error['status'] ?? ''}'.trim();
    } on Object {
      // Not Firebase's own answer: the status alone.
    }
    stdout.writeln('Not sent ($why).');
    _failed[why] = (_failed[why] ?? 0) + 1;
    return false;
  }
  _sent++;
  return true;
}
