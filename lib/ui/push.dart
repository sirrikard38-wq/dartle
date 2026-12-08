import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'install.dart';
import 'online_setup.dart';

/// Push notifications (the Plan's reminders): this phone asks to be told
/// things, Firebase Cloud Messaging gives it an address ("token"), and the
/// address goes on this phone's member in each Plan, where the daily job
/// (`tool/push.dart`, on GitHub) finds it. The notification itself is shown
/// by the service worker (`web/sw.js`).
///
/// Only the parts of the Firebase project that are public are here; what
/// sends is a key kept on GitHub alone.

/// The project's Web Push certificate (its public half).
const String pushVapidKey =
    'BNSyzGfRbpWagj5asXWrOtuMOklCkg-s9T8rc3JpujU0lWhPYskzKGjxpAIvKGhLwV0ey1DGLHrpK4FFny0PYU0';
const String pushProjectId = 'dartle-a5145';
const String pushSenderId = '271368743641';
const String pushAppId = '1:271368743641:web:a386419a25725dda702cc8';

/// The Firebase scripts that turn a phone's push subscription into an
/// address; loaded only when notifications are turned on.
const String _sdk = 'https://www.gstatic.com/firebasejs/10.14.1';

const String pushTokenKey = 'dartle.push-token';

enum PushState {
  /// Told things: allowed, and the address is here.
  on,

  /// Not asked yet (or asked and the address not got).
  off,

  /// Said no: only the phone's settings can allow it now.
  blocked,

  /// An iPhone in Safari: only Dartle added to the Home Screen can be told.
  homeScreenFirst,

  /// This browser (or the Android app) cannot be told things.
  unsupported,
}

bool get _onThisComputer {
  final host = web.window.location.hostname;
  return host == 'localhost' || host == '127.0.0.1';
}

bool get _iPhone => RegExp('iPhone|iPad|iPod').hasMatch(web.window.navigator.userAgent);

bool get _canPush =>
    !isNativeShell &&
    globalContext.has('Notification') &&
    globalContext.has('PushManager') &&
    (web.window.navigator as JSObject).has('serviceWorker');

String? pushToken() {
  try {
    return web.window.localStorage.getItem(pushTokenKey);
  } on Object {
    return null;
  }
}

PushState pushState() {
  // Trying the app out: the stand-in address (see [pushTurnOn]).
  if (_onThisComputer) return pushToken() != null ? PushState.on : PushState.off;
  if (!_canPush) {
    return _iPhone && !isNativeShell ? PushState.homeScreenFirst : PushState.unsupported;
  }
  final permission = web.Notification.permission;
  if (permission == 'denied') return PushState.blocked;
  return permission == 'granted' && pushToken() != null ? PushState.on : PushState.off;
}

/// Asks to be told things (call it from a press: an iPhone asks only then)
/// and gets this phone's address. Its state after; the address is in
/// [pushToken]. On this computer (localhost) nothing is asked: a stand-in
/// address, so trying the app never touches the real Firebase.
Future<PushState> pushTurnOn() async {
  if (_onThisComputer) {
    _keep('localhost-test-token');
    return PushState.on;
  }
  if (!_canPush) return pushState();
  try {
    // Asked at once, still inside the press.
    final asked = web.Notification.requestPermission().toDart;
    if ((await asked).toDart != 'granted') return pushState();
    final token = await _firebaseToken();
    if (token == null || token.isEmpty) return PushState.off;
    _keep(token);
    _refreshed = Future.value(token); // fresh: not asked again this opening
    return PushState.on;
  } on Object {
    return pushState();
  }
}

/// Notifications on here: this phone's address as Firebase has it now, asked
/// quietly (allowed already, so nothing is asked) once each time the app is
/// opened. An address can change - the phone's subscription renewed, say -
/// and the old one then leads nowhere ("404 UNREGISTERED" to the daily job,
/// 2026-12-08): the new one is kept. The one kept when it cannot be had.
///
/// Once on each phone the old address is dropped and a new one made: Firebase
/// hands back the one it remembers for up to a week, even one that already
/// leads nowhere.
Future<String?> pushRefresh() => _refreshed ??= _refresh();
Future<String?>? _refreshed;

/// Set once this phone's address has been made anew (see [pushRefresh]).
const String pushRenewedKey = 'dartle.push-renewed.v1';

/// Allowed on this phone - asked before, or in its settings - so its address
/// can be had without a question: notifications on by themselves, no tick
/// needed (2026-12-08). Not on this computer, where they are tried by hand.
bool get pushAllowed =>
    pushState() == PushState.on ||
    (!_onThisComputer && _canPush && web.Notification.permission == 'granted');

Future<String?> _refresh() async {
  if (_onThisComputer || !pushAllowed) return pushToken();
  try {
    final renew = web.window.localStorage.getItem(pushRenewedKey) == null;
    final token = await _firebaseToken(renew: renew);
    if (token == null || token.isEmpty) return pushToken();
    _keep(token);
    if (renew) web.window.localStorage.setItem(pushRenewedKey, '1');
    return token;
  } on Object {
    return pushToken();
  }
}

void _keep(String token) {
  try {
    web.window.localStorage.setItem(pushTokenKey, token);
  } on Object {
    // Asked again next time.
  }
}

Future<void> _script(String src) {
  final done = Completer<void>();
  final script = web.HTMLScriptElement()..src = src;
  script.onload = ((web.Event _) => done.complete()).toJS;
  script.onerror = ((web.Event _) => done.completeError(StateError('$src did not load'))).toJS;
  web.document.head!.append(script);
  return done.future;
}

/// The address Firebase gives this phone's push subscription (made on the
/// service worker of the app). [renew]: the one it has dropped first, so a
/// new one is made.
Future<String?> _firebaseToken({bool renew = false}) async {
  if (!globalContext.has('firebase')) {
    await _script('$_sdk/firebase-app-compat.js');
    await _script('$_sdk/firebase-messaging-compat.js');
  }
  final firebase = globalContext.getProperty<JSObject>('firebase'.toJS);
  final apps = firebase.getProperty<JSObject>('apps'.toJS).getProperty<JSNumber>('length'.toJS).toDartInt;
  if (apps == 0) {
    final config = JSObject()
      ..setProperty('apiKey'.toJS, (onlineConfigNow?.apiKey ?? '').toJS)
      ..setProperty('projectId'.toJS, pushProjectId.toJS)
      ..setProperty('messagingSenderId'.toJS, pushSenderId.toJS)
      ..setProperty('appId'.toJS, pushAppId.toJS);
    firebase.callMethod('initializeApp'.toJS, config);
  }
  final registration = await web.window.navigator.serviceWorker.ready.toDart;
  final messaging = firebase.callMethod<JSObject>('messaging'.toJS);
  final options = JSObject()
    ..setProperty('vapidKey'.toJS, pushVapidKey.toJS)
    ..setProperty('serviceWorkerRegistration'.toJS, registration);
  if (renew) {
    try {
      // Asked first, so Firebase knows the app's service worker (else it
      // looks for one of its own, which the app does not have).
      await messaging.callMethod<JSPromise<JSString>>('getToken'.toJS, options).toDart;
      await messaging.callMethod<JSPromise<JSAny?>>('deleteToken'.toJS).toDart;
    } on Object {
      // None to drop: a new one is made all the same.
    }
  }
  final token = await messaging.callMethod<JSPromise<JSString>>('getToken'.toJS, options).toDart;
  return token.toDart;
}
