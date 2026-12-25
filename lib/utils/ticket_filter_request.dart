import 'ticket_home_filter.dart';

/// Asks a tickets tab to select a status filter. [id] must change for every
/// new request, so asking for the same [status] again applies it again.
/// [status] is one of the chip values: 'All', 'NEW', 'ASSIGNED',
/// 'IN_PROGRESS', 'RESOLVED', 'CLOSED', 'CANCELLED'.
///
/// The supervisor Home can also send a [home] filter (a category or an area,
/// within a period). A request without one clears any earlier Home filter.
class TicketFilterRequest {
  final String status;
  final int id;
  final HomeTicketFilter? home;

  const TicketFilterRequest({
    required this.status,
    required this.id,
    this.home,
  });
}
