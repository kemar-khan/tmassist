import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tmassist/core/theme/app_theme.dart';
import 'package:tmassist/features/customer/customer_home_screen.dart';
import 'package:tmassist/models/ticket.dart';
import 'package:tmassist/utils/active_ticket.dart';
import 'package:tmassist/utils/enums.dart';
import 'package:tmassist/widgets/progress_stepper.dart';

Ticket _ticket(String id, TicketStatus status, {int updatedDay = 1}) => Ticket(
  id: id,
  title: 'Title $id',
  description: '',
  status: status,
  createdBy: 'c1',
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, updatedDay),
);

void main() {
  group('chooseActiveTicket', () {
    test('NEW, Assigned and In Progress are active', () {
      for (final status in [
        TicketStatus.newTicket,
        TicketStatus.assigned,
        TicketStatus.inProgress,
      ]) {
        expect(chooseActiveTicket([_ticket('a', status)])?.id, 'a');
      }
    });

    test('Resolved, Closed and Cancelled are not', () {
      expect(
        chooseActiveTicket([
          _ticket('a', TicketStatus.resolved),
          _ticket('b', TicketStatus.closed),
          _ticket('c', TicketStatus.cancelled),
        ]),
        isNull,
      );
    });

    test('the most recently updated one wins, whatever its status', () {
      final older = _ticket('a', TicketStatus.inProgress, updatedDay: 2);
      final newer = _ticket('b', TicketStatus.newTicket, updatedDay: 3);
      final closed = _ticket('c', TicketStatus.closed, updatedDay: 9);
      expect(chooseActiveTicket([older, newer, closed])?.id, 'b');
      expect(chooseActiveTicket([newer, older, closed])?.id, 'b');
    });

    test('on equal update times the first in the list wins', () {
      expect(
        chooseActiveTicket([
          _ticket('a', TicketStatus.assigned),
          _ticket('b', TicketStatus.newTicket),
        ])?.id,
        'a',
      );
    });
  });

  group('the Home card', () {
    Object? opened;

    Future<void> pump(
      WidgetTester tester,
      Ticket? active, {
      Ticket? last,
      String? technicianName,
    }) async {
      opened = null;
      tester.view.physicalSize = const Size(400, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          onGenerateRoute: (settings) {
            opened = settings.arguments;
            return MaterialPageRoute(builder: (_) => const SizedBox());
          },
          home: Scaffold(
            body: CustomerHomeContent(
              title: 'Good morning',
              assignedCount: 0,
              inProgressCount: 0,
              resolvedCount: 0,
              activeTicket: active,
              activeTechnicianName: technicianName,
              lastTicket: last ?? active,
            ),
          ),
        ),
      );
    }

    testWidgets('a NEW ticket waits for a technician', (tester) async {
      final ticket = _ticket('t1', TicketStatus.newTicket);
      await pump(tester, ticket, technicianName: 'Old Name');

      expect(find.text('Active Ticket'), findsOneWidget);
      expect(find.text('New'), findsOneWidget);
      expect(find.text('Waiting for a technician'), findsOneWidget);
      expect(find.text('Old Name'), findsNothing);
      expect(find.text('Track'), findsOneWidget);
      // No step of the progress line is completed or current.
      expect(find.byType(HorizontalStatusStepper), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Ticket progress. Not started')),
        findsOneWidget,
      );
      // Shown once only.
      expect(find.text('Title t1'), findsOneWidget);
      expect(find.text('Last ticket'), findsNothing);
      expect(find.text('No active tickets'), findsNothing);
    });

    testWidgets('Track opens that ticket', (tester) async {
      await pump(tester, _ticket('t1', TicketStatus.newTicket));

      await tester.tap(find.text('Track'));
      await tester.pumpAndSettle();

      expect(opened, 't1');
    });

    testWidgets('an Assigned ticket still shows the technician', (
      tester,
    ) async {
      await pump(
        tester,
        _ticket('t1', TicketStatus.assigned),
        technicianName: 'Aina',
      );

      expect(find.text('Aina'), findsOneWidget);
      expect(find.text('Waiting for a technician'), findsNothing);
    });

    testWidgets('with nothing active it says so', (tester) async {
      await pump(tester, null, last: _ticket('t1', TicketStatus.closed));

      expect(find.text('No active tickets'), findsOneWidget);
      expect(find.text('Last ticket'), findsOneWidget);
    });
  });
}
