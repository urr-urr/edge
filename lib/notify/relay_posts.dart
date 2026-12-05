// Which posts are news, and which the phone itself stays quiet for (fork
// addition).
//
// The listener plugin reports THAT an app posted. Two things it does not say
// decide whether the wrist should buzz:
//
//   * Is it new? Opening one WhatsApp chat makes WhatsApp post the others
//     again, unchanged. Each of those used to buzz like a fresh message.
//   * Would the phone interrupt for it? Do Not Disturb, bedtime modes and a
//     channel set to "Silent" do not stop a listener from being told.
//
// So a post is only the trigger. On it, the app's notifications now showing
// are read from the system (android/.../RelayPosts.kt) and compared with what
// was seen before. No title or text is read, only times and flags.

import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/services.dart';

import '../state/prefs.dart';

/// One showing notification, as far as the relay looks at it.
class RelayPost {
  const RelayPost({
    required this.key,
    this.group = '',
    this.summary = false,
    this.ongoing = false,
    this.alertOnce = false,
    this.postMs = 0,
    this.whenMs = 0,
    this.messageMs = 0,
    this.blocked = false,
    this.silent = false,
    this.viaHeader = false,
  });

  final String key;
  final String group;

  /// The header of a bundle, not a notification of its own.
  final bool summary;

  /// Music, a call, a download: never a ping.
  final bool ongoing;

  /// The app asked for an update of it not to alert again.
  final bool alertOnce;

  final int postMs;
  final int whenMs;

  /// When the newest message from someone else arrived; 0 when this is not a
  /// conversation.
  final int messageMs;

  /// Do Not Disturb (or a paused app) keeps it from interrupting.
  final bool blocked;

  /// The phone shows it without a sound: its channel or chat is on "Silent".
  final bool silent;

  /// It leaves the alerting to its bundle's header. With no header that
  /// alerts, nothing does: that is how an app posts a single one silently.
  final bool viaHeader;

  bool get mayBuzz => !blocked && !silent;

  /// The instant the content is from. Capped at the post: Android stamps a
  /// conversation it redacts with the time it is READ, which would make the
  /// same message newer on every look.
  int get contentMs {
    final t = messageMs > 0 ? messageMs : (whenMs > 0 ? whenMs : postMs);
    return postMs > 0 ? math.min(t, postMs) : t;
  }

  static RelayPost? parse(Object? v) {
    if (v is! Map) return null;
    final key = v['key'];
    if (key is! String || key.isEmpty) return null;
    int i(String k) => v[k] is num ? (v[k] as num).toInt() : 0;
    return RelayPost(
      key: key,
      group: v['group'] is String ? v['group'] as String : '',
      summary: v['summary'] == true,
      ongoing: v['ongoing'] == true,
      alertOnce: v['alertOnce'] == true,
      postMs: i('postMs'),
      whenMs: i('whenMs'),
      messageMs: i('messageMs'),
      blocked: v['blocked'] == true,
      silent: v['silent'] == true,
      viaHeader: v['viaHeader'] == true,
    );
  }
}

const MethodChannel _ch = MethodChannel('openstrap/relay_posts');

/// Do Not Disturb, as the band follows it: on is on.
///
/// The phone's own Do Not Disturb has exceptions (priority conversations,
/// starred contacts, chosen apps), and what those let through used to buzz the
/// band too. A band that buzzes in Do Not Disturb is broken to the one wearing
/// it, so the exceptions stay on the phone unless asked for.
class PhoneDnd {
  PhoneDnd._();

  static const String kExceptions = 'plus_relay_dnd_exceptions';

  /// Whether the phone's exceptions buzz the band too.
  static bool get exceptions => Prefs.getBool(kExceptions, false);

  /// Whether any Do Not Disturb mode is on. Null when Android did not answer;
  /// false where there is nothing to ask.
  static Future<bool?> active() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _ch
          .invokeMethod<bool>('dnd')
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      return null;
    }
  }
}

class RelaySnapshot {
  const RelaySnapshot({required this.dnd, this.posts});

  /// Whether the phone is in any Do Not Disturb mode.
  final bool dnd;

  /// Null when the system could not be asked about the notifications.
  final List<RelayPost>? posts;

  /// Null off Android or when the native side does not answer.
  static Future<RelaySnapshot?> read(String package) async {
    if (!Platform.isAndroid) return null;
    try {
      final m = await _ch
          .invokeMapMethod<String, Object?>('snapshot', {'package': package})
          .timeout(const Duration(seconds: 3));
      if (m == null) return null;
      final raw = m['posts'];
      return RelaySnapshot(
        dnd: m['dnd'] == true,
        posts: raw is! List
            ? null
            : [for (final p in raw) ?RelayPost.parse(p)],
      );
    } catch (_) {
      return null;
    }
  }
}

class _Seen {
  _Seen(this.contentMs, this.messageMs);
  final int contentMs;
  final int messageMs;
  bool showing = true;
}

/// Remembers what each app has already shown.
class RelayFreshness {
  final Map<String, _Seen> _seen = {}; // by key, least recent first
  final Map<String, int> _groupMs = {}; // newest content seen per bundle
  final Set<String> _known = {}; // packages looked at before

  static const int _maxSeen = 400;

  /// The first look at an app after a start cannot tell a post from a
  /// re-post, so what was already up, or is older than this, is not news.
  static const int _firstLookSettledMs = 10 * 1000;
  static const int _firstLookMaxAgeMs = 2 * 60 * 1000;

  /// The posts of [package] that are new since the last look, all of them
  /// remembered from now on, whether or not anything buzzes for them.
  List<RelayPost> take(String package, List<RelayPost> posts, int nowMs) {
    final first = _known.add(package);
    final fresh = <RelayPost>[];
    final before = Map<String, int>.of(_groupMs);
    for (final p in posts) {
      if (p.ongoing) continue;
      final content = p.contentMs;
      final beforeUs = first &&
          (nowMs - p.postMs > _firstLookSettledMs ||
              p.postMs - content > _firstLookMaxAgeMs);
      // Not counted as seen yet: the header that alerts for it is usually
      // posted right behind it, and that look has to find it new.
      if (p.viaHeader &&
          !beforeUs &&
          !posts.any((o) => o.summary && o.group == p.group && !o.silent)) {
        continue;
      }
      final prev = _seen.remove(p.key);
      _seen[p.key] =
          _Seen(math.max(content, prev?.contentMs ?? 0), p.messageMs);
      if (p.group.isNotEmpty) {
        _groupMs[p.group] = math.max(content, _groupMs[p.group] ?? 0);
      }
      if (beforeUs) continue;
      if (p.summary) {
        // The header of a bundle whose members are showing: they speak for
        // themselves. Alone, it is news only if it is newer than anything the
        // bundle has shown.
        if (posts.any((o) => !o.summary && o.group == p.group)) continue;
        final was = before[p.group];
        if (was != null && content <= was) continue;
      }
      if (prev != null) {
        if (content <= prev.contentMs) continue;
        // A message stamped by a server clock ahead of the phone's was capped
        // at its first post; on the second it would look newer than itself.
        if (p.messageMs > 0 && p.messageMs == prev.messageMs) continue;
        // An update the phone would not sound for. A conversation is judged on
        // its messages instead: a newer one is a new message.
        if (p.alertOnce && p.messageMs == 0 && prev.showing) continue;
      }
      fresh.add(p);
    }
    _sync(package, posts);
    while (_seen.length > _maxSeen) {
      _seen.remove(_seen.keys.first);
    }
    if (_groupMs.length > _maxSeen) _groupMs.clear();
    return fresh;
  }

  /// A notification of [package] went away; [posts] is what is left.
  void noteRemoved(String package, List<RelayPost> posts) =>
      _sync(package, posts);

  void _sync(String package, List<RelayPost> posts) {
    final showing = {for (final p in posts) p.key};
    _seen.forEach((key, s) {
      // "user|package|id|tag|uid"
      if (key.contains('|$package|')) s.showing = showing.contains(key);
    });
  }
}
