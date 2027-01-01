import '../models/ticket.dart';
import 'enums.dart';

/// Whether a ticket is still open for the customer: waiting for a technician,
/// assigned or being worked on.
bool isActiveStatus(TicketStatus status) =>
    status == TicketStatus.newTicket ||
    status == TicketStatus.assigned ||
    status == TicketStatus.inProgress;

/// The active ticket shown on the customer Home card: the most recently updated
/// one. On equal update times the earlier one in [tickets] wins (the Home query
/// lists the newest created first). Null when none is active.
Ticket? chooseActiveTicket(List<Ticket> tickets) {
  Ticket? chosen;
  for (final ticket in tickets) {
    if (!isActiveStatus(ticket.status)) continue;
    if (chosen == null || ticket.updatedAt.isAfter(chosen.updatedAt)) {
      chosen = ticket;
    }
  }
  return chosen;
}
