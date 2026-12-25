// lib/features/supervisor/technician_performance_screen.dart

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import '../../core/theme/app_tokens.dart';
import '../../utils/technician_performance.dart';
import '../../utils/ticket_home_filter.dart';
import '../../utils/ticket_period.dart';
import '../../widgets/app_text_field.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/stream_error.dart';
import 'home_category_area.dart';

class TechnicianPerformanceScreen extends StatefulWidget {
  /// The three data streams. Left null, they are the Firestore queries; they
  /// can be injected so the screen can be tested without Firebase.
  final Stream<QuerySnapshot>? usersStream;
  final Stream<QuerySnapshot>? ticketsStream;
  final Stream<QuerySnapshot>? reportsStream;

  const TechnicianPerformanceScreen({
    super.key,
    this.usersStream,
    this.ticketsStream,
    this.reportsStream,
  });

  @override
  State<TechnicianPerformanceScreen> createState() =>
      _TechnicianPerformanceScreenState();
}

class _TechnicianPerformanceScreenState
    extends State<TechnicianPerformanceScreen> {
  final TextEditingController _searchController = TextEditingController();

  // The search text lives here, not in setState: typing only rebuilds the
  // search field and the ranking list, never the data pipeline above them.
  final ValueNotifier<String> _searchQuery = ValueNotifier<String>("");

  // The period filter: it sets what every ticket figure on this screen counts.
  TicketPeriod _period = TicketPeriod.month;

  // The streams are created once. Creating them inside build() would make
  // every rebuild subscribe again and flash the loading spinner.
  late Stream<QuerySnapshot> _usersStream;
  late Stream<QuerySnapshot> _ticketsStream;
  late Stream<QuerySnapshot> _reportsStream;

  @override
  void initState() {
    super.initState();
    _createStreams();
  }

  // Also used by Retry, which needs fresh subscriptions after an error.
  void _createStreams() {
    _usersStream =
        widget.usersStream ??
        FirebaseFirestore.instance
            .collection('users')
            .where('role', isEqualTo: 'technician')
            .snapshots();
    _ticketsStream =
        widget.ticketsStream ??
        FirebaseFirestore.instance.collection('tickets').snapshots();
    _reportsStream =
        widget.reportsStream ??
        FirebaseFirestore.instance.collection('reports').snapshots();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchQuery.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Performance Overview"),
        automaticallyImplyLeading: false,
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: _usersStream,
        builder: (context, userSnapshot) {
          if (userSnapshot.hasError) {
            return _buildErrorState(userSnapshot.error);
          }
          // Only the first load shows the spinner; once data has arrived, a
          // rebuild keeps showing it.
          if (!userSnapshot.hasData &&
              userSnapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (!userSnapshot.hasData || userSnapshot.data!.docs.isEmpty) {
            return const EmptyState(
              icon: Icons.person_off_rounded,
              title: "No technicians found",
            );
          }

          return StreamBuilder<QuerySnapshot>(
            stream: _ticketsStream,
            builder: (context, ticketSnapshot) {
              if (ticketSnapshot.hasError) {
                return _buildErrorState(ticketSnapshot.error);
              }
              if (!ticketSnapshot.hasData &&
                  ticketSnapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }

              return StreamBuilder<QuerySnapshot>(
                stream: _reportsStream,
                builder: (context, reportSnapshot) {
                  if (!reportSnapshot.hasData &&
                      reportSnapshot.connectionState ==
                          ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }

                  final reportDocs = reportSnapshot.data?.docs ?? [];
                  // When each report was submitted, by ticket id. A report
                  // without a usable date is there, but has no date.
                  final reportDates = <String, DateTime?>{
                    for (final doc in reportDocs)
                      doc.id: createdAtOf(
                        (doc.data() as Map<String, dynamic>)['submittedAt'],
                      ),
                  };

                  final techDocs = userSnapshot.data!.docs;
                  final ticketDocs = ticketSnapshot.data?.docs ?? [];

                  final technicians = [
                    for (final tech in techDocs)
                      (
                        id: tech.id,
                        name:
                            ((tech.data()
                                        as Map<String, dynamic>)['fullName'] ??
                                    'Technician')
                                .toString(),
                        specialization:
                            ((tech.data()
                                        as Map<
                                          String,
                                          dynamic
                                        >)['specialization'] ??
                                    'Generalist')
                                .toString(),
                        coverageAreas: List<String>.from(
                          (tech.data()
                                  as Map<String, dynamic>)['coverageAreas'] ??
                              [],
                        ),
                      ),
                  ];
                  final tickets = [
                    for (final ticket in ticketDocs)
                      (
                        id: ticket.id,
                        technicianId:
                            (ticket.data()
                                as Map<String, dynamic>)['technicianId'],
                        status:
                            (ticket.data() as Map<String, dynamic>)['status'],
                      ),
                  ];

                  // Ranked: most resolved in the period first.
                  final stats = buildTechnicianStats(
                    technicians: technicians,
                    tickets: tickets,
                    reportDates: reportDates,
                    period: _period,
                    now: DateTime.now(),
                  );

                  return TechnicianPerformanceContent(
                    technicians: stats,
                    period: _period,
                    onPeriodChanged: (p) => setState(() => _period = p),
                    searchController: _searchController,
                    searchQuery: _searchQuery,
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildErrorState(Object? error) {
    return StreamError(error: error, onRetry: () => setState(_createStreams));
  }
}

/// The analytics page body. Separate from [TechnicianPerformanceScreen] so it
/// can be built without Firebase; the screen computes every value.
class TechnicianPerformanceContent extends StatelessWidget {
  /// All technicians, ranked by tickets resolved in [period] (see
  /// [buildTechnicianStats]). The first one is the Top Performer.
  final List<TechnicianStats> technicians;

  /// The period filter and the change of it. It sets every ticket figure.
  final TicketPeriod period;
  final ValueChanged<TicketPeriod> onPeriodChanged;

  /// The search text. Only the search field and the ranking list listen to
  /// it, so typing does not rebuild the rest of the page.
  final TextEditingController searchController;
  final ValueNotifier<String> searchQuery;

  const TechnicianPerformanceContent({
    super.key,
    required this.technicians,
    required this.period,
    required this.onPeriodChanged,
    required this.searchController,
    required this.searchQuery,
  });

  @override
  Widget build(BuildContext context) {
    final top = topPerformerOf(technicians);
    final resolvedTotal = totalResolved(technicians);

    return ListView(
      // The floating nav bar sits over the bottom of the screen. Inside a
      // Scaffold with extendBody, the body's bottom padding already includes
      // the bar and the device's safe area, so only a gap is added here.
      padding: EdgeInsets.fromLTRB(
        AppSpacing.s4,
        AppSpacing.s4,
        AppSpacing.s4,
        MediaQuery.paddingOf(context).bottom + AppSpacing.s4,
      ),
      children: [
        PeriodSegments(period: period, onChanged: onPeriodChanged),
        const SizedBox(height: AppSpacing.s4),
        // Both tiles take the height of the taller one.
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _SummaryTile(
                  icon: Icons.groups_outlined,
                  iconColor: AppColors.primary,
                  iconBackground: AppColors.primaryTint,
                  value: technicians.length,
                  label: 'Total Techs',
                ),
              ),
              const SizedBox(width: AppSpacing.s3),
              Expanded(
                child: _SummaryTile(
                  icon: Icons.check_circle_outline,
                  iconColor: AppColors.resolvedFg,
                  iconBackground: AppColors.resolvedBg,
                  value: resolvedTotal,
                  label: resolvedSummaryLabel(period),
                ),
              ),
            ],
          ),
        ),
        if (top == null) ...[
          // Nothing was resolved in the period: no Top Performer, chart or
          // rankings.
          const SizedBox(height: AppSpacing.s6),
          Text(
            'Technician performance',
            style: AppText.heading.copyWith(color: AppColors.ink),
          ),
          const SizedBox(height: AppSpacing.s3),
          _NoResolvedCard(period: period),
        ] else ...[
          const SizedBox(height: AppSpacing.s4),
          _TopPerformerCard(name: top.name, resolved: top.resolved),
          const SizedBox(height: AppSpacing.s6),
          _ResolvedChart(technicians: technicians, highlightId: top.id),
          const SizedBox(height: AppSpacing.s6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  "Technician Rankings",
                  style: AppText.heading.copyWith(color: AppColors.ink),
                ),
              ),
              Text(
                '${technicians.length} technicians',
                style: AppText.caption.copyWith(color: AppColors.inkMuted),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s3),
          ValueListenableBuilder<String>(
            valueListenable: searchQuery,
            builder: (context, query, _) => AppTextField(
              label: '',
              controller: searchController,
              hint: "Search technician by name...",
              prefixIcon: Icons.search_rounded,
              onChanged: (val) => searchQuery.value = val,
              suffix: query.isNotEmpty
                  ? IconButton(
                      constraints: const BoxConstraints(
                        minWidth: 44,
                        minHeight: 44,
                      ),
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.cancel_rounded),
                      onPressed: () {
                        searchController.clear();
                        searchQuery.value = "";
                      },
                    )
                  : null,
            ),
          ),
          const SizedBox(height: AppSpacing.s3),
          ValueListenableBuilder<String>(
            valueListenable: searchQuery,
            builder: (context, query, _) {
              final filtered = technicians.where((t) {
                return t.name.toLowerCase().contains(query.toLowerCase());
              }).toList();

              if (filtered.isEmpty) {
                return const EmptyState(
                  icon: Icons.search_off_rounded,
                  title: "No technicians matching your search",
                );
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < filtered.length; i++) ...[
                    if (i > 0) const SizedBox(height: AppSpacing.s3),
                    _RankingCard(
                      key: ValueKey(filtered[i].id),
                      tech: filtered[i],
                      // Rank in the full list, not in the filtered one.
                      rank: technicians.indexOf(filtered[i]) + 1,
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

/// Two-letter initials from a name (first letters of the first two words).
String _initials(String name) {
  final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  final letters = words.take(2).map((w) => w.substring(0, 1).toUpperCase());
  final result = letters.join();
  return result.isEmpty ? '?' : result;
}

BoxDecoration get _cardDecoration => BoxDecoration(
  color: AppColors.surfaceCard,
  borderRadius: AppRadius.brLg,
  boxShadow: AppShadows.card,
);

class _SummaryTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBackground;
  final int value;
  final String label;

  const _SummaryTile({
    required this.icon,
    required this.iconColor,
    required this.iconBackground,
    required this.value,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.s3),
      decoration: _cardDecoration,
      child: Row(
        children: [
          ExcludeSemantics(
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: iconBackground,
                borderRadius: AppRadius.brMd,
              ),
              child: Icon(icon, color: iconColor),
            ),
          ),
          const SizedBox(width: AppSpacing.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$value',
                  style: AppText.display.copyWith(color: AppColors.ink),
                ),
                Text(
                  label,
                  style: AppText.caption.copyWith(color: AppColors.inkMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TopPerformerCard extends StatelessWidget {
  final String name;
  final int resolved;

  const _TopPerformerCard({required this.name, required this.resolved});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.s4),
      decoration: BoxDecoration(
        color: AppColors.primary,
        borderRadius: AppRadius.brLg,
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: AppColors.surfaceCard,
              shape: BoxShape.circle,
            ),
            child: Text(
              _initials(name),
              style: AppText.heading.copyWith(color: AppColors.primary),
            ),
          ),
          const SizedBox(width: AppSpacing.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "TOP PERFORMER",
                  style: AppText.caption.copyWith(
                    color: AppColors.primaryTint,
                    letterSpacing: 1,
                  ),
                ),
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.title.copyWith(color: AppColors.onPrimary),
                ),
                Text(
                  '${ticketCountText(resolved)} resolved',
                  style: AppText.body.copyWith(color: AppColors.primaryTint),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.s2),
          const ExcludeSemantics(
            child: Icon(
              Icons.star_rounded,
              size: 32,
              color: AppColors.onPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

/// The one card shown when nothing was resolved in the period.
class _NoResolvedCard extends StatelessWidget {
  final TicketPeriod period;

  const _NoResolvedCard({required this.period});

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('no-resolved-card'),
      padding: const EdgeInsets.all(AppSpacing.s6),
      decoration: _cardDecoration,
      child: Center(
        child: Text(
          noResolvedText(period),
          textAlign: TextAlign.center,
          style: AppText.body.copyWith(color: AppColors.inkMuted),
        ),
      ),
    );
  }
}

/// Bar chart of resolved tickets per technician (fl_chart).
class _ResolvedChart extends StatelessWidget {
  final List<TechnicianStats> technicians;

  /// Id of the technician whose bar is highlighted (the Top performer), or
  /// null for no highlight.
  final Object? highlightId;

  const _ResolvedChart({required this.technicians, required this.highlightId});

  @override
  Widget build(BuildContext context) {
    if (technicians.isEmpty) return const SizedBox.shrink();

    final values = [for (final t in technicians) t.resolved];
    final maxValue = values.fold<int>(0, (m, v) => v > m ? v : m);
    // The Top performer's bar is the highlighted one; -1 when there is none
    // or that technician is not among the bars.
    final topIndex = highlightId == null
        ? -1
        : technicians.indexWhere((t) => t.id == highlightId);
    final firstNames = [for (final t in technicians) t.name.split(' ').first];

    final summary =
        'Tickets resolved per technician: ${[for (var i = 0; i < technicians.length; i++) '${firstNames[i]} ${values[i]}'].join(', ')}';

    final bars = [
      for (var i = 0; i < technicians.length; i++)
        BarChartGroupData(
          x: i,
          showingTooltipIndicators: const [0],
          barRods: [
            BarChartRodData(
              toY: values[i].toDouble(),
              color: i == topIndex ? AppColors.primary : AppColors.chartMuted,
              width: 18,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(AppRadius.sm),
              ),
            ),
          ],
        ),
    ];

    return Container(
      padding: const EdgeInsets.all(AppSpacing.s4),
      decoration: _cardDecoration,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  'Tickets per technician',
                  style: AppText.heading.copyWith(color: AppColors.ink),
                ),
              ),
              Text(
                'Resolved',
                style: AppText.caption.copyWith(color: AppColors.inkMuted),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s4),
          Semantics(
            label: summary,
            excludeSemantics: true,
            child: SizedBox(
              height: 180,
              child: BarChart(
                BarChartData(
                  maxY: maxValue == 0 ? 1 : maxValue * 1.25,
                  barGroups: bars,
                  gridData: const FlGridData(show: false),
                  borderData: FlBorderData(
                    show: true,
                    border: const Border(
                      bottom: BorderSide(color: AppColors.border),
                    ),
                  ),
                  titlesData: FlTitlesData(
                    leftTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 32,
                        getTitlesWidget: (value, meta) {
                          final index = value.toInt();
                          if (index < 0 || index >= firstNames.length) {
                            return const SizedBox.shrink();
                          }
                          final isTop = index == topIndex;
                          return Padding(
                            padding: const EdgeInsets.only(top: AppSpacing.s2),
                            child: Text(
                              firstNames[index],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.caption.copyWith(
                                color: isTop
                                    ? AppColors.primary
                                    : AppColors.inkMuted,
                                fontWeight: isTop ? FontWeight.w700 : null,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  // Value labels above the bars: tooltips that are always
                  // shown, with no background.
                  barTouchData: BarTouchData(
                    enabled: false,
                    touchTooltipData: BarTouchTooltipData(
                      getTooltipColor: (_) => Colors.transparent,
                      tooltipPadding: EdgeInsets.zero,
                      tooltipMargin: AppSpacing.s1,
                      getTooltipItem: (group, groupIndex, rod, rodIndex) {
                        final isTop = group.x == topIndex;
                        return BarTooltipItem(
                          '${rod.toY.toInt()}',
                          AppText.caption.copyWith(
                            color: isTop
                                ? AppColors.primary
                                : AppColors.inkMuted,
                            fontWeight: isTop ? FontWeight.w700 : null,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RankingCard extends StatelessWidget {
  final TechnicianStats tech;
  final int rank;

  const _RankingCard({super.key, required this.tech, required this.rank});

  @override
  Widget build(BuildContext context) {
    final completion = tech.completionRate;
    final isFirst = rank == 1;
    final coverageAreas = tech.coverageAreas;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.s4),
      decoration: _cardDecoration,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isFirst
                      ? AppColors.accentStrong
                      : AppColors.primaryTint,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '$rank',
                  style: AppText.bodyStrong.copyWith(
                    color: isFirst ? AppColors.onPrimary : AppColors.primary,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tech.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.heading.copyWith(color: AppColors.ink),
                    ),
                    Text(
                      tech.specialization,
                      style: AppText.caption.copyWith(
                        color: AppColors.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s3),
          if (coverageAreas.isEmpty)
            Text(
              'No coverage areas set',
              style: AppText.caption.copyWith(color: AppColors.cancelledFg),
            )
          else
            Wrap(
              spacing: AppSpacing.s2,
              runSpacing: AppSpacing.s2,
              children: [for (final a in coverageAreas) _AreaChip(label: a)],
            ),
          const SizedBox(height: AppSpacing.s4),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Completion rate',
                  style: AppText.caption.copyWith(color: AppColors.inkMuted),
                ),
              ),
              Text(
                '${completion.toStringAsFixed(0)}%',
                style: AppText.bodyStrong.copyWith(color: AppColors.ink),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s2),
          Semantics(
            label: 'Completion rate ${completion.toStringAsFixed(0)} percent',
            excludeSemantics: true,
            child: ClipRRect(
              borderRadius: AppRadius.brPill,
              child: Container(
                height: 8,
                color: AppColors.border,
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: (completion / 100).clamp(0.0, 1.0),
                  child: Container(color: AppColors.primary),
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.s3),
          const Divider(height: 1, color: AppColors.border),
          const SizedBox(height: AppSpacing.s3),
          Row(
            children: [
              Expanded(
                child: _FooterStat(
                  count: tech.resolved,
                  label: tech.resolved == 1
                      ? 'ticket resolved'
                      : 'tickets resolved',
                ),
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: _FooterStat(
                    count: tech.reportsSubmitted,
                    label: tech.reportsSubmitted == 1
                        ? 'report submitted'
                        : 'reports submitted',
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AreaChip extends StatelessWidget {
  final String label;

  const _AreaChip({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.s3,
        vertical: AppSpacing.s1,
      ),
      decoration: BoxDecoration(
        color: AppColors.surfaceBg,
        borderRadius: AppRadius.brPill,
        border: Border.all(color: AppColors.border),
      ),
      child: Text(
        label,
        style: AppText.caption.copyWith(color: AppColors.inkMuted),
      ),
    );
  }
}

class _FooterStat extends StatelessWidget {
  final int count;
  final String label;

  const _FooterStat({required this.count, required this.label});

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$count',
            style: AppText.bodyStrong.copyWith(color: AppColors.ink),
          ),
          TextSpan(
            text: ' $label',
            style: AppText.caption.copyWith(color: AppColors.inkMuted),
          ),
        ],
      ),
    );
  }
}
