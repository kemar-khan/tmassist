import 'cancelled_status.dart';
import 'canonical_area.dart';
import 'ticket_period.dart';

/// The four categories of the supervisor Home cards, in the order shown.
const homeCategories = ['Network', 'Hardware', 'Software', 'Other'];

/// The Home category of a ticket: Network, Hardware or Software, and anything
/// else (including no category) is Other.
String categoryOfTicket(Object? category) {
  final c = (category ?? '').toString();
  return const ['Network', 'Hardware', 'Software'].contains(c) ? c : 'Other';
}

/// The Home area of a ticket: its `area` in the canonical spelling of
/// [ServiceAreas] (case and spaces ignored), and Other when it has no area or
/// one that is not in the list. The address is not used.
String areaOfTicketForHome(Object? area) =>
    canonicalArea(area?.toString()) ?? 'Other';

/// The tickets per area: highest count first, equal counts in alphabetical
/// order. Areas with no tickets are not listed. [areas] are the saved `area`
/// values, one for each ticket.
List<MapEntry<String, int>> countByArea(Iterable<Object?> areas) {
  final counts = <String, int>{};
  for (final raw in areas) {
    final area = areaOfTicketForHome(raw);
    counts[area] = (counts[area] ?? 0) + 1;
  }
  return counts.entries.toList()..sort((a, b) {
    final byCount = b.value.compareTo(a.value);
    return byCount != 0 ? byCount : a.key.compareTo(b.key);
  });
}

/// The filter a tap on a Home category card or area row sends to the Tickets
/// tab: one category or one area, within a period. It selects the same
/// tickets the Home number counted.
class HomeTicketFilter {
  /// Exactly one of [category] and [area] is set.
  const HomeTicketFilter({this.category, this.area, required this.period})
    : assert((category == null) != (area == null));

  final String? category;
  final String? area;
  final TicketPeriod period;

  /// For example "Network · This month".
  String get label => '${category ?? area} · ${period.label}';

  /// Whether a ticket with these saved values is in the filter.
  bool matches({
    required Object? category,
    required Object? area,
    required DateTime? createdAt,
    required DateTime now,
  }) {
    if (!inPeriod(createdAt, period, now)) return false;
    final wantedCategory = this.category;
    if (wantedCategory != null) {
      return categoryOfTicket(category) == wantedCategory;
    }
    return areaOfTicketForHome(area) == this.area;
  }

  @override
  bool operator ==(Object other) =>
      other is HomeTicketFilter &&
      other.category == category &&
      other.area == area &&
      other.period == period;

  @override
  int get hashCode => Object.hash(category, area, period);
}

/// "1 ticket" for one, "N tickets" otherwise (also "0 tickets").
String ticketCountText(int count) => count == 1 ? '1 ticket' : '$count tickets';

/// The statuses of the Home Overview rows, in the order shown.
const overviewStatuses = [
  'NEW',
  'ASSIGNED',
  'IN_PROGRESS',
  'RESOLVED',
  'CLOSED',
];

/// How many tickets are in each status, and how many there are in all.
class StatusCounts {
  const StatusCounts(this.byStatus, this.total);

  /// The count for each status (upper case, for example `IN_PROGRESS`).
  final Map<String, int> byStatus;

  /// Every counted ticket, also one with a status that has no row.
  final int total;

  int of(String status) => byStatus[status] ?? 0;
}

/// The tickets created in [period], grouped by their current status. Cancelled
/// tickets are not counted, as everywhere on the Home screen.
StatusCounts statusCountsInPeriod(
  Iterable<({Object? status, Object? createdAt})> tickets,
  TicketPeriod period,
  DateTime now,
) {
  final counts = <String, int>{};
  var total = 0;
  for (final t in tickets) {
    if (CancelledStatus.isCancelled(t.status)) continue;
    if (!inPeriod(createdAtOf(t.createdAt), period, now)) continue;
    final status = (t.status ?? '').toString().toUpperCase();
    counts[status] = (counts[status] ?? 0) + 1;
    total++;
  }
  return StatusCounts(counts, total);
}
