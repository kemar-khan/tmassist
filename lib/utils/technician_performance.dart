import 'cancelled_status.dart';
import 'ticket_period.dart';

/// A technician's figures for one period on the supervisor Analytics screen.
class TechnicianStats {
  const TechnicianStats({
    required this.id,
    required this.name,
    required this.specialization,
    required this.coverageAreas,
    required this.resolved,
    required this.reportsSubmitted,
    required this.open,
  });

  final String id;
  final String name;
  final String specialization;
  final List<String> coverageAreas;

  /// Tickets resolved in the period (see [buildTechnicianStats]).
  final int resolved;

  /// Reports submitted in the period.
  final int reportsSubmitted;

  /// Tickets the technician has right now that are not finished: ASSIGNED or
  /// IN_PROGRESS. They have no resolved date, so they are part of every
  /// period's completion rate.
  final int open;

  /// Resolved in the period out of (resolved in the period + open now), in
  /// percent; 0 when both are 0. For the period All this is every resolved
  /// ticket out of all the technician's tickets that are not cancelled.
  double get completionRate {
    final total = resolved + open;
    return total == 0 ? 0 : resolved / total * 100;
  }
}

/// A technician's profile fields.
typedef TechnicianInfo = ({
  String id,
  String name,
  String specialization,
  List<String> coverageAreas,
});

/// A ticket as the figures need it.
typedef TicketFacts = ({String id, Object? technicianId, Object? status});

bool _isResolved(String status) => status == 'RESOLVED' || status == 'CLOSED';

/// The figures of every technician for [period], ranked.
///
/// - **Resolved**: the technician's tickets with status RESOLVED or CLOSED
///   (cancelled ones never count), dated by when their report was submitted
///   (`reportDates`, by ticket id). A ticket whose report has no date counts
///   only under [TicketPeriod.all].
/// - **Reports submitted**: the same tickets that have a report, with the
///   report submitted in the period (any report under [TicketPeriod.all]).
/// - **Ranking**: most resolved first; equal counts in alphabetical order of
///   the name (case ignored), then by id. So the first technician is always the
///   one with the most resolved tickets, and the first of those alphabetically
///   when they tie.
///
/// [reportDates] has an entry for every ticket that has a report; the value is
/// null when the report has no usable date.
List<TechnicianStats> buildTechnicianStats({
  required Iterable<TechnicianInfo> technicians,
  required Iterable<TicketFacts> tickets,
  required Map<String, DateTime?> reportDates,
  required TicketPeriod period,
  required DateTime now,
}) {
  final byTechnician = <String, List<TicketFacts>>{};
  for (final ticket in tickets) {
    final id = ticket.technicianId?.toString();
    if (id == null) continue;
    byTechnician.putIfAbsent(id, () => []).add(ticket);
  }

  final stats = <TechnicianStats>[];
  for (final tech in technicians) {
    var resolved = 0;
    var reports = 0;
    var open = 0;

    for (final ticket in byTechnician[tech.id] ?? const <TicketFacts>[]) {
      if (CancelledStatus.isCancelled(ticket.status)) continue;
      final status = (ticket.status ?? '').toString().toUpperCase();

      if (status == 'ASSIGNED' || status == 'IN_PROGRESS') {
        open++;
      } else if (_isResolved(status)) {
        final hasReport = reportDates.containsKey(ticket.id);
        final date = reportDates[ticket.id];
        if (inPeriod(date, period, now)) resolved++;
        if (hasReport && inPeriod(date, period, now)) reports++;
      }
    }

    stats.add(
      TechnicianStats(
        id: tech.id,
        name: tech.name,
        specialization: tech.specialization,
        coverageAreas: tech.coverageAreas,
        resolved: resolved,
        reportsSubmitted: reports,
        open: open,
      ),
    );
  }

  stats.sort((a, b) {
    final byResolved = b.resolved.compareTo(a.resolved);
    if (byResolved != 0) return byResolved;
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    return byName != 0 ? byName : a.id.compareTo(b.id);
  });
  return stats;
}

/// The Top Performer: the first of a ranked list, when it has resolved at least
/// one ticket. Rank 1, the Top Performer and the highlighted bar are always this
/// one technician. Null when nothing was resolved.
TechnicianStats? topPerformerOf(List<TechnicianStats> ranked) =>
    ranked.isNotEmpty && ranked.first.resolved > 0 ? ranked.first : null;

/// Every technician's resolved tickets added up.
int totalResolved(Iterable<TechnicianStats> stats) =>
    stats.fold(0, (sum, t) => sum + t.resolved);

/// The label of the summary tile.
String resolvedSummaryLabel(TicketPeriod period) => switch (period) {
  TicketPeriod.week => 'Resolved this week',
  TicketPeriod.month => 'Resolved this month',
  TicketPeriod.all => 'Total resolved',
};

/// What the card says when nothing was resolved in the period.
String noResolvedText(TicketPeriod period) => switch (period) {
  TicketPeriod.week => 'No tickets were resolved this week.',
  TicketPeriod.month => 'No tickets were resolved this month.',
  TicketPeriod.all => 'No tickets have been resolved yet.',
};
