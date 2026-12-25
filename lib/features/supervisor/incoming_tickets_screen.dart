import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../../core/theme/app_tokens.dart';
import '../../utils/cancelled_status.dart';
import '../../utils/ticket_filter_request.dart';
import '../../utils/ticket_home_filter.dart';
import '../../utils/ticket_period.dart';
import '../../widgets/app_text_field.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/filter_chip_row.dart';
import '../../widgets/ticket_card.dart';
import '../../widgets/stream_error.dart';

/// A ticket as the list needs it: its id and its saved fields.
typedef TabTicket = ({String id, Map<String, dynamic> data});

class IncomingTicketsScreen extends StatefulWidget {
  /// When this changes (a different [TicketFilterRequest.id]), the screen
  /// selects the requested status, clears the search text and takes the
  /// request's Home filter (or drops the old one when it has none).
  final TicketFilterRequest? filterRequest;

  /// Whether this tab is on screen. When it becomes visible again without a
  /// new request (the supervisor tapped Tickets in the bottom navigation), a
  /// Home filter from an earlier visit is dropped. Opening a ticket and coming
  /// back does not change it, so that keeps the filter.
  final bool isActive;

  /// The tickets, newest first. The app reads Firestore; tests pass their own.
  final Stream<List<TabTicket>>? ticketsStream;

  const IncomingTicketsScreen({
    super.key,
    this.filterRequest,
    this.isActive = true,
    this.ticketsStream,
  });

  @override
  State<IncomingTicketsScreen> createState() => _IncomingTicketsScreenState();
}

class _IncomingTicketsScreenState extends State<IncomingTicketsScreen> {
  // The stored values the filter works on, in the order the chips appear.
  static const List<String> _filterKeys = [
    'All',
    'NEW',
    'ASSIGNED',
    'IN_PROGRESS',
    'RESOLVED',
    'CLOSED',
    'CANCELLED',
  ];

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = "";
  String _selectedFilter = "All";

  // A category or area (within a period) chosen on the Home screen, or null.
  HomeTicketFilter? _home;

  // Bumped by every filter request, so the chip row scrolls the selected chip
  // into view even when the requested status is already selected.
  int _revealCount = 0;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(IncomingTicketsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final request = widget.filterRequest;
    final isNewRequest =
        request != null && request.id != oldWidget.filterRequest?.id;

    if (isNewRequest) {
      setState(() {
        _selectedFilter = request.status;
        _home = request.home;
        _searchController.clear();
        _searchQuery = "";
        _revealCount++;
      });
    } else if (widget.isActive && !oldWidget.isActive && _home != null) {
      // Opened from the bottom navigation: no filter from Home is kept. The
      // status chip stays as it was.
      setState(() => _home = null);
    }
  }

  Stream<List<TabTicket>> _firestoreTickets() {
    return FirebaseFirestore.instance
        .collection('tickets')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map(
          (snapshot) => [
            for (final doc in snapshot.docs) (id: doc.id, data: doc.data()),
          ],
        );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Incoming Tickets'),
        automaticallyImplyLeading: false,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.s4,
              AppSpacing.s4,
              AppSpacing.s4,
              0,
            ),
            child: AppTextField(
              label: '',
              controller: _searchController,
              onChanged: (val) => setState(() => _searchQuery = val),
              hint: "Search by ID or Title...",
              prefixIcon: Icons.search,
            ),
          ),
          const SizedBox(height: AppSpacing.s3),
          FilterChipRow(
            labels: [for (final key in _filterKeys) _formatStatusLabel(key)],
            selected: _formatStatusLabel(_selectedFilter),
            revealRequest: _revealCount,
            onSelected: (label) {
              final key = _filterKeys.firstWhere(
                (k) => _formatStatusLabel(k) == label,
              );
              setState(() => _selectedFilter = key);
            },
          ),
          Expanded(
            child: StreamBuilder<List<TabTicket>>(
              stream: widget.ticketsStream ?? _firestoreTickets(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }

                if (snapshot.hasError) {
                  // The stream is built inline, so a rebuild subscribes again.
                  return StreamError(
                    error: snapshot.error,
                    onRetry: () => setState(() {}),
                  );
                }

                final tickets = snapshot.data ?? const <TabTicket>[];
                final home = _home;
                final now = DateTime.now();

                final filteredTickets = tickets.where((ticket) {
                  final data = ticket.data;
                  final title = (data['title'] ?? '').toString().toLowerCase();
                  final id = ticket.id.toLowerCase();
                  final status = (data['status'] ?? '')
                      .toString()
                      .toUpperCase();
                  final query = _searchQuery.toLowerCase();

                  final matchesSearch =
                      title.contains(query) || id.contains(query);

                  // Home leaves cancelled tickets out of its numbers, so under
                  // "All" a Home filter does too. The Cancelled chip still
                  // shows them.
                  final matchesStatus = _selectedFilter == 'All'
                      ? home == null || !CancelledStatus.isCancelled(status)
                      : status == _selectedFilter;

                  final matchesHome =
                      home == null ||
                      home.matches(
                        category: data['category'],
                        area: data['area'],
                        createdAt: createdAtOf(data['createdAt']),
                        now: now,
                      );

                  return matchesSearch && matchesStatus && matchesHome;
                }).toList();

                final Widget list = filteredTickets.isEmpty
                    ? _buildEmptyState()
                    : ListView.separated(
                        // The floating nav bar sits over the bottom of the
                        // screen. Inside a Scaffold with extendBody, the body's
                        // bottom padding already includes the bar and the
                        // device's safe area, so only a gap is added here.
                        padding: EdgeInsets.fromLTRB(
                          AppSpacing.s4,
                          AppSpacing.s4,
                          AppSpacing.s4,
                          MediaQuery.paddingOf(context).bottom + AppSpacing.s4,
                        ),
                        itemCount: filteredTickets.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: AppSpacing.s3),
                        itemBuilder: (context, index) {
                          final ticket = filteredTickets[index];
                          return _buildIncomingTicketCard(
                            context,
                            ticket.id,
                            ticket.data,
                          );
                        },
                      );

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (home != null)
                      HomeFilterBar(
                        label: home.label,
                        count: filteredTickets.length,
                        onClear: () => setState(() => _home = null),
                      ),
                    Expanded(child: list),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildIncomingTicketCard(
    BuildContext context,
    String ticketId,
    Map<String, dynamic> data,
  ) {
    final title = (data['title'] ?? 'No Title').toString();
    final description = (data['description'] ?? '').toString();
    final status = (data['status'] ?? 'NEW').toString().toUpperCase();
    final createdAt = data['createdAt'];

    String formattedDate = '-';
    if (createdAt is Timestamp) {
      final date = createdAt.toDate();
      formattedDate = '${date.day}/${date.month}/${date.year}';
    }

    return TicketCard(
      id: ticketId,
      title: title,
      description: description,
      status: status,
      dateText: formattedDate,
      onTap: () {
        Navigator.pushNamed(context, '/supervisor/ticket', arguments: ticketId);
      },
      action: status == 'NEW'
          ? _AssignNowButton(
              onPressed: () {
                Navigator.pushNamed(
                  context,
                  '/supervisor/assign',
                  arguments: ticketId,
                );
              },
            )
          : null,
    );
  }

  String _formatStatusLabel(String value) {
    switch (value) {
      case 'NEW':
        return 'New';
      case 'ASSIGNED':
        return 'Assigned';
      case 'IN_PROGRESS':
        return 'In Progress';
      case 'RESOLVED':
        return 'Resolved';
      case 'CLOSED':
        return 'Closed';
      case 'CANCELLED':
        return CancelledStatus.label;
      case 'All':
        return 'All';
      default:
        return value;
    }
  }

  Widget _buildEmptyState() {
    final home = _home;
    if (home != null) {
      return EmptyState(
        icon: Icons.assignment_turned_in_outlined,
        title: 'No tickets found',
        subtitle: 'No tickets match ${home.label}.',
      );
    }

    String message;
    if (_selectedFilter == 'All') {
      message = "There are no tickets at the moment.";
    } else {
      message =
          "There are no ${_formatStatusLabel(_selectedFilter).toLowerCase()} tickets at the moment.";
    }

    return EmptyState(
      icon: Icons.assignment_turned_in_outlined,
      title: "All caught up!",
      subtitle: message,
    );
  }
}

/// Says which Home filter is on, how many tickets it shows, and clears it.
class HomeFilterBar extends StatelessWidget {
  /// For example "Network · This month".
  final String label;
  final int count;
  final VoidCallback onClear;

  const HomeFilterBar({
    super.key,
    required this.label,
    required this.count,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.s4,
        AppSpacing.s2,
        AppSpacing.s2,
        0,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Showing: $label ($count)',
              style: AppText.caption.copyWith(color: AppColors.inkMuted),
            ),
          ),
          TextButton(onPressed: onClear, child: const Text('Clear')),
        ],
      ),
    );
  }
}

/// Compact "Assign Now" pill for NEW tickets. The visible pill is small; the
/// tap area around it is 44dp high.
class _AssignNowButton extends StatelessWidget {
  final VoidCallback onPressed;

  const _AssignNowButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: 'Assign Now',
      child: SizedBox(
        height: 44,
        child: InkWell(
          borderRadius: AppRadius.brSm,
          onTap: onPressed,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.s3,
                vertical: AppSpacing.s1,
              ),
              decoration: BoxDecoration(
                color: AppColors.primaryTint,
                borderRadius: AppRadius.brSm,
              ),
              child: Text(
                'Assign Now',
                style: AppText.bodyStrong.copyWith(color: AppColors.primary),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
