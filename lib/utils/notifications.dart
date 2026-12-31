/// The in-app notifications of each role, built only from ticket data the Home
/// screens already load. Nothing here reads or writes Firestore.
library;

import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;

enum NotificationRole { technician, customer, supervisor }

/// What a notification is about; the list picks its icon from this.
enum NotificationKind { assigned, inProgress, resolved, closed, signOff }

const _customerKinds = {
  'ASSIGNED': NotificationKind.assigned,
  'IN_PROGRESS': NotificationKind.inProgress,
  'RESOLVED': NotificationKind.resolved,
  'CLOSED': NotificationKind.closed,
};

/// A loaded ticket document: its id and fields.
typedef NotificationTicket = ({String id, Map<String, dynamic> data});

/// One ticket's latest notification.
class AppNotification {
  const AppNotification({
    required this.ticketId,
    required this.title,
    required this.message,
    required this.kind,
    required this.state,
    required this.needsAction,
    this.time,
    this.quietIfOlder = false,
  });

  final String ticketId;

  /// The ticket's title.
  final String title;
  final String message;
  final NotificationKind kind;

  /// What was notified. The item is unread again when this changes.
  final String state;

  /// The reader still has something to do, so the item starts unread even the
  /// first time the app looks.
  final bool needsAction;
  final DateTime? time;

  /// A kind added after people already had saved read marks (the technician's
  /// sign-off): one that happened before the app first knew the kind counts as
  /// read.
  final bool quietIfOlder;

  /// How a read item is saved on the device.
  String get readKey => '$ticketId|$state';
}

const technicianMessage = 'New ticket assigned to you';
const signedOffMessage = 'Your report has been signed off';
const supervisorMessage = 'A report is waiting for your sign-off';
const customerMessages = {
  'ASSIGNED': 'A technician has been assigned to your ticket',
  'IN_PROGRESS': 'Your technician has started working on your ticket',
  'RESOLVED': 'Your ticket has been resolved',
  'CLOSED': 'Your ticket has been closed',
};

/// The notifications of [role] for the user [uid], newest first, one per
/// ticket.
List<AppNotification> buildNotifications(
  NotificationRole role,
  String uid,
  Iterable<NotificationTicket> tickets,
) {
  final items = <AppNotification>[];
  for (final ticket in tickets) {
    final data = ticket.data;
    final status = (data['status'] ?? '').toString().toUpperCase();
    final assignedAt = _time(data['assignedAt']);
    final updatedAt = _time(data['updatedAt']);
    // Changes only when the ticket is assigned or reassigned.
    final assignment = '${assignedAt?.millisecondsSinceEpoch ?? 0}';

    final String message;
    final NotificationKind kind;
    final String state;
    final DateTime? time;
    var needsAction = false;
    var quietIfOlder = false;
    switch (role) {
      case NotificationRole.technician:
        if (data['technicianId'] != uid || status == 'CANCELLED') continue;
        // Signed off by the supervisor. In Progress and Resolved are the
        // technician's own changes, so they leave the assignment item as it is.
        if (status == 'CLOSED') {
          message = signedOffMessage;
          kind = NotificationKind.closed;
          state = '$status|$assignment';
          time = updatedAt;
          quietIfOlder = true;
        } else {
          message = technicianMessage;
          kind = NotificationKind.assigned;
          state = assignment;
          time = assignedAt ?? updatedAt;
          needsAction = status == 'ASSIGNED';
        }
      case NotificationRole.customer:
        final text = customerMessages[status];
        if (data['customerId'] != uid || text == null) continue;
        message = text;
        kind = _customerKinds[status]!;
        state = '$status|$assignment';
        time = status == 'ASSIGNED' ? assignedAt ?? updatedAt : updatedAt;
      case NotificationRole.supervisor:
        if (status != 'RESOLVED') continue;
        message = supervisorMessage;
        kind = NotificationKind.signOff;
        state = '$status|$assignment';
        time = updatedAt;
        needsAction = true;
    }

    items.add(
      AppNotification(
        ticketId: ticket.id,
        title: (data['title'] ?? '').toString(),
        message: message,
        kind: kind,
        state: state,
        needsAction: needsAction,
        time: time,
        quietIfOlder: quietIfOlder,
      ),
    );
  }

  final never = DateTime.fromMillisecondsSinceEpoch(0);
  items.sort((a, b) => (b.time ?? never).compareTo(a.time ?? never));
  return items;
}

DateTime? _time(Object? value) => value is Timestamp ? value.toDate() : null;

/// How many items the list shows, besides older unread ones.
const notificationListLimit = 20;

/// The items of the list: the newest [notificationListLimit], plus any older
/// unread ones, so the list always matches the badge.
List<AppNotification> listedNotifications(
  List<AppNotification> items,
  Set<String> read,
) => [
  for (var i = 0; i < items.length; i++)
    if (i < notificationListLimit || !read.contains(items[i].readKey)) items[i],
];

/// Whether [time] belongs under "Today". A missing date does not.
bool isToday(DateTime? time, DateTime now) =>
    time != null && !time.isBefore(DateTime(now.year, now.month, now.day));

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// The date of an "Earlier" item: "Yesterday" or "24 Dec", with the year when
/// it is not this year. Null without a date.
String? earlierDateText(DateTime? time, DateTime now) {
  if (time == null) return null;
  final yesterday = DateTime(now.year, now.month, now.day - 1);
  if (DateTime(time.year, time.month, time.day) == yesterday) {
    return 'Yesterday';
  }
  final text = '${time.day} ${_months[time.month - 1]}';
  return time.year == now.year ? text : '$text ${time.year}';
}

int unreadCount(Iterable<AppNotification> items, Set<String> read) =>
    items.where((n) => !read.contains(n.readKey)).length;

/// The number on the badge.
String badgeText(int unread) => unread > 9 ? '9+' : '$unread';
