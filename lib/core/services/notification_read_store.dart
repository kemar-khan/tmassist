import 'package:shared_preferences/shared_preferences.dart';

import '../../utils/notifications.dart';

/// Which notifications were read, saved on this device under the user's ID, so
/// another account on the same phone has its own.
class NotificationReadStore {
  NotificationReadStore(this.uid, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final String uid;

  /// The current time; tests pass their own.
  final DateTime Function() _now;

  String get _key => 'notifications_read_$uid';

  // When this user first ran the app with the sign-off notification.
  String get _sinceKey => 'notifications_signoff_since_$uid';

  // One change at a time, so two quick calls cannot overwrite each other.
  Future<void> _queue = Future.value();

  Future<T> _inTurn<T>(Future<T> Function() change) {
    final result = _queue.then((_) => change());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// The read keys for [items]. The first time for this user, everything that
  /// needs no action is saved as read. That first save waits until [settled]
  /// (the ticket list really arrived); until then this returns null.
  Future<Set<String>?> load(
    List<AppNotification> items, {
    required bool settled,
  }) => _inTurn(() => _load(items, settled));

  Future<Set<String>?> _load(List<AppNotification> items, bool settled) async {
    final prefs = await SharedPreferences.getInstance();
    // Noted on the first look, even before the ticket list has arrived.
    var since = prefs.getInt(_sinceKey);
    if (since == null) {
      since = _now().millisecondsSinceEpoch;
      await prefs.setInt(_sinceKey, since);
    }
    // Sign-offs from before then are not news.
    final old = {
      for (final n in items)
        if (n.quietIfOlder && (n.time?.millisecondsSinceEpoch ?? 0) <= since)
          n.readKey,
    };

    final saved = prefs.getStringList(_key);
    if (saved != null) return {...saved, ...old};
    if (!settled) return null;
    final first = {
      for (final n in items)
        if (!n.needsAction) n.readKey,
    };
    await prefs.setStringList(_key, first.toList());
    return {...first, ...old};
  }

  /// Saves [opened] as read and returns all read keys. Only the latest state of
  /// each ticket is kept. [items] is the whole list, for a first save.
  Future<Set<String>> markRead(
    List<AppNotification> items,
    Iterable<AppNotification> opened,
  ) => _inTurn(() async {
    final read = (await _load(items, true))!;
    final tickets = {for (final n in opened) n.ticketId};
    read
      ..removeWhere((key) => tickets.contains(key.split('|').first))
      ..addAll([for (final n in opened) n.readKey]);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, read.toList());
    return read;
  });
}
