import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tmassist/core/services/notification_read_store.dart';
import 'package:tmassist/core/theme/app_tokens.dart';
import 'package:tmassist/features/notifications/notifications_screen.dart';
import 'package:tmassist/utils/notifications.dart';

final _now = DateTime(2026, 12, 31, 15);

AppNotification _item(
  String id, {
  DateTime? time,
  NotificationKind kind = NotificationKind.resolved,
  String? title,
}) => AppNotification(
  ticketId: id,
  title: title ?? 'Ticket $id',
  message: 'Message $id',
  kind: kind,
  state: 's',
  needsAction: false,
  time: time,
);

const _dot = ValueKey('notification-unread-dot');

void main() {
  Future<void> pump(
    WidgetTester tester,
    List<AppNotification> items, {
    Set<String> unread = const {},
    Size size = const Size(420, 2600),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'notifications_read_u': [
        for (final n in items)
          if (!unread.contains(n.ticketId)) n.readKey,
      ],
    });
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: NotificationsScreen(
          role: NotificationRole.customer,
          items: items,
          store: NotificationReadStore('u'),
          now: () => _now,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  group('dates', () {
    test('today, yesterday, a date, another year and none', () {
      expect(isToday(DateTime(2026, 12, 31), _now), isTrue);
      expect(isToday(DateTime(2026, 12, 30, 23, 59), _now), isFalse);
      expect(isToday(null, _now), isFalse);
      expect(earlierDateText(DateTime(2026, 12, 30, 1), _now), 'Yesterday');
      expect(earlierDateText(DateTime(2026, 12, 24), _now), '24 Dec');
      expect(earlierDateText(DateTime(2025, 12, 24), _now), '24 Dec 2025');
      expect(earlierDateText(null, _now), isNull);
    });
  });

  testWidgets('"Today" and "Earlier", dates only under "Earlier"', (
    tester,
  ) async {
    await pump(tester, [
      _item('a', time: DateTime(2026, 12, 31, 9)),
      _item('b', time: DateTime(2026, 12, 30, 9)),
      _item('c', time: DateTime(2026, 12, 24, 9)),
      _item('d'),
    ]);

    expect(top(tester, 'Today'), lessThan(top(tester, 'Message a')));
    expect(top(tester, 'Message a'), lessThan(top(tester, 'Earlier')));
    expect(top(tester, 'Earlier'), lessThan(top(tester, 'Message b')));
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('24 Dec'), findsOneWidget);
    expect(find.textContaining(':'), findsNothing);
    // No date on "today" or on an item without one.
    expect(find.text('31 Dec'), findsNothing);
    expect(top(tester, 'Message d'), greaterThan(top(tester, 'Message c')));
  });

  testWidgets('an empty group has no heading', (tester) async {
    await pump(tester, [_item('a', time: DateTime(2026, 12, 31))]);
    expect(find.text('Earlier'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, [_item('b', time: DateTime(2026, 12, 1))]);
    expect(find.text('Today'), findsNothing);
    expect(find.text('Earlier'), findsOneWidget);
  });

  testWidgets('"Mark all as read" is on the first heading, only if unread', (
    tester,
  ) async {
    final items = [
      _item('a', time: DateTime(2026, 12, 31)),
      _item('b', time: DateTime(2026, 12, 1)),
    ];
    await pump(tester, items, unread: {'b'});

    final button = find.text('Mark all as read');
    expect(button, findsOneWidget);
    expect(
      tester.getCenter(button).dy,
      closeTo(tester.getCenter(find.text('Today')).dy, 1),
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(button, findsNothing);
  });

  testWidgets('unread: blue card, bold, blue dot; read: white and plain', (
    tester,
  ) async {
    await pump(
      tester,
      [
        _item('u', time: _now, kind: NotificationKind.assigned),
        _item('r', time: _now, kind: NotificationKind.assigned),
      ],
      unread: {'u'},
    );

    Finder card(String id) => find.byKey(ValueKey('notification-$id'));
    Color cardColor(String id) => tester
        .widget<Material>(
          find.descendant(of: card(id), matching: find.byType(Material)),
        )
        .color!;
    Color circle(String id) {
      final box = tester.widget<Container>(
        find.descendant(
          of: card(id),
          matching: find.byKey(const ValueKey('notification-icon')),
        ),
      );
      return (box.decoration! as BoxDecoration).color!;
    }

    expect(cardColor('u'), AppColors.primaryTint);
    expect(cardColor('r'), AppColors.surfaceCard);
    // The Assigned circle would vanish on the blue card.
    expect(circle('u'), AppColors.surfaceCard);
    expect(circle('r'), AppColors.assignedBg);
    expect(
      tester.widget<Text>(find.text('Message u')).style!.fontWeight,
      AppText.bodyStrong.fontWeight,
    );
    expect(
      tester.widget<Text>(find.text('Message r')).style!.fontWeight,
      AppText.body.fontWeight,
    );
    expect(find.byKey(_dot), findsOneWidget);
    expect(tester.widget<Icon>(find.byKey(_dot)).color, AppColors.primary);
  });

  testWidgets('an icon for each kind, 42 dp round', (tester) async {
    await pump(tester, [
      for (final kind in NotificationKind.values)
        _item(kind.name, time: _now, kind: kind),
    ]);
    for (final icon in [
      Icons.person_outline_rounded,
      Icons.build_outlined,
      Icons.check_rounded,
      Icons.lock_outline_rounded,
      Icons.description_outlined,
    ]) {
      expect(find.byIcon(icon), findsOneWidget);
    }
    expect(
      tester.getSize(find.byKey(const ValueKey('notification-icon')).first),
      const Size(42, 42),
    );
  });

  testWidgets('the latest 20, plus older unread ones', (tester) async {
    final items = [
      for (var i = 0; i < 30; i++)
        _item('n$i', time: _now.subtract(Duration(days: i))),
    ];
    final shown = listedNotifications(items, {
      for (final n in items)
        if (n.ticketId != 'n27') n.readKey,
    });
    expect(shown.length, 21);
    expect(shown.last.ticketId, 'n27');

    await pump(tester, items, unread: {'n27'}, size: const Size(420, 6000));
    expect(find.text('Message n19'), findsOneWidget);
    expect(find.text('Message n20'), findsNothing);
    expect(find.text('Message n27'), findsOneWidget);
  });

  testWidgets('a long ticket title stays on one line', (tester) async {
    const long = 'Black router has no power after moving socket in the hall';
    await pump(tester, [_item('a', time: _now, title: long)]);
    final title = tester.widget<Text>(find.text(long));
    expect(title.maxLines, 1);
    expect(title.overflow, TextOverflow.ellipsis);
  });

  testWidgets('empty: a bell and "You\'re all caught up"', (tester) async {
    await pump(tester, const []);
    expect(find.text("You're all caught up"), findsOneWidget);
    expect(find.byIcon(Icons.notifications_none_rounded), findsOneWidget);
    expect(find.text('Mark all as read'), findsNothing);
  });

  testWidgets('small screen with large text: no overflow', (tester) async {
    await pump(
      tester,
      [
        _item('a', time: _now, title: 'A very long ticket title indeed'),
        _item('b', time: DateTime(2025, 1, 2)),
      ],
      unread: {'a', 'b'},
      size: const Size(320, 640),
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(ListView), const Offset(0, -1500));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, const [], size: const Size(320, 640), textScale: 2);
    expect(tester.takeException(), isNull);
  });
}
