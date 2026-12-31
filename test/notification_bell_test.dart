import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tmassist/features/customer/customer_home_screen.dart';
import 'package:tmassist/utils/notifications.dart';
import 'package:tmassist/widgets/home_header.dart';
import 'package:tmassist/widgets/notification_bell.dart';

NotificationTicket _ticket(int i, {String status = 'RESOLVED'}) => (
  id: 't$i',
  data: {
    'title': 'Ticket number $i',
    'status': status,
    'technicianId': 'u',
    'customerId': 'u',
    'assignedAt': Timestamp.fromDate(DateTime(2026, 12, i)),
    'updatedAt': Timestamp.fromDate(DateTime(2026, 12, i)),
  },
);

const _bell = ValueKey('notification-bell');
const _badge = ValueKey('notification-badge');
const _dot = ValueKey('notification-unread-dot');

void main() {
  // A saved, empty list: not the first use, so everything is unread.
  setUp(
    () => SharedPreferences.setMockInitialValues({
      'notifications_read_u': <String>[],
    }),
  );

  final opened = <String>[];

  Future<void> pump(
    WidgetTester tester,
    List<NotificationTicket> tickets, {
    NotificationRole role = NotificationRole.customer,
  }) async {
    opened.clear();
    await tester.pumpWidget(
      MaterialApp(
        onGenerateRoute: (settings) {
          if (settings.name == '/') return null;
          opened.add('${settings.name} ${settings.arguments}');
          return MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('ticket screen')),
          );
        },
        home: Scaffold(
          body: ColoredBox(
            color: Colors.blue,
            child: NotificationBell(
              role: role,
              uid: 'u',
              tickets: tickets,
              settled: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('no badge when there is nothing unread', (tester) async {
    await pump(tester, const []);
    expect(find.byKey(_badge), findsNothing);
    await tester.tap(find.byKey(_bell));
    await tester.pumpAndSettle();
    expect(find.text("You're all caught up"), findsOneWidget);
    expect(find.text('Mark all as read'), findsNothing);
  });

  testWidgets('the badge counts and stops at 9+', (tester) async {
    await pump(tester, [_ticket(1), _ticket(2)]);
    expect(find.text('2'), findsOneWidget);
    await pump(tester, [for (var i = 1; i <= 12; i++) _ticket(i)]);
    expect(find.text('9+'), findsOneWidget);
  });

  testWidgets('the list is newest first, with the title under each message', (
    tester,
  ) async {
    await pump(tester, [_ticket(1), _ticket(2)]);
    await tester.tap(find.byKey(_bell));
    await tester.pumpAndSettle();

    final message = find.text('Your ticket has been resolved');
    expect(message, findsNWidgets(2));
    expect(
      tester.getTopLeft(find.text('Ticket number 2')).dy,
      lessThan(tester.getTopLeft(find.text('Ticket number 1')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Ticket number 2')).dy,
      greaterThan(tester.getTopLeft(message.first).dy),
    );
  });

  for (final (role, status, route) in [
    (NotificationRole.customer, 'RESOLVED', '/customer/ticket_details'),
    (NotificationRole.technician, 'ASSIGNED', '/tech/ticket'),
    (NotificationRole.supervisor, 'RESOLVED', '/supervisor/ticket'),
  ]) {
    testWidgets('${role.name}: tapping opens the ticket and marks it read', (
      tester,
    ) async {
      await pump(tester, [
        _ticket(1, status: status),
        _ticket(2, status: status),
      ], role: role);
      await tester.tap(find.byKey(_bell));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ticket number 1'));
      await tester.pumpAndSettle();
      expect(opened, ['$route t1']);

      // Back to the list, then Home: one item is still unread.
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(find.byKey(_dot), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('1'), findsOneWidget);
    });
  }

  testWidgets('"Mark all as read" clears the dots and the badge', (
    tester,
  ) async {
    await pump(tester, [_ticket(1), _ticket(2)]);
    await tester.tap(find.byKey(_bell));
    await tester.pumpAndSettle();
    expect(find.byKey(_dot), findsNWidgets(2));
    await tester.tap(find.text('Mark all as read'));
    await tester.pumpAndSettle();
    expect(find.byKey(_dot), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(_badge), findsNothing);
  });

  testWidgets('a 44 dp circle, 48 dp to tap, the badge on its top right', (
    tester,
  ) async {
    await pump(tester, [for (var i = 1; i <= 12; i++) _ticket(i)]);

    final circle = find.byKey(const ValueKey('notification-circle'));
    expect(tester.getSize(circle), const Size(44, 44));
    expect(tester.getSize(find.byKey(_bell)), const Size(48, 48));
    final icon = find.byIcon(Icons.notifications_outlined);
    expect(tester.getSize(icon), const Size(24, 24));
    expect(tester.getCenter(icon), tester.getCenter(circle));

    final box = tester.widget<Container>(circle).decoration! as BoxDecoration;
    expect(box.color!.a, closeTo(0.18, 0.005));

    final badge = tester.getRect(find.byKey(_badge));
    final edge = tester.getRect(circle);
    expect(badge.top, lessThan(edge.top));
    expect(badge.right, greaterThan(edge.right));
    final text = tester.getRect(find.text('9+'));
    expect(badge.contains(text.topLeft), isTrue);
    expect(badge.contains(text.bottomRight - const Offset(0.1, 0.1)), isTrue);
  });

  testWidgets('the Home header fits on a small screen with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: const Scaffold(
          body: CustomerHomeFrame(title: 'Good morning', body: SizedBox()),
        ),
      ),
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: CustomerHomeContent(
            title: 'Good afternoon, Siti Nurhaliza',
            assignedCount: 1,
            inProgressCount: 0,
            resolvedCount: 2,
            bell: NotificationBell(
              role: NotificationRole.customer,
              uid: 'u',
              tickets: [_ticket(1)],
              settled: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final title = tester.getRect(find.text('Good afternoon, Siti Nurhaliza'));
    final bell = tester.getRect(find.byKey(_bell));
    expect(title.overlaps(bell), isFalse);

    final circle = tester.getRect(
      find.byKey(const ValueKey('notification-circle')),
    );
    // In line with the right edge of the cards (16 dp), with no picture.
    expect(circle.right, 320 - 16);
    expect(circle.center.dy, bell.center.dy);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('the header is as tall as it was with the 56 dp picture', (
    tester,
  ) async {
    Future<double> height(Widget trailing) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                HomeHeader(
                  title: 'Good morning',
                  subtitle: 'Customer Portal',
                  trailing: trailing,
                ),
              ],
            ),
          ),
        ),
      );
      return tester.getSize(find.byType(HomeHeader)).height;
    }

    final before = await height(const SizedBox.square(dimension: 56));
    expect(await height(const HeaderBellSlot()), before);
    expect(
      await height(const HeaderBellSlot(bell: SizedBox.square(dimension: 48))),
      before,
    );
  });
}
