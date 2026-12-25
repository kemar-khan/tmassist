import 'package:cloud_firestore/cloud_firestore.dart';

import 'week_utils.dart';

/// The period the supervisor Home counts tickets in (Overview, Tickets by
/// Category and Tickets by Area), by the date a ticket was created.
enum TicketPeriod {
  week('This week'),
  month('This month'),
  all('All');

  const TicketPeriod(this.label);

  final String label;

  /// What the empty "Tickets by Area" card says when the period has no tickets.
  String get emptyText => switch (this) {
    TicketPeriod.week => 'No tickets this week.',
    TicketPeriod.month => 'No tickets this month.',
    TicketPeriod.all => 'No tickets yet.',
  };
}

/// When the period starts, or null for [TicketPeriod.all].
///
/// - week: Monday 00:00 of the current week ([startOfCurrentWeek]);
/// - month: the 1st of the current month, 00:00.
///
/// A period has a start only: nothing is cut off at its end.
DateTime? periodStart(TicketPeriod period, DateTime now) => switch (period) {
  TicketPeriod.week => startOfCurrentWeek(now),
  TicketPeriod.month => DateTime(now.year, now.month),
  TicketPeriod.all => null,
};

/// Whether a ticket created at [createdAt] is in [period]. A ticket without a
/// created date (not yet written by the server) counts only in
/// [TicketPeriod.all].
bool inPeriod(DateTime? createdAt, TicketPeriod period, DateTime now) {
  final start = periodStart(period, now);
  if (start == null) return true;
  return createdAt != null && !createdAt.isBefore(start);
}

/// The created date from a ticket's saved `createdAt`, or null when it is
/// missing or not a date.
DateTime? createdAtOf(Object? raw) {
  if (raw is Timestamp) return raw.toDate();
  if (raw is DateTime) return raw;
  return null;
}
