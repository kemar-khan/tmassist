import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tmassist/core/theme/app_tokens.dart';
import 'package:tmassist/features/supervisor/home_category_area.dart';
import 'package:tmassist/features/supervisor/supervisor_home_screen.dart';
import 'package:tmassist/utils/ticket_home_filter.dart';
import 'package:tmassist/utils/ticket_period.dart';

void main() {
  Future<void> pumpWide(
    WidgetTester tester,
    Widget child, {
    double width = 360,
    double height = 3200,
    double scale = 1,
  }) async {
    tester.view.physicalSize = Size(width, height);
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
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: child,
          ),
        ),
      ),
    );
  }

  group('PeriodSegments', () {
    Widget segments(TicketPeriod p, [ValueChanged<TicketPeriod>? on]) =>
        PeriodSegments(period: p, onChanged: on ?? (_) {});

    Color? fillOf(WidgetTester tester, String label) {
      final material = tester.widget<Material>(
        find
            .ancestor(of: find.text(label), matching: find.byType(Material))
            .first,
      );
      return material.color;
    }

    testWidgets('three segments; the selected one is filled', (tester) async {
      await pumpWide(tester, segments(TicketPeriod.month));
      for (final label in ['This week', 'This month', 'All']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(fillOf(tester, 'This month'), AppColors.primary);
      expect(fillOf(tester, 'This week'), Colors.transparent);
      expect(fillOf(tester, 'All'), Colors.transparent);
      expect(
        tester.widget<Text>(find.text('This month')).style!.color,
        AppColors.onPrimary,
      );
      expect(
        tester.widget<Text>(find.text('All')).style!.color,
        AppColors.inkMuted,
      );
    });

    testWidgets('tapping a segment reports that period', (tester) async {
      final chosen = <TicketPeriod>[];
      await pumpWide(
        tester,
        segments(TicketPeriod.month, chosen.add),
        width: 600,
      );
      await tester.tap(find.text('This week'));
      await tester.tap(find.text('All'));
      await tester.tap(find.text('This month'));
      expect(chosen, [TicketPeriod.week, TicketPeriod.all, TicketPeriod.month]);
    });

    testWidgets('each segment is as wide as its label', (tester) async {
      // Wide enough for the labels, whatever the font.
      await pumpWide(tester, segments(TicketPeriod.all), width: 600);
      double widthOf(String label) => tester
          .getSize(
            find
                .ancestor(of: find.text(label), matching: find.byType(Material))
                .first,
          )
          .width;
      expect(widthOf('This month'), greaterThan(widthOf('This week')));
      expect(widthOf('This week'), greaterThan(widthOf('All')));
      // All three together fill the white box.
      final box = tester.getSize(find.byKey(const ValueKey('period-segments')));
      final sum = widthOf('This week') + widthOf('This month') + widthOf('All');
      expect(sum, closeTo(box.width - 2 * (4 + 1), 1));
    });

    testWidgets('a segment is at least 44 px high', (tester) async {
      await pumpWide(tester, segments(TicketPeriod.week));
      for (final label in ['This week', 'This month', 'All']) {
        final material = find
            .ancestor(of: find.text(label), matching: find.byType(Material))
            .first;
        expect(tester.getSize(material).height, greaterThanOrEqualTo(44));
      }
    });

    for (final scale in [1.0, 1.5, 2.0, 3.0]) {
      testWidgets('labels stay on one line at text scale $scale', (
        tester,
      ) async {
        await pumpWide(
          tester,
          segments(TicketPeriod.month),
          width: 360,
          scale: scale,
        );
        expect(tester.takeException(), isNull);
        final oneLine = TextPainter(
          text: TextSpan(text: 'All', style: AppText.bodyStrong),
          textDirection: TextDirection.ltr,
          textScaler: TextScaler.linear(scale),
        )..layout();
        for (final label in ['This week', 'This month', 'All']) {
          final text = tester.widget<Text>(find.text(label));
          expect(text.maxLines, 1);
          expect(text.softWrap, isFalse);
          // One line of text, not two.
          expect(
            tester.getSize(find.text(label)).height,
            lessThan(oneLine.height * 1.5),
            reason: '$label at scale $scale',
          );
        }
        oneLine.dispose();
      });
    }

    testWidgets('when the labels do not fit, the box scrolls sideways', (
      tester,
    ) async {
      await pumpWide(tester, segments(TicketPeriod.all), width: 300, scale: 3);
      expect(tester.takeException(), isNull);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('period-segments')),
          matching: find.byType(SingleChildScrollView),
        ),
        findsOneWidget,
      );
    });
  });

  group('TicketsByAreaCard', () {
    List<MapEntry<String, int>> entries(int n) => [
      for (var i = 0; i < n; i++) MapEntry('Area ${i + 1}', 100 - i * 10),
    ];

    Widget card(
      List<MapEntry<String, int>> e, {
      TicketPeriod period = TicketPeriod.month,
      ValueChanged<String>? onTap,
    }) => TicketsByAreaCard(
      entries: e,
      period: period,
      onTapArea: onTap ?? (_) {},
    );

    int rows(WidgetTester tester) => find
        .byWidgetPredicate(
          (w) =>
              w.key is ValueKey &&
              '${(w.key as ValueKey).value}'.startsWith('area-bar-'),
        )
        .evaluate()
        .length;

    testWidgets('lists the areas in the order given, with their counts', (
      tester,
    ) async {
      await pumpWide(
        tester,
        card([
          const MapEntry('Kuala Lumpur', 31),
          const MapEntry('Petaling Jaya', 24),
          const MapEntry('Other', 1),
        ]),
      );
      expect(find.text('Kuala Lumpur'), findsOneWidget);
      expect(find.text('31'), findsOneWidget);
      expect(find.text('24'), findsOneWidget);
      final y = [
        for (final n in ['Kuala Lumpur', 'Petaling Jaya', 'Other'])
          tester.getTopLeft(find.text(n)).dy,
      ];
      expect(y[0], lessThan(y[1]));
      expect(y[1], lessThan(y[2]));
    });

    testWidgets('a bar is sized against the highest count', (tester) async {
      await pumpWide(
        tester,
        card([
          const MapEntry('Kuala Lumpur', 40),
          const MapEntry('Klang', 10),
          const MapEntry('Kajang', 1),
        ]),
      );
      double factor(String area) => tester
          .widget<FractionallySizedBox>(find.byKey(ValueKey('area-bar-$area')))
          .widthFactor!;
      expect(factor('Kuala Lumpur'), 1.0);
      expect(factor('Klang'), 0.25);
      expect(factor('Kajang'), closeTo(0.025, 1e-9));
    });

    testWidgets('shows the top 5, then all areas, then fewer again', (
      tester,
    ) async {
      await pumpWide(tester, card(entries(8)));

      expect(rows(tester), 5);
      expect(find.text('Area 5'), findsOneWidget);
      expect(find.text('Area 6'), findsNothing);
      expect(find.text('Show all areas'), findsOneWidget);
      expect(find.text('Show fewer areas'), findsNothing);

      await tester.tap(find.text('Show all areas'));
      await tester.pumpAndSettle();
      expect(rows(tester), 8);
      expect(find.text('Area 8'), findsOneWidget);
      expect(find.text('Show fewer areas'), findsOneWidget);
      expect(find.text('Show all areas'), findsNothing);

      await tester.tap(find.text('Show fewer areas'));
      await tester.pumpAndSettle();
      expect(rows(tester), 5);
      expect(find.text('Area 6'), findsNothing);
      expect(find.text('Show all areas'), findsOneWidget);
    });

    testWidgets('the button is inside the same card', (tester) async {
      await pumpWide(tester, card(entries(6)));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('areas-card')),
          matching: find.text('Show all areas'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('with 5 areas or fewer there is no button', (tester) async {
      for (final n in [1, 4, 5]) {
        await pumpWide(tester, card(entries(n)));
        expect(rows(tester), n);
        expect(find.text('Show all areas'), findsNothing);
        expect(find.text('Show fewer areas'), findsNothing);
      }
      // Six is the first number that needs it.
      await pumpWide(tester, card(entries(6)));
      expect(find.text('Show all areas'), findsOneWidget);
    });

    testWidgets('tapping a row reports its area', (tester) async {
      final tapped = <String>[];
      await pumpWide(
        tester,
        card([
          const MapEntry('Puchong', 3),
          const MapEntry('Other', 2),
        ], onTap: tapped.add),
      );
      await tester.tap(find.text('Puchong'));
      await tester.tap(find.text('Other'));
      expect(tapped, ['Puchong', 'Other']);
    });

    testWidgets('no tickets: the card says so for each period', (tester) async {
      for (final (period, text) in [
        (TicketPeriod.week, 'No tickets this week.'),
        (TicketPeriod.month, 'No tickets this month.'),
        (TicketPeriod.all, 'No tickets yet.'),
      ]) {
        await pumpWide(tester, card(const [], period: period));
        expect(find.text(text), findsOneWidget);
        expect(rows(tester), 0);
        expect(find.text('Show all areas'), findsNothing);
      }
    });

    testWidgets('a long area name wraps instead of being cut off', (
      tester,
    ) async {
      await pumpWide(
        tester,
        card([const MapEntry('Petaling Jaya', 24)]),
        scale: 2,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Petaling Jaya'), findsOneWidget);
    });
  });

  group('SupervisorHomeContent', () {
    const month = StatusCounts({
      'NEW': 3,
      'ASSIGNED': 5,
      'IN_PROGRESS': 0,
      'RESOLVED': 2,
      'CLOSED': 1,
    }, 11);

    SupervisorHomeContent content({
      TicketPeriod period = TicketPeriod.month,
      StatusCounts overview = month,
      int newTickets = 6,
      int resolvedTickets = 8,
      Map<String, int>? totals,
      List<MapEntry<String, int>> areas = const [],
      VoidCallback? onNew,
      VoidCallback? onAwaiting,
      ValueChanged<String>? onCategory,
      ValueChanged<String>? onArea,
      ValueChanged<TicketPeriod>? onPeriod,
    }) => SupervisorHomeContent(
      pendingTechnicians: 2,
      onOpenPendingTechnicians: () {},
      supervisorName: 'Nurul Huda',
      newTickets: newTickets,
      resolvedTickets: resolvedTickets,
      overview: overview,
      period: period,
      onPeriodChanged: onPeriod ?? (_) {},
      categoryTotals:
          totals ??
          const {'Network': 62, 'Hardware': 21, 'Software': 28, 'Other': 9},
      areaCounts: areas,
      onOpenNew: onNew ?? () {},
      onOpenAwaitingSignOff: onAwaiting ?? () {},
      onCategoryTap: onCategory ?? (_) {},
      onAreaTap: onArea ?? (_) {},
    );

    Future<void> pumpContent(WidgetTester tester, Widget c) async {
      tester.view.physicalSize = const Size(390, 4200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: c)));
    }

    double top(WidgetTester tester, Finder f) => tester.getTopLeft(f.first).dy;

    testWidgets('a number of 3 or more digits keeps clear of its box', (
      tester,
    ) async {
      await pumpContent(
        tester,
        content(newTickets: 163, resolvedTickets: 1630),
      );
      for (final number in ['163', '1630']) {
        final box = find
            .ancestor(of: find.text(number), matching: find.byType(Container))
            .first;
        final outer = tester.getRect(box);
        // getTopRight follows the scaling of the FittedBox.
        final left = tester.getTopLeft(find.text(number)).dx;
        final right = tester.getTopRight(find.text(number)).dx;
        expect(outer.size, const Size(52, 52), reason: number);
        expect(left - outer.left, greaterThanOrEqualTo(8 - 0.01));
        expect(outer.right - right, greaterThanOrEqualTo(8 - 0.01));
      }
    });

    testWidgets(
      'the order: header, action rows, filter, Overview, categories, areas',
      (tester) async {
        await pumpContent(
          tester,
          content(areas: const [MapEntry('Kuala Lumpur', 31)]),
        );

        final order = <Finder>[
          find.text('Welcome back,'),
          find.text('New tickets'),
          find.text('Pending technicians'),
          find.byKey(const ValueKey('period-segments')),
          find.text('Overview'),
          find.text('Tickets by Category'),
          find.text('Tap a category to see its tickets.'),
          find.text('Tickets by Area'),
          find.text('Kuala Lumpur'),
        ];
        for (var i = 1; i < order.length; i++) {
          expect(order[i], findsWidgets);
          expect(
            top(tester, order[i]),
            greaterThan(top(tester, order[i - 1])),
            reason: 'item $i should be below item ${i - 1}',
          );
        }
      },
    );

    testWidgets('no divider heading, no This week chart, no Recent Tickets', (
      tester,
    ) async {
      await pumpContent(tester, content());
      expect(find.text('Category and Area'), findsNothing);
      expect(find.text('Recent Tickets'), findsNothing);
      expect(find.text('View All'), findsNothing);
      // The chart is gone: its title, its note and its day names.
      expect(find.textContaining('tickets created'), findsNothing);
      for (final day in ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']) {
        expect(find.text(day), findsNothing, reason: day);
      }
      // "This week" is only the filter's segment now.
      expect(find.text('This week'), findsOneWidget);
    });

    testWidgets('Overview shows the period counts, and "N tickets"', (
      tester,
    ) async {
      await pumpContent(tester, content());
      expect(find.text('11 tickets'), findsOneWidget);
      expect(find.text('in total'), findsNothing);
      expect(find.textContaining('in total'), findsNothing);

      Finder row(String label) => find.ancestor(
        of: find.text(label),
        matching: find.byType(ConstrainedBox),
      );
      String countIn(String label) => tester
          .widgetList<Text>(
            find.descendant(of: row(label).first, matching: find.byType(Text)),
          )
          .map((t) => t.data)
          .whereType<String>()
          .where((t) => int.tryParse(t) != null)
          .single;
      expect(countIn('New'), '3');
      expect(countIn('Assigned'), '5');
      expect(countIn('In Progress'), '0');
      expect(countIn('Resolved'), '2');
      expect(countIn('Closed'), '1');
    });

    testWidgets('one ticket reads "1 ticket", none "0 tickets"', (
      tester,
    ) async {
      await pumpContent(
        tester,
        content(overview: const StatusCounts({'NEW': 1}, 1)),
      );
      expect(find.text('1 ticket'), findsOneWidget);
      expect(find.text('1 tickets'), findsNothing);

      await pumpContent(
        tester,
        content(
          period: TicketPeriod.week,
          overview: const StatusCounts({}, 0),
          totals: const {
            'Network': 0,
            'Hardware': 0,
            'Software': 0,
            'Other': 0,
          },
        ),
      );
      expect(find.text('0 tickets'), findsOneWidget);
      expect(find.text('No tickets this week.'), findsOneWidget);
    });

    testWidgets('the action rows keep their counts when the period changes', (
      tester,
    ) async {
      await pumpContent(tester, content());
      String actionCounts() => [
        for (final label in [
          'New tickets',
          'Awaiting sign-off',
          'Pending technicians',
        ])
          tester
              .widgetList<Text>(
                find.descendant(
                  of: find
                      .ancestor(
                        of: find.text(label),
                        matching: find.byType(Row),
                      )
                      .first,
                  matching: find.byType(Text),
                ),
              )
              .map((t) => t.data)
              .whereType<String>()
              .firstWhere((t) => int.tryParse(t) != null),
      ].join(',');
      expect(actionCounts(), '6,8,2');

      // A different period (other Overview numbers) leaves them alone.
      await pumpContent(
        tester,
        content(
          period: TicketPeriod.week,
          overview: const StatusCounts({'NEW': 1}, 1),
        ),
      );
      expect(actionCounts(), '6,8,2');
    });

    testWidgets('the action rows open their lists', (tester) async {
      var opened = <String>[];
      await pumpContent(
        tester,
        content(
          onNew: () => opened.add('new'),
          onAwaiting: () => opened.add('awaiting'),
        ),
      );
      await tester.tap(find.text('New tickets'));
      await tester.tap(find.text('Awaiting sign-off'));
      expect(opened, ['new', 'awaiting']);
    });

    testWidgets('the parts that were already there are still there', (
      tester,
    ) async {
      await pumpContent(tester, content());
      for (final text in [
        'Welcome back,',
        'New tickets',
        'Awaiting sign-off',
        'Pending technicians',
        'Overview',
        'Tickets by Category',
        'Tickets by Area',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
    });

    testWidgets('the selected period is filled and a segment changes it', (
      tester,
    ) async {
      final chosen = <TicketPeriod>[];
      await pumpContent(
        tester,
        content(period: TicketPeriod.week, onPeriod: chosen.add),
      );
      expect(
        tester
            .widget<Material>(
              find
                  .ancestor(
                    of: find.text('This week'),
                    matching: find.byType(Material),
                  )
                  .first,
            )
            .color,
        AppColors.primary,
      );
      await tester.tap(find.text('This month'));
      expect(chosen, [TicketPeriod.month]);
    });

    testWidgets('tapping a category or an area reports it', (tester) async {
      final categories = <String>[];
      final areas = <String>[];
      await pumpContent(
        tester,
        content(
          areas: const [MapEntry('Puchong', 3)],
          onCategory: categories.add,
          onArea: areas.add,
        ),
      );
      await tester.tap(find.text('Software'));
      await tester.tap(find.text('Other'));
      await tester.tap(find.text('Puchong'));
      expect(categories, ['Software', 'Other']);
      expect(areas, ['Puchong']);
    });

    testWidgets('an empty period: the cards show 0 and the area card says so', (
      tester,
    ) async {
      await pumpContent(
        tester,
        content(
          period: TicketPeriod.week,
          overview: const StatusCounts({}, 0),
          totals: const {
            'Network': 0,
            'Hardware': 0,
            'Software': 0,
            'Other': 0,
          },
        ),
      );
      // Four category cards and five Overview rows, all 0.
      expect(find.text('0'), findsNWidgets(9));
      expect(find.text('No tickets this week.'), findsOneWidget);
    });
  });
}
