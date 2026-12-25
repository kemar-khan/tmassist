import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tmassist/core/theme/app_theme.dart';
import 'package:tmassist/features/supervisor/incoming_tickets_screen.dart';
import 'package:tmassist/utils/ticket_filter_request.dart';
import 'package:tmassist/utils/ticket_home_filter.dart';
import 'package:tmassist/utils/ticket_period.dart';

/// A ticket created [daysAgo] days ago (0 = now). 3000 days is older than any
/// week or month.
TabTicket ticket(
  String id, {
  String status = 'NEW',
  String category = 'Network',
  String area = 'Puchong',
  int daysAgo = 0,
}) => (
  id: id,
  data: {
    'title': 'Title $id',
    'description': 'Description of $id',
    'status': status,
    'category': category,
    'area': area,
    'createdAt': Timestamp.fromDate(
      DateTime.now().subtract(Duration(days: daysAgo)),
    ),
  },
);

const networkMonth = HomeTicketFilter(
  category: 'Network',
  period: TicketPeriod.month,
);

void main() {
  final tickets = [
    ticket('net-new'),
    ticket('net-resolved', status: 'RESOLVED'),
    ticket('net-cancelled', status: 'CANCELLED'),
    ticket('net-old', daysAgo: 3000),
    ticket('hw-new', category: 'Hardware', area: 'Klang'),
    ticket('odd-category', category: 'Billing', area: 'Bangi'),
    ticket('no-area', area: ''),
  ];

  // The app builds the tab at start with no request, and sends requests later
  // (the screen applies a request when it changes). The helper does the same:
  // the first pump of a test mounts the tab without a request.
  var mounted = false;
  setUp(() => mounted = false);

  /// Pumps the Tickets tab. Pumping again with other arguments updates the
  /// same screen, as the supervisor main screen does.
  Future<void> pumpTab(
    WidgetTester tester, {
    TicketFilterRequest? request,
    bool isActive = true,
    List<TabTicket>? data,
    Stream<List<TabTicket>>? stream,
  }) async {
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (!mounted && request != null) {
      await pumpTab(tester, data: data, stream: stream);
    }
    mounted = true;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        onGenerateRoute: (settings) => MaterialPageRoute(
          settings: settings,
          builder: (_) => Scaffold(
            body: Center(child: Text('Detail ${settings.arguments}')),
          ),
        ),
        home: IncomingTicketsScreen(
          filterRequest: request,
          isActive: isActive,
          ticketsStream: stream ?? Stream.value(data ?? tickets),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder title(String id) => find.text('Title $id');

  // The chip row scrolls sideways, so a chip may need scrolling into view.
  Future<void> tapChip(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, label));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, label));
    await tester.pumpAndSettle();
  }

  Finder bar() => find.textContaining('Showing:');

  bool chipSelected(WidgetTester tester, String label) => tester
      .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, label))
      .selected;

  TicketFilterRequest request(
    int id, {
    String status = 'All',
    HomeTicketFilter? home,
  }) => TicketFilterRequest(status: status, id: id, home: home);

  group('a Home filter', () {
    testWidgets('shows the filter and only the matching tickets', (
      tester,
    ) async {
      await pumpTab(tester, request: request(1, home: networkMonth));

      expect(find.text('Showing: Network · This month (3)'), findsOneWidget);
      expect(find.text('Clear'), findsOneWidget);
      // Network, this month, not cancelled.
      for (final id in ['net-new', 'net-resolved', 'no-area']) {
        expect(title(id), findsOneWidget, reason: id);
      }
      // Cancelled, too old, another category.
      for (final id in ['net-cancelled', 'net-old', 'hw-new', 'odd-category']) {
        expect(title(id), findsNothing, reason: id);
      }
      expect(chipSelected(tester, 'All'), isTrue);
    });

    testWidgets('the count is the number Home shows for the same filter', (
      tester,
    ) async {
      // What Home counts: not cancelled, in the period, in the category.
      final now = DateTime.now();
      int homeCount(HomeTicketFilter f) => tickets
          .where(
            (t) =>
                t.data['status'] != 'CANCELLED' &&
                f.matches(
                  category: t.data['category'],
                  area: t.data['area'],
                  createdAt: createdAtOf(t.data['createdAt']),
                  now: now,
                ),
          )
          .length;

      var requestId = 0;
      for (final filter in [
        networkMonth,
        const HomeTicketFilter(category: 'Other', period: TicketPeriod.month),
        const HomeTicketFilter(category: 'Network', period: TicketPeriod.all),
        const HomeTicketFilter(area: 'Puchong', period: TicketPeriod.week),
        const HomeTicketFilter(area: 'Other', period: TicketPeriod.month),
        const HomeTicketFilter(area: 'Klang', period: TicketPeriod.all),
      ]) {
        // A new id for each tap on Home, as the main screen sends.
        await pumpTab(tester, request: request(++requestId, home: filter));
        expect(
          find.text('Showing: ${filter.label} (${homeCount(filter)})'),
          findsOneWidget,
          reason: filter.label,
        );
        final cards = find.textContaining('Description of ');
        expect(cards, findsNWidgets(homeCount(filter)), reason: filter.label);
      }
    });

    testWidgets('an area filter: unknown and missing areas are Other', (
      tester,
    ) async {
      await pumpTab(
        tester,
        request: request(
          1,
          home: const HomeTicketFilter(area: 'Other', period: TicketPeriod.all),
        ),
      );
      expect(find.text('Showing: Other · All (2)'), findsOneWidget);
      expect(title('odd-category'), findsOneWidget); // area "Bangi"
      expect(title('no-area'), findsOneWidget);
      expect(title('net-new'), findsNothing);
    });

    testWidgets('under All, cancelled tickets are hidden; the chip shows them', (
      tester,
    ) async {
      await pumpTab(tester, request: request(1, home: networkMonth));
      expect(title('net-cancelled'), findsNothing);

      await tapChip(tester, 'Cancelled');
      expect(title('net-cancelled'), findsOneWidget);
      expect(title('net-new'), findsNothing);
      // Still inside the filter: this cancelled ticket is network, this month.
      expect(find.text('Showing: Network · This month (1)'), findsOneWidget);
    });

    testWidgets('Clear removes the filter and shows every ticket again', (
      tester,
    ) async {
      await pumpTab(tester, request: request(1, home: networkMonth));
      expect(bar(), findsOneWidget);

      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();

      expect(bar(), findsNothing);
      expect(find.text('Clear'), findsNothing);
      // Without a Home filter the tab is as it was: cancelled and old too.
      for (final id in ['net-new', 'net-cancelled', 'net-old', 'hw-new']) {
        expect(title(id), findsOneWidget, reason: id);
      }
    });

    testWidgets('no match: an empty state that names the filter', (
      tester,
    ) async {
      await pumpTab(
        tester,
        data: [ticket('only-hw', category: 'Hardware')],
        request: request(1, home: networkMonth),
      );
      expect(find.text('Showing: Network · This month (0)'), findsOneWidget);
      expect(
        find.text('No tickets match Network · This month.'),
        findsOneWidget,
      );
    });

    testWidgets('without a request the tab shows all tickets and no bar', (
      tester,
    ) async {
      await pumpTab(tester);
      expect(bar(), findsNothing);
      expect(title('net-cancelled'), findsOneWidget);
    });
  });

  group('a new request', () {
    testWidgets('selects All and clears the search box', (tester) async {
      await pumpTab(tester, request: request(1, status: 'NEW'));
      expect(chipSelected(tester, 'New'), isTrue);

      await tester.enterText(find.byType(TextField), 'net-new');
      await tester.pumpAndSettle();
      expect(title('hw-new'), findsNothing);

      // A tap on a Home card: status All, a Home filter, a new id.
      await pumpTab(tester, request: request(2, home: networkMonth));

      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '',
      );
      expect(chipSelected(tester, 'All'), isTrue);
      expect(chipSelected(tester, 'New'), isFalse);
      expect(find.text('Showing: Network · This month (3)'), findsOneWidget);
      expect(title('net-resolved'), findsOneWidget);
    });

    testWidgets('a request without a Home filter drops the old one', (
      tester,
    ) async {
      await pumpTab(tester, request: request(1, home: networkMonth));
      expect(bar(), findsOneWidget);

      // "New tickets" on Home: a status only.
      await pumpTab(tester, request: request(2, status: 'NEW'));
      expect(bar(), findsNothing);
      expect(chipSelected(tester, 'New'), isTrue);
    });

    testWidgets('a second Home tap replaces the first filter', (tester) async {
      await pumpTab(tester, request: request(1, home: networkMonth));
      await pumpTab(
        tester,
        request: request(
          2,
          home: const HomeTicketFilter(
            category: 'Hardware',
            period: TicketPeriod.all,
          ),
        ),
      );
      expect(find.text('Showing: Hardware · All (1)'), findsOneWidget);
      expect(title('hw-new'), findsOneWidget);
      expect(title('net-new'), findsNothing);
    });
  });

  group('the action rows on Home', () {
    // New tickets (NEW) and Awaiting sign-off (RESOLVED) count every such
    // ticket, whatever its category, area or age. Their lists must show them
    // all, so a Home filter and the search box have to go.
    final mixed = [
      ticket('new-net', status: 'NEW'),
      ticket('new-hw', status: 'NEW', category: 'Hardware', area: 'Klang'),
      ticket('new-old', status: 'NEW', daysAgo: 3000, area: 'Bangi'),
      ticket('new-cancelled', status: 'CANCELLED'),
      ticket('res-net', status: 'RESOLVED'),
      ticket('res-sw', status: 'RESOLVED', category: 'Software', daysAgo: 400),
      ticket('closed-net', status: 'CLOSED'),
    ];

    testWidgets(
      'New tickets: clears the filter and the search, shows them all',
      (tester) async {
        await pumpTab(tester, data: mixed);
        await pumpTab(
          tester,
          data: mixed,
          request: request(1, home: networkMonth),
        );
        await tester.enterText(find.byType(TextField), 'new-net');
        await tester.pumpAndSettle();
        expect(bar(), findsOneWidget);
        expect(title('new-hw'), findsNothing);

        // The "New tickets" row: status NEW, no Home filter, a new id.
        await pumpTab(
          tester,
          data: mixed,
          request: request(2, status: 'NEW'),
        );

        expect(bar(), findsNothing);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '',
        );
        expect(chipSelected(tester, 'New'), isTrue);
        // All three NEW tickets, whatever their category, area or age; the
        // cancelled one and the other statuses are not NEW.
        for (final id in ['new-net', 'new-hw', 'new-old']) {
          expect(title(id), findsOneWidget, reason: id);
        }
        for (final id in ['new-cancelled', 'res-net', 'closed-net']) {
          expect(title(id), findsNothing, reason: id);
        }
        expect(find.textContaining('Description of '), findsNWidgets(3));
      },
    );

    testWidgets('Awaiting sign-off: the same, for Resolved', (tester) async {
      await pumpTab(tester, data: mixed);
      await pumpTab(
        tester,
        data: mixed,
        request: request(
          1,
          home: const HomeTicketFilter(
            category: 'Hardware',
            period: TicketPeriod.week,
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pumpAndSettle();

      await pumpTab(
        tester,
        data: mixed,
        request: request(2, status: 'RESOLVED'),
      );

      expect(bar(), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '',
      );
      expect(chipSelected(tester, 'Resolved'), isTrue);
      expect(title('res-net'), findsOneWidget);
      expect(title('res-sw'), findsOneWidget); // another category, an old date
      expect(find.textContaining('Description of '), findsNWidgets(2));
    });

    testWidgets('the same row tapped twice applies again', (tester) async {
      await pumpTab(tester, data: mixed);
      await pumpTab(
        tester,
        data: mixed,
        request: request(1, status: 'NEW'),
      );
      await tester.enterText(find.byType(TextField), 'new-net');
      await tester.pumpAndSettle();
      expect(title('new-hw'), findsNothing);

      // Back on Home, the supervisor taps the same row again.
      await pumpTab(
        tester,
        data: mixed,
        request: request(2, status: 'NEW'),
      );
      expect(title('new-hw'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '',
      );
    });
  });

  group('a fresh start', () {
    testWidgets('the first tap on Home applies its filter', (tester) async {
      // The app builds the Tickets tab at start (in an IndexedStack), before
      // any tab is opened. Its first request is the first tap on Home.
      await pumpTab(tester);
      expect(bar(), findsNothing);
      expect(title('net-cancelled'), findsOneWidget);

      await pumpTab(tester, request: request(1, home: networkMonth));

      expect(find.text('Showing: Network · This month (3)'), findsOneWidget);
      expect(title('net-new'), findsOneWidget);
      expect(title('net-cancelled'), findsNothing);
      expect(title('hw-new'), findsNothing);
    });

    testWidgets('and so does the first tap on a status row', (tester) async {
      await pumpTab(tester);
      await pumpTab(tester, request: request(1, status: 'RESOLVED'));
      expect(chipSelected(tester, 'Resolved'), isTrue);
      expect(title('net-resolved'), findsOneWidget);
      expect(title('net-new'), findsNothing);
    });
  });

  group('the bottom navigation', () {
    testWidgets('opening Tickets drops the Home filter, not the status', (
      tester,
    ) async {
      final home = request(1, home: networkMonth);
      await pumpTab(tester, request: home);
      expect(bar(), findsOneWidget);

      // The supervisor picks a status chip, then leaves the tab ...
      await tapChip(tester, 'Resolved');
      await pumpTab(tester, request: home, isActive: false);
      expect(bar(), findsOneWidget); // not visible, but nothing changes yet

      // ... and opens Tickets again from the bottom navigation: the same
      // request, no new id.
      await pumpTab(tester, request: home, isActive: true);
      expect(bar(), findsNothing);
      expect(chipSelected(tester, 'Resolved'), isTrue);
      expect(title('net-resolved'), findsOneWidget);
      expect(title('hw-new'), findsNothing); // status Resolved, no filter
    });

    testWidgets('tapping Tickets while already on it changes nothing', (
      tester,
    ) async {
      final home = request(1, home: networkMonth);
      await pumpTab(tester, request: home);
      await pumpTab(tester, request: home, isActive: true);
      expect(find.text('Showing: Network · This month (3)'), findsOneWidget);
    });
  });

  group('opening a ticket', () {
    testWidgets('going back keeps the Home filter', (tester) async {
      await pumpTab(tester, request: request(1, home: networkMonth));
      expect(find.text('Showing: Network · This month (3)'), findsOneWidget);

      await tester.tap(title('net-new'));
      await tester.pumpAndSettle();
      expect(find.text('Detail net-new'), findsOneWidget);

      Navigator.of(tester.element(find.text('Detail net-new'))).pop();
      await tester.pumpAndSettle();

      expect(find.text('Showing: Network · This month (3)'), findsOneWidget);
      expect(title('net-new'), findsOneWidget);
      expect(title('hw-new'), findsNothing);
      expect(chipSelected(tester, 'All'), isTrue);
    });
  });
}
