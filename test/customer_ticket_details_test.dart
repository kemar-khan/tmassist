import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tmassist/core/theme/app_theme.dart';
import 'package:tmassist/features/customer/ticket_details_screen.dart';

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    theme: AppTheme.light,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  ),
);

void main() {
  testWidgets('a NEW ticket waits for a technician', (tester) async {
    var cancelled = false;
    await _pump(
      tester,
      TicketStatusCard(status: 'NEW', onCancel: () => cancelled = true),
    );

    expect(find.text('Waiting for a technician'), findsOneWidget);
    // The same three steps, none of them reached.
    for (final (i, step) in ['Assigned', 'In Progress', 'Resolved'].indexed) {
      expect(
        find.bySemanticsLabel('Step ${i + 1} of 3: $step, not reached'),
        findsOneWidget,
      );
    }

    await tester.tap(find.text('Cancel Ticket'));
    expect(cancelled, isTrue);
  });

  testWidgets('no other status shows the waiting line', (tester) async {
    for (final status in [
      'ASSIGNED',
      'IN_PROGRESS',
      'RESOLVED',
      'CLOSED',
      'CANCELLED',
    ]) {
      await _pump(tester, TicketStatusCard(status: status, onCancel: () {}));
      expect(
        find.text('Waiting for a technician'),
        findsNothing,
        reason: status,
      );
    }
  });

  testWidgets('Technician Info has no separate Assigned label', (tester) async {
    await _pump(
      tester,
      const TechnicianInfoView(name: 'Aina', specialization: 'Fibre'),
    );

    expect(find.text('Aina'), findsOneWidget);
    expect(find.text('Fibre'), findsOneWidget);
    expect(find.text('Assigned Technician'), findsOneWidget);
    expect(find.text('Assigned'), findsNothing);
  });
}
