import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/app_tokens.dart';
import '../../utils/cancelled_status.dart';
import '../../utils/pending_technicians.dart';
import '../../utils/ticket_home_filter.dart';
import '../../utils/ticket_period.dart';
import 'pending_technicians_screen.dart';
import '../../widgets/home_header.dart';
import '../../utils/notifications.dart';
import '../../widgets/notification_bell.dart';
import '../../widgets/ticket_stub_pattern.dart';
import 'home_category_area.dart';
import 'incoming_tickets_screen.dart';
import '../../widgets/stream_error.dart';

class SupervisorHomeScreen extends StatefulWidget {
  /// Called by "View All" to switch to the Tickets tab. When null (the screen
  /// is used outside the tab bar) it opens the Incoming Tickets screen instead.
  final VoidCallback? onViewAllTickets;

  /// Called with a Tickets tab status value ('All', 'NEW', 'RESOLVED', ...)
  /// to open the Tickets tab with that filter selected. When null, the rows
  /// fall back to [onViewAllTickets] (no filter).
  final ValueChanged<String>? onOpenTicketsWithStatus;

  /// Called when a category card or an area row is tapped, with the category
  /// or area and the selected period, to open the Tickets tab with that
  /// filter. When null, the Tickets list opens without a filter.
  final ValueChanged<HomeTicketFilter>? onOpenTicketsWithFilter;

  const SupervisorHomeScreen({
    super.key,
    this.onViewAllTickets,
    this.onOpenTicketsWithStatus,
    this.onOpenTicketsWithFilter,
  });

  @override
  State<SupervisorHomeScreen> createState() => _SupervisorHomeScreenState();
}

class _SupervisorHomeScreenState extends State<SupervisorHomeScreen> {
  // The period filter. It sets what Overview, Tickets by Category and Tickets
  // by Area count; the action rows at the top ignore it.
  TicketPeriod _period = TicketPeriod.month;

  // Technicians waiting for approval (role technician, approved false). Created
  // once; "rejected" is filtered in Dart by isPendingTechnician.
  late final Stream<QuerySnapshot> _pendingStream;

  @override
  void initState() {
    super.initState();
    _pendingStream = FirebaseFirestore.instance
        .collection('users')
        .where('role', isEqualTo: 'technician')
        .where('approved', isEqualTo: false)
        .snapshots();
  }

  void _openPendingTechnicians() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const PendingTechniciansScreen()),
    );
  }

  void _openTickets(String status) {
    final openWithStatus = widget.onOpenTicketsWithStatus;
    if (openWithStatus != null) {
      openWithStatus(status);
    } else {
      _goToTickets();
    }
  }

  void _openTicketsWithFilter(HomeTicketFilter filter) {
    final open = widget.onOpenTicketsWithFilter;
    if (open != null) {
      open(filter);
    } else {
      _goToTickets();
    }
  }

  void _goToTickets() {
    final goToTickets = widget.onViewAllTickets;
    if (goToTickets != null) {
      goToTickets();
    } else {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const IncomingTicketsScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final firebaseUser = FirebaseAuth.instance.currentUser;

    if (firebaseUser == null) {
      return const Scaffold(body: Center(child: Text('User not logged in')));
    }

    // Solid brand-blue status bar with light icons, so it reads as part of the
    // header. Only this tab changes the style; the others keep the theme's.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.statusBarOnPrimary,
      child: StreamBuilder<DocumentSnapshot>(
        stream: FirebaseFirestore.instance
            .collection('users')
            .doc(firebaseUser.uid)
            .snapshots(),
        builder: (context, userSnapshot) {
          final userData = userSnapshot.data?.data() as Map<String, dynamic>?;
          final supervisorName =
              (userData?['fullName'] ?? firebaseUser.email ?? 'Supervisor')
                  .toString();

          return StreamBuilder<QuerySnapshot>(
            stream: FirebaseFirestore.instance
                .collection('tickets')
                .orderBy('createdAt', descending: true)
                .snapshots(),
            builder: (context, ticketSnapshot) {
              if (ticketSnapshot.connectionState == ConnectionState.waiting) {
                return const Scaffold(
                  body: Center(child: CircularProgressIndicator()),
                );
              }

              if (ticketSnapshot.hasError) {
                // The streams are built inline, so a rebuild subscribes again.
                return Scaffold(
                  body: StreamError(
                    error: ticketSnapshot.error,
                    onRetry: () => setState(() {}),
                  ),
                );
              }

              // CANCELLED tickets are left out of every number on this screen
              // (they stay visible in the Tickets tab).
              final docs = (ticketSnapshot.data?.docs ?? []).where((doc) {
                final data = doc.data() as Map<String, dynamic>;
                return !CancelledStatus.isCancelled(data['status']);
              });

              final tickets = docs.map((doc) {
                final data = doc.data() as Map<String, dynamic>;
                return {
                  'id': doc.id,
                  'title': (data['title'] ?? '').toString(),
                  'status': (data['status'] ?? 'NEW').toString().toUpperCase(),
                  'technicianId': data['technicianId'],
                  'technicianName': (data['technicianName'] ?? '').toString(),
                  'createdAt': data['createdAt'],
                  'area': (data['area'] ?? '').toString(),
                  'category': (data['category'] ?? '').toString(),
                };
              }).toList();

              // The two action rows always show the current counts, whatever
              // the period filter says.
              final newTickets = tickets
                  .where((t) => t['status'] == 'NEW')
                  .length;
              final resolvedTickets = tickets
                  .where((t) => t['status'] == 'RESOLVED')
                  .length;

              // Overview, Tickets by Category and Tickets by Area count the
              // tickets created in the chosen period.
              final now = DateTime.now();
              final overview = statusCountsInPeriod(
                [
                  for (final t in tickets)
                    (status: t['status'], createdAt: t['createdAt']),
                ],
                _period,
                now,
              );
              final inPeriodTickets = [
                for (final t in tickets)
                  if (inPeriod(createdAtOf(t['createdAt']), _period, now)) t,
              ];
              final categoryTotals = {
                for (final c in homeCategories)
                  c: inPeriodTickets
                      .where((t) => categoryOfTicket(t['category']) == c)
                      .length,
              };
              final areaCounts = countByArea([
                for (final t in inPeriodTickets) t['area'],
              ]);

              return StreamBuilder<QuerySnapshot>(
                stream: _pendingStream,
                builder: (context, pendingSnapshot) {
                  // While loading, or if the read fails, the card shows 0
                  // rather than breaking the dashboard.
                  final pendingCount = (pendingSnapshot.data?.docs ?? [])
                      .where(
                        (d) => isPendingTechnician(
                          d.data() as Map<String, dynamic>,
                        ),
                      )
                      .length;

                  return Scaffold(
                    body: SupervisorHomeContent(
                      bell: NotificationBell(
                        role: NotificationRole.supervisor,
                        uid: firebaseUser.uid,
                        tickets: [
                          for (final doc
                              in ticketSnapshot.data?.docs ??
                                  const <QueryDocumentSnapshot>[])
                            (
                              id: doc.id,
                              data: doc.data() as Map<String, dynamic>,
                            ),
                        ],
                        settled:
                            (ticketSnapshot.data?.docs.isNotEmpty ?? false) ||
                            ticketSnapshot.data?.metadata.isFromCache == false,
                      ),
                      pendingTechnicians: pendingCount,
                      onOpenPendingTechnicians: _openPendingTechnicians,
                      supervisorName: supervisorName,
                      newTickets: newTickets,
                      resolvedTickets: resolvedTickets,
                      overview: overview,
                      period: _period,
                      onPeriodChanged: (p) => setState(() => _period = p),
                      categoryTotals: categoryTotals,
                      areaCounts: areaCounts,
                      onOpenNew: () => _openTickets('NEW'),
                      onOpenAwaitingSignOff: () => _openTickets('RESOLVED'),
                      onCategoryTap: (cat) => _openTicketsWithFilter(
                        HomeTicketFilter(category: cat, period: _period),
                      ),
                      onAreaTap: (area) => _openTicketsWithFilter(
                        HomeTicketFilter(area: area, period: _period),
                      ),
                    ),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}

/// The dashboard body. Separate from [SupervisorHomeScreen] so it can be built
/// without Firebase; the screen computes every value and passes it in.
class SupervisorHomeContent extends StatelessWidget {
  final String supervisorName;

  /// The two action rows: tickets waiting to be assigned and tickets waiting
  /// for sign-off. Current counts; the period filter does not change them.
  final int newTickets;
  final int resolvedTickets;

  /// The tickets created in [period], by status (the Overview rows).
  final StatusCounts overview;

  /// The period filter, and the change of it. It sets what Overview, Tickets
  /// by Category and Tickets by Area count.
  final TicketPeriod period;
  final ValueChanged<TicketPeriod> onPeriodChanged;

  /// Tickets created in [period] for each category, and for each area that has
  /// tickets (highest first).
  final Map<String, int> categoryTotals;
  final List<MapEntry<String, int>> areaCounts;

  final VoidCallback onOpenNew;
  final VoidCallback onOpenAwaitingSignOff;
  final ValueChanged<String> onCategoryTap;
  final ValueChanged<String> onAreaTap;

  /// Technician requests waiting for approval, and the tap on that card.
  final int pendingTechnicians;
  final VoidCallback onOpenPendingTechnicians;

  /// The notification bell of the header.
  final Widget? bell;

  const SupervisorHomeContent({
    super.key,
    this.bell,
    required this.pendingTechnicians,
    required this.onOpenPendingTechnicians,
    required this.supervisorName,
    required this.newTickets,
    required this.resolvedTickets,
    required this.overview,
    required this.period,
    required this.onPeriodChanged,
    required this.categoryTotals,
    required this.areaCounts,
    required this.onOpenNew,
    required this.onOpenAwaitingSignOff,
    required this.onCategoryTap,
    required this.onAreaTap,
  });

  static const _categoryIcons = {
    'Network': Icons.wifi_rounded,
    'Hardware': Icons.memory,
    'Software': Icons.desktop_windows_outlined,
    'Other': Icons.more_horiz_rounded,
  };

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      // The floating nav bar sits over the bottom of the screen. Inside a
      // Scaffold with extendBody, the body's bottom padding already includes
      // the bar and the device's safe area, so only a gap is added here.
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + AppSpacing.s4,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HomeHeader(
            title: 'Welcome back,',
            subtitle: '$supervisorName | Supervisor',
            bottomOverlap: AppSpacing.s8 * 2,
            background: const TicketStubPattern(),
            trailing: HeaderBellSlot(bell: bell),
            overlapChild: _AttentionCard(
              newCount: newTickets,
              resolvedCount: resolvedTickets,
              onOpenNew: onOpenNew,
              onOpenAwaitingSignOff: onOpenAwaitingSignOff,
              pendingCount: pendingTechnicians,
              onOpenPending: onOpenPendingTechnicians,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.s4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: AppSpacing.s6),
                PeriodSegments(period: period, onChanged: onPeriodChanged),
                const SizedBox(height: AppSpacing.s6),
                _buildOverview(),
                const SizedBox(height: AppSpacing.s6),
                _buildCategories(),
                const SizedBox(height: AppSpacing.s6),
                _buildAreas(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(String title, {String? trailing}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Expanded(
          child: Text(
            title,
            style: AppText.heading.copyWith(color: AppColors.ink),
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: AppSpacing.s2),
          Text(
            trailing,
            style: AppText.caption.copyWith(color: AppColors.inkMuted),
          ),
        ],
      ],
    );
  }

  BoxDecoration get _cardDecoration => BoxDecoration(
    color: AppColors.surfaceCard,
    borderRadius: AppRadius.brLg,
    boxShadow: AppShadows.card,
  );

  Widget _buildOverview() {
    final rows = [
      _OverviewData('New', overview.of('NEW'), AppColors.chartNew),
      _OverviewData(
        'Assigned',
        overview.of('ASSIGNED'),
        AppColors.chartAssigned,
      ),
      _OverviewData(
        'In Progress',
        overview.of('IN_PROGRESS'),
        AppColors.chartProgress,
      ),
      _OverviewData(
        'Resolved',
        overview.of('RESOLVED'),
        AppColors.chartResolved,
      ),
      _OverviewData('Closed', overview.of('CLOSED'), AppColors.chartClosed),
    ];
    final largest = rows.fold<int>(0, (m, r) => r.count > m ? r.count : m);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHeader('Overview', trailing: ticketCountText(overview.total)),
        const SizedBox(height: AppSpacing.s3),
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.s4,
            vertical: AppSpacing.s1,
          ),
          decoration: _cardDecoration,
          child: Column(
            children: [
              for (final row in rows) _OverviewRow(data: row, largest: largest),
            ],
          ),
        ),
      ],
    );
  }

  /// "Tickets by Area": the area card, with its heading.
  Widget _buildAreas() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Tickets by Area',
          style: AppText.heading.copyWith(color: AppColors.ink),
        ),
        const SizedBox(height: AppSpacing.s3),
        TicketsByAreaCard(
          entries: areaCounts,
          period: period,
          onTapArea: onAreaTap,
        ),
      ],
    );
  }

  Widget _buildCategories() {
    Widget tile(String cat) => Expanded(
      child: _CategoryTile(
        icon: _categoryIcons[cat] ?? Icons.more_horiz_rounded,
        name: cat,
        count: categoryTotals[cat] ?? 0,
        onTap: () => onCategoryTap(cat),
      ),
    );

    final rows = <Widget>[];
    for (var i = 0; i < homeCategories.length; i += 2) {
      if (i > 0) rows.add(const SizedBox(height: AppSpacing.s3));
      rows.add(
        Row(
          children: [
            tile(homeCategories[i]),
            const SizedBox(width: AppSpacing.s3),
            if (i + 1 < homeCategories.length)
              tile(homeCategories[i + 1])
            else
              const Spacer(),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Tickets by Category',
          style: AppText.heading.copyWith(color: AppColors.ink),
        ),
        Text(
          'Tap a category to see its tickets.',
          style: AppText.caption.copyWith(color: AppColors.inkMuted),
        ),
        const SizedBox(height: AppSpacing.s3),
        ...rows,
      ],
    );
  }
}

/// The card over the header: tickets waiting to be assigned and tickets
/// waiting for sign-off. Both rows open the ticket list.
class _AttentionCard extends StatelessWidget {
  final int newCount;
  final int resolvedCount;
  final VoidCallback onOpenNew;
  final VoidCallback onOpenAwaitingSignOff;
  final int pendingCount;
  final VoidCallback onOpenPending;

  const _AttentionCard({
    required this.newCount,
    required this.resolvedCount,
    required this.onOpenNew,
    required this.onOpenAwaitingSignOff,
    required this.pendingCount,
    required this.onOpenPending,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.s1),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.brLg,
        boxShadow: AppShadows.card,
      ),
      child: ClipRRect(
        borderRadius: AppRadius.brLg,
        child: Column(
          children: [
            _AttentionRow(
              count: newCount,
              title: 'New tickets',
              subtitle: 'Waiting to be assigned',
              fg: AppColors.newFg,
              bg: AppColors.newBg,
              onTap: onOpenNew,
            ),
            const Divider(
              height: 1,
              indent: AppSpacing.s4,
              endIndent: AppSpacing.s4,
              color: AppColors.border,
            ),
            _AttentionRow(
              count: resolvedCount,
              title: 'Awaiting sign-off',
              subtitle: 'Resolved, review and close',
              fg: AppColors.resolvedFg,
              bg: AppColors.resolvedBg,
              onTap: onOpenAwaitingSignOff,
            ),
            const Divider(
              height: 1,
              indent: AppSpacing.s4,
              endIndent: AppSpacing.s4,
              color: AppColors.border,
            ),
            _AttentionRow(
              count: pendingCount,
              title: 'Pending technicians',
              subtitle: pendingCount == 0
                  ? 'No requests waiting'
                  : 'Waiting for your approval',
              fg: pendingCount == 0 ? AppColors.closedFg : AppColors.assignedFg,
              bg: pendingCount == 0 ? AppColors.closedBg : AppColors.assignedBg,
              semanticsHint: 'open pending technicians',
              onTap: onOpenPending,
            ),
          ],
        ),
      ),
    );
  }
}

class _AttentionRow extends StatelessWidget {
  final int count;
  final String title;
  final String subtitle;
  final Color fg;
  final Color bg;
  final VoidCallback onTap;
  final String semanticsHint;

  const _AttentionRow({
    required this.count,
    required this.title,
    required this.subtitle,
    required this.fg,
    required this.bg,
    required this.onTap,
    this.semanticsHint = 'open ticket list',
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$title, $count, $semanticsHint',
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 80),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.s4,
                vertical: AppSpacing.s3,
              ),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    alignment: Alignment.center,
                    // Three or more digits are scaled down to keep clear of
                    // the edges.
                    padding: count >= 100
                        ? const EdgeInsets.symmetric(horizontal: AppSpacing.s2)
                        : null,
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: AppRadius.brMd,
                    ),
                    child: FittedBox(
                      child: Text(
                        '$count',
                        style: AppText.display.copyWith(color: fg),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.s3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: AppText.heading.copyWith(color: AppColors.ink),
                        ),
                        Text(
                          subtitle,
                          style: AppText.body.copyWith(
                            color: AppColors.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: AppColors.inkFaint),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OverviewData {
  final String label;
  final int count;
  final Color color;

  const _OverviewData(this.label, this.count, this.color);
}

/// Label, a bar sized against the largest count, and the count.
class _OverviewRow extends StatelessWidget {
  final _OverviewData data;
  final int largest;

  const _OverviewRow({required this.data, required this.largest});

  @override
  Widget build(BuildContext context) {
    final fraction = largest == 0 ? 0.0 : data.count / largest;

    return Semantics(
      label: '${data.label}, ${data.count}',
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Row(
          children: [
            SizedBox(
              width: 88,
              child: Text(
                data.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.body.copyWith(color: AppColors.inkMuted),
              ),
            ),
            const SizedBox(width: AppSpacing.s3),
            Expanded(
              child: ClipRRect(
                borderRadius: AppRadius.brPill,
                child: Container(
                  height: 8,
                  color: AppColors.border,
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: fraction,
                    child: Container(color: data.color),
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.s3),
            SizedBox(
              width: 28,
              child: Text(
                '${data.count}',
                textAlign: TextAlign.right,
                style: AppText.bodyStrong.copyWith(color: AppColors.ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A category and its count; tapping it opens the Tickets tab with that
/// category.
class _CategoryTile extends StatelessWidget {
  final IconData icon;
  final String name;
  final int count;
  final VoidCallback onTap;

  const _CategoryTile({
    required this.icon,
    required this.name,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$name, $count',
      excludeSemantics: true,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surfaceCard,
          borderRadius: AppRadius.brLg,
          border: Border.all(color: Colors.transparent, width: 2),
          boxShadow: AppShadows.card,
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: AppRadius.brLg,
          child: InkWell(
            borderRadius: AppRadius.brLg,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 60),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.s3,
                  vertical: AppSpacing.s2,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: const BoxDecoration(
                        color: AppColors.primaryTint,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, size: 20, color: AppColors.primary),
                    ),
                    const SizedBox(width: AppSpacing.s3),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$count',
                            style: AppText.title.copyWith(color: AppColors.ink),
                          ),
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.caption.copyWith(
                              color: AppColors.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
