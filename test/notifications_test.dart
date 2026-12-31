import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tmassist/core/services/notification_read_store.dart';
import 'package:tmassist/utils/notifications.dart';

Timestamp _at(int day) => Timestamp.fromDate(DateTime(2026, 12, day));

NotificationTicket _ticket(
  String id,
  String status, {
  int assigned = 1,
  int updated = 1,
  String technician = 'tech',
  String customer = 'cust',
}) => (
  id: id,
  data: {
    'title': 'Title $id',
    'status': status,
    'technicianId': technician,
    'customerId': customer,
    'assignedAt': _at(assigned),
    'updatedAt': _at(updated),
  },
);

List<String> _ids(List<AppNotification> items) => [
  for (final n in items) n.ticketId,
];

void main() {
  group('technician', () {
    test('own tickets, newest assignment first, not cancelled or others', () {
      final items = buildNotifications(NotificationRole.technician, 'tech', [
        _ticket('old', 'RESOLVED', assigned: 2, updated: 20),
        _ticket('new', 'ASSIGNED', assigned: 9),
        _ticket('gone', 'CANCELLED', assigned: 10),
        _ticket('other', 'ASSIGNED', technician: 'someone'),
      ]);
      expect(_ids(items), ['new', 'old']);
      expect(items.first.message, 'New ticket assigned to you');
      expect(items.first.title, 'Title new');
      expect([for (final n in items) n.needsAction], [true, false]);
    });

    test('only a new assignment changes the state', () {
      String state(NotificationTicket t) => buildNotifications(
        NotificationRole.technician,
        'tech',
        [t],
      ).single.state;
      final first = state(_ticket('a', 'ASSIGNED'));
      expect(state(_ticket('a', 'IN_PROGRESS', updated: 5)), first);
      expect(state(_ticket('a', 'ASSIGNED', assigned: 3)), isNot(first));
    });
  });

  group('technician sign-off', () {
    AppNotification one(NotificationTicket t) =>
        buildNotifications(NotificationRole.technician, 'tech', [t]).single;

    test('Closed replaces the assignment item', () {
      final item = one(_ticket('a', 'CLOSED', assigned: 2, updated: 9));
      expect(item.message, 'Your report has been signed off');
      expect(item.title, 'Title a');
      expect(item.kind, NotificationKind.closed);
      expect(item.needsAction, isFalse);
      // The same date as the customer's Closed item.
      final customer = buildNotifications(NotificationRole.customer, 'cust', [
        _ticket('a', 'CLOSED', assigned: 2, updated: 9),
      ]).single;
      expect(item.time, customer.time);
      expect(item.time, DateTime(2026, 12, 9));
    });

    test('In Progress and Resolved change nothing', () {
      final assigned = one(_ticket('a', 'ASSIGNED'));
      for (final status in ['IN_PROGRESS', 'RESOLVED']) {
        final item = one(_ticket('a', status, updated: 9));
        expect(item.message, assigned.message);
        expect(item.state, assigned.state);
        expect(item.time, assigned.time);
      }
      expect(one(_ticket('a', 'CLOSED')).state, isNot(assigned.state));
    });

    test('the other roles are as before', () {
      expect(
        one(_ticket('a', 'CLOSED')).kind,
        isNot(NotificationKind.assigned),
      );
      expect(
        buildNotifications(NotificationRole.supervisor, 'boss', [
          _ticket('a', 'CLOSED'),
        ]),
        isEmpty,
      );
      final customer = buildNotifications(NotificationRole.customer, 'cust', [
        _ticket('a', 'CLOSED'),
      ]).single;
      expect(customer.message, 'Your ticket has been closed');
      expect(customer.quietIfOlder, isFalse);
    });
  });

  group('sign-off and saved marks', () {
    List<AppNotification> items(List<NotificationTicket> tickets) =>
        buildNotifications(NotificationRole.technician, 'tech', tickets);

    // The app first runs with the sign-off notification on 10 December.
    NotificationReadStore store() =>
        NotificationReadStore('tech', now: () => DateTime(2026, 12, 10));

    /// The marks of someone who used the app before: the assignment key only.
    void usedBefore() => SharedPreferences.setMockInitialValues({
      'notifications_read_tech': [
        items([_ticket('a', 'ASSIGNED')]).single.readKey,
      ],
    });

    test('a ticket closed before the update stays read', () async {
      usedBefore();
      final closed = items([
        _ticket('a', 'CLOSED', updated: 5),
        _ticket('never-opened', 'CLOSED', updated: 6),
      ]);
      final read = await store().load(closed, settled: true);
      expect(unreadCount(closed, read!), 0);
    });

    test('a later sign-off is unread until opened', () async {
      usedBefore();
      // The first look, while the report still waits.
      await store().load(items([_ticket('a', 'RESOLVED')]), settled: true);

      final closed = items([_ticket('a', 'CLOSED', updated: 12)]);
      final read = await store().load(closed, settled: true);
      expect(unreadCount(closed, read!), 1);

      final after = await store().markRead(closed, closed);
      expect(unreadCount(closed, after), 0);
      expect(after, {closed.single.readKey});
    });

    test('an old sign-off that arrives late is still read', () async {
      usedBefore();
      // First only a local copy that does not show the closing yet.
      await store().load(items([_ticket('a', 'RESOLVED')]), settled: true);
      final closed = items([_ticket('a', 'CLOSED', updated: 8)]);
      final read = await store().load(closed, settled: true);
      expect(unreadCount(closed, read!), 0);
    });

    test('first use: old sign-offs are read', () async {
      SharedPreferences.setMockInitialValues({});
      final closed = items([_ticket('a', 'CLOSED', updated: 5)]);
      final read = await store().load(closed, settled: true);
      expect(unreadCount(closed, read!), 0);
    });
  });

  group('customer', () {
    AppNotification one(NotificationTicket t) =>
        buildNotifications(NotificationRole.customer, 'cust', [t]).single;

    test('a message for each status, one item per ticket', () {
      expect(
        one(_ticket('a', 'ASSIGNED')).message,
        'A technician has been assigned to your ticket',
      );
      expect(
        one(_ticket('a', 'IN_PROGRESS')).message,
        'Your technician has started working on your ticket',
      );
      expect(
        one(_ticket('a', 'RESOLVED')).message,
        'Your ticket has been resolved',
      );
      expect(
        one(_ticket('a', 'CLOSED')).message,
        'Your ticket has been closed',
      );
    });

    test('new, cancelled and other customers give nothing', () {
      expect(
        buildNotifications(NotificationRole.customer, 'cust', [
          _ticket('n', 'NEW'),
          _ticket('c', 'CANCELLED'),
          _ticket('o', 'RESOLVED', customer: 'someone'),
        ]),
        isEmpty,
      );
    });

    test('status or reassignment changes the state, ticks do not', () {
      final base = one(_ticket('a', 'IN_PROGRESS')).state;
      expect(one(_ticket('a', 'IN_PROGRESS', updated: 8)).state, base);
      expect(one(_ticket('a', 'RESOLVED')).state, isNot(base));
      expect(one(_ticket('a', 'IN_PROGRESS', assigned: 4)).state, isNot(base));
    });

    test('newest first: assignment time when assigned, else last update', () {
      final items = buildNotifications(NotificationRole.customer, 'cust', [
        _ticket('assigned', 'ASSIGNED', assigned: 5, updated: 30),
        _ticket('resolved', 'RESOLVED', updated: 9),
      ]);
      expect(_ids(items), ['resolved', 'assigned']);
    });
  });

  test('supervisor: only reports waiting for sign-off, newest first', () {
    final items = buildNotifications(NotificationRole.supervisor, 'boss', [
      _ticket('a', 'RESOLVED', updated: 2),
      _ticket('b', 'CLOSED'),
      _ticket('c', 'ASSIGNED'),
      _ticket('d', 'RESOLVED', updated: 7),
    ]);
    expect(_ids(items), ['d', 'a']);
    expect(items.first.message, 'A report is waiting for your sign-off');
    expect(items.every((n) => n.needsAction), isTrue);
  });

  test('the badge number', () {
    expect(badgeText(1), '1');
    expect(badgeText(9), '9');
    expect(badgeText(10), '9+');
  });

  group('saved read items', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    final items = buildNotifications(NotificationRole.technician, 'tech', [
      _ticket('open', 'ASSIGNED', assigned: 3),
      _ticket('done', 'CLOSED'),
    ]);

    test('first use: only items needing action are unread', () async {
      final read = await NotificationReadStore(
        'tech',
      ).load(items, settled: true);
      expect(unreadCount(items, read!), 1);
      expect(read, {items.last.readKey});
    });

    test('first use waits for the real ticket list', () async {
      final store = NotificationReadStore('tech');
      expect(await store.load(const [], settled: false), isNull);
      final read = await store.load(items, settled: true);
      expect(unreadCount(items, read!), 1);
    });

    test('a read item stays read after a restart, per user', () async {
      await NotificationReadStore('tech').markRead(items, [items.first]);
      final again = await NotificationReadStore(
        'tech',
      ).load(items, settled: true);
      expect(unreadCount(items, again!), 0);

      final other = await NotificationReadStore(
        'second',
      ).load(items, settled: true);
      expect(unreadCount(items, other!), 1);
    });

    test('only the latest state of a ticket is kept', () async {
      final store = NotificationReadStore('tech');
      await store.markRead(items, items);
      final moved = buildNotifications(NotificationRole.technician, 'tech', [
        _ticket('open', 'ASSIGNED', assigned: 8),
      ]);
      expect(unreadCount(moved, (await store.load(moved, settled: true))!), 1);

      final read = await store.markRead(moved, moved);
      expect(read.where((k) => k.startsWith('open|')), [moved.single.readKey]);
    });

    test('a ticket that appears later is unread', () async {
      final store = NotificationReadStore('cust');
      await store.load(const [], settled: true);
      final later = buildNotifications(NotificationRole.customer, 'cust', [
        _ticket('a', 'RESOLVED'),
      ]);
      expect(unreadCount(later, (await store.load(later, settled: true))!), 1);
    });
  });
}
