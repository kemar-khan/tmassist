import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tmassist/core/theme/app_tokens.dart';
import 'package:tmassist/features/supervisor/technician_performance_screen.dart';
import 'package:tmassist/utils/technician_performance.dart';
import 'package:tmassist/utils/ticket_period.dart';

void main() {
  final now = DateTime(2026, 12, 23, 15, 30);
  final searchController = TextEditingController();
  final searchQuery = ValueNotifier<String>('');

  /// Technicians with [resolved] tickets each, resolved on [date], ranked as
  /// the screen ranks them.
  List<TechnicianStats> ranked(
    Map<String, int> resolved, {
    TicketPeriod period = TicketPeriod.week,
    DateTime? date,
    Map<String, int> open = const {},
  }) {
    final when = date ?? DateTime(2026, 12, 22);
    final tickets = <TicketFacts>[];
    final reports = <String, DateTime?>{};
    resolved.forEach((name, n) {
      for (var i = 0; i < n; i++) {
        tickets.add((id: '$name-$i', technicianId: name, status: 'RESOLVED'));
        reports['$name-$i'] = when;
      }
    });
    open.forEach((name, n) {
      for (var i = 0; i < n; i++) {
        tickets.add((
          id: '$name-open$i',
          technicianId: name,
          status: 'ASSIGNED',
        ));
      }
    });
    return buildTechnicianStats(
      technicians: [
        for (final name in {...resolved.keys, ...open.keys})
          (
            id: name,
            name: name,
            specialization: 'Network specialist',
            coverageAreas: const ['Puchong', 'Klang'],
          ),
      ],
      tickets: tickets,
      reportDates: reports,
      period: period,
      now: now,
    );
  }

  Future<void> pumpContent(
    WidgetTester tester,
    List<TechnicianStats> stats, {
    TicketPeriod period = TicketPeriod.month,
    ValueChanged<TicketPeriod>? onPeriod,
    double scale = 1,
  }) async {
    tester.view.physicalSize = const Size(390, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: TechnicianPerformanceContent(
            technicians: stats,
            period: period,
            onPeriodChanged: onPeriod ?? (_) {},
            searchController: searchController,
            searchQuery: searchQuery,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The rod colours of the chart, left to right.
  List<Color?> rodColors(WidgetTester tester) => [
    for (final g
        in tester.widget<BarChart>(find.byType(BarChart)).data.barGroups)
      g.barRods.single.color,
  ];

  double top(WidgetTester tester, Finder f) => tester.getTopLeft(f.first).dy;

  group('Top Performer, rank 1 and the highlighted bar', () {
    Future<void> expectSameTechnician(
      WidgetTester tester,
      List<TechnicianStats> stats,
      String name,
    ) async {
      await pumpContent(tester, stats);

      // The Top Performer card names them.
      final card = find.ancestor(
        of: find.text('TOP PERFORMER'),
        matching: find.byType(Container),
      );
      expect(
        find.descendant(of: card.first, matching: find.text(name)),
        findsOneWidget,
      );

      // Rank 1 is their ranking card, and only theirs is numbered 1.
      final rankingCard = find.byKey(ValueKey(name));
      expect(
        find.descendant(of: rankingCard, matching: find.text('1')),
        findsOneWidget,
      );
      // No other ranking card is numbered 1.
      for (final other in stats.skip(1)) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey(other.name)),
            matching: find.text('1'),
          ),
          findsNothing,
          reason: '${other.name} is not rank 1',
        );
      }

      // The highlighted bar is the first one, and only that one.
      final colors = rodColors(tester);
      expect(colors.first, AppColors.primary);
      expect(colors.skip(1).every((c) => c == AppColors.chartMuted), isTrue);
      // The bars follow the ranking, so the first bar is that technician's.
      expect(stats.first.name, name);
    }

    testWidgets('a clear winner', (tester) async {
      await expectSameTechnician(
        tester,
        ranked({'Ahmad': 35, 'Fahiim': 27, 'Danish': 22, 'Nizai': 18}),
        'Ahmad',
      );
    });

    testWidgets('a tie: the first name alphabetically', (tester) async {
      await expectSameTechnician(
        tester,
        ranked({'Zainal': 5, 'Danish': 5, 'Fahiim': 5}),
        'Danish',
      );
    });

    testWidgets('the winner of the period, not of all time', (tester) async {
      // Danish resolved a lot last year: this week only Ahmad counts.
      final stats = buildTechnicianStats(
        technicians: [
          (
            id: 'Danish',
            name: 'Danish',
            specialization: 'Software',
            coverageAreas: const <String>[],
          ),
          (
            id: 'Ahmad',
            name: 'Ahmad',
            specialization: 'Network',
            coverageAreas: const <String>[],
          ),
        ],
        tickets: [
          for (var i = 0; i < 9; i++)
            (id: 'd$i', technicianId: 'Danish', status: 'CLOSED'),
          (id: 'a1', technicianId: 'Ahmad', status: 'RESOLVED'),
        ],
        reportDates: {
          for (var i = 0; i < 9; i++) 'd$i': DateTime(2025, 3, 1),
          'a1': DateTime(2026, 12, 22),
        },
        period: TicketPeriod.week,
        now: now,
      );
      await expectSameTechnician(tester, stats, 'Ahmad');
    });
  });

  group('the numbers follow the period', () {
    testWidgets('the summary tile says which period and adds everyone up', (
      tester,
    ) async {
      for (final (period, label) in [
        (TicketPeriod.week, 'Resolved this week'),
        (TicketPeriod.month, 'Resolved this month'),
        (TicketPeriod.all, 'Total resolved'),
      ]) {
        await pumpContent(
          tester,
          ranked({'Ahmad': 3, 'Danish': 2}, period: period),
          period: period,
        );
        expect(find.text(label), findsOneWidget, reason: '$period');
        expect(find.text('5'), findsOneWidget);
        expect(find.text('Total Techs'), findsOneWidget);
        expect(find.text('2'), findsWidgets); // Total Techs
      }
    });

    testWidgets('the Top Performer card says "N tickets resolved"', (
      tester,
    ) async {
      await pumpContent(tester, ranked({'Ahmad': 35, 'Danish': 1}));
      expect(
        find.text('35 tickets resolved'),
        findsNWidgets(2),
      ); // card + ranking
      await pumpContent(tester, ranked({'Ahmad': 1}));
      expect(find.text('1 ticket resolved'), findsNWidgets(2));
    });

    testWidgets(
      'a ranking card: resolved, reports submitted, completion rate',
      (tester) async {
        await pumpContent(tester, ranked({'Ahmad': 3}, open: {'Ahmad': 1}));
        // The card's footer line, and the Top Performer card's line.
        expect(find.text('3 tickets resolved'), findsNWidgets(2));
        expect(find.text('3 reports submitted'), findsOneWidget);
        expect(find.text('Completion rate'), findsOneWidget);
        expect(find.text('75%'), findsOneWidget); // 3 of (3 + 1)
      },
    );

    testWidgets('the cards have no status chips any more', (tester) async {
      await pumpContent(tester, ranked({'Ahmad': 3}, open: {'Ahmad': 2}));
      for (final chip in ['Assigned', 'In Progress', 'Closed']) {
        expect(find.textContaining(chip), findsNothing, reason: chip);
      }
      // The areas stay.
      expect(find.text('Puchong'), findsOneWidget);
      expect(find.text('Klang'), findsOneWidget);
      expect(find.text('Network specialist'), findsOneWidget);
    });

    testWidgets('the order of the cards is the ranking', (tester) async {
      await pumpContent(
        tester,
        ranked({'Nizai': 18, 'Ahmad': 35, 'Danish': 22}),
      );
      final order = ['Ahmad', 'Danish', 'Nizai'];
      for (var i = 1; i < order.length; i++) {
        expect(
          top(tester, find.byKey(ValueKey(order[i]))),
          greaterThan(top(tester, find.byKey(ValueKey(order[i - 1])))),
        );
      }
    });
  });

  group('the period filter', () {
    testWidgets('is the first thing on the screen, with no helper sentence', (
      tester,
    ) async {
      await pumpContent(tester, ranked({'Ahmad': 2}));
      final filter = find.byKey(const ValueKey('period-segments'));
      expect(filter, findsOneWidget);
      expect(
        top(tester, filter),
        lessThan(top(tester, find.text('Total Techs'))),
      );
      expect(find.textContaining('Changes everything'), findsNothing);
    });

    testWidgets('the chosen period is filled, a tap changes it', (
      tester,
    ) async {
      final chosen = <TicketPeriod>[];
      await pumpContent(
        tester,
        ranked({'Ahmad': 2}),
        period: TicketPeriod.month,
        onPeriod: chosen.add,
      );
      expect(
        tester
            .widget<Material>(
              find
                  .ancestor(
                    of: find.text('This month'),
                    matching: find.byType(Material),
                  )
                  .first,
            )
            .color,
        AppColors.primary,
      );
      await tester.tap(find.text('This week'));
      expect(chosen, [TicketPeriod.week]);
    });
  });

  group('nothing resolved in the period', () {
    for (final (period, text) in [
      (TicketPeriod.week, 'No tickets were resolved this week.'),
      (TicketPeriod.month, 'No tickets were resolved this month.'),
      (TicketPeriod.all, 'No tickets have been resolved yet.'),
    ]) {
      testWidgets('$period: the summary, one card, nothing else', (
        tester,
      ) async {
        await pumpContent(
          tester,
          ranked({'Ahmad': 0, 'Danish': 0}, period: period),
          period: period,
        );

        // The summary cards and the filter stay.
        expect(find.byKey(const ValueKey('period-segments')), findsOneWidget);
        expect(find.text('Total Techs'), findsOneWidget);
        expect(find.text(resolvedSummaryLabel(period)), findsOneWidget);
        expect(find.text('0'), findsOneWidget);

        // "Technician performance" and the one card with the sentence.
        expect(find.text('Technician performance'), findsOneWidget);
        expect(find.text(text), findsOneWidget);
        expect(find.byKey(const ValueKey('no-resolved-card')), findsOneWidget);
        expect(
          top(tester, find.text('Technician performance')),
          greaterThan(top(tester, find.text('Total Techs'))),
        );

        // Hidden: Top Performer, the chart and the rankings (and their search).
        expect(find.text('TOP PERFORMER'), findsNothing);
        expect(find.text('Tickets per technician'), findsNothing);
        expect(find.byType(BarChart), findsNothing);
        expect(find.text('Technician Rankings'), findsNothing);
        expect(find.byType(TextField), findsNothing);
        expect(find.text('Completion rate'), findsNothing);
      });
    }

    testWidgets('no technicians at all is also the empty state', (
      tester,
    ) async {
      await pumpContent(tester, const []);
      expect(find.text('No tickets were resolved this month.'), findsOneWidget);
      expect(find.text('Technician Rankings'), findsNothing);
    });

    testWidgets('one resolved ticket is enough to show everything', (
      tester,
    ) async {
      await pumpContent(tester, ranked({'Ahmad': 1, 'Danish': 0}));
      expect(find.text('TOP PERFORMER'), findsOneWidget);
      expect(find.byType(BarChart), findsOneWidget);
      expect(find.text('Technician Rankings'), findsOneWidget);
      expect(find.byKey(const ValueKey('no-resolved-card')), findsNothing);
      // The technician with none resolved is listed, last.
      expect(find.byKey(const ValueKey('Danish')), findsOneWidget);
      expect(rodColors(tester).length, 2);
    });
  });

  testWidgets('large text: no overflow', (tester) async {
    await pumpContent(
      tester,
      ranked({'Ahmad': 35, 'Fahiim': 27, 'Danish': 22, 'Nizai': 18}),
      scale: 1.5,
    );
    expect(tester.takeException(), isNull);
    await pumpContent(tester, ranked({'Ahmad': 0}), scale: 1.5);
    expect(tester.takeException(), isNull);
  });
}
