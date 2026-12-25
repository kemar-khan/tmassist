import 'package:flutter_test/flutter_test.dart';
import 'package:tmassist/utils/ticket_home_filter.dart';
import 'package:tmassist/utils/ticket_period.dart';

void main() {
  final now = DateTime(2026, 12, 23, 15, 30); // a Wednesday

  group('category', () {
    test('Network, Hardware and Software; anything else is Other', () {
      expect(categoryOfTicket('Network'), 'Network');
      expect(categoryOfTicket('Hardware'), 'Hardware');
      expect(categoryOfTicket('Software'), 'Software');
      expect(categoryOfTicket('Other'), 'Other');
      expect(categoryOfTicket('Billing'), 'Other');
      expect(categoryOfTicket(''), 'Other');
      expect(categoryOfTicket(null), 'Other');
      // The saved spelling is exact.
      expect(categoryOfTicket('network'), 'Other');
    });

    test('the four cards, in order', () {
      expect(homeCategories, ['Network', 'Hardware', 'Software', 'Other']);
    });
  });

  group('area', () {
    test('a known area in any case is the canonical spelling', () {
      expect(areaOfTicketForHome('Puchong'), 'Puchong');
      expect(areaOfTicketForHome('puchong'), 'Puchong');
      expect(areaOfTicketForHome('  KUALA LUMPUR '), 'Kuala Lumpur');
    });

    test('no area or an unknown area is Other', () {
      expect(areaOfTicketForHome(''), 'Other');
      expect(areaOfTicketForHome('   '), 'Other');
      expect(areaOfTicketForHome(null), 'Other');
      expect(areaOfTicketForHome('Bangi'), 'Other');
      expect(areaOfTicketForHome('Other'), 'Other');
    });
  });

  group('countByArea', () {
    List<String> names(List<MapEntry<String, int>> e) => [
      for (final x in e) x.key,
    ];

    test('highest first, equal counts in alphabetical order', () {
      final result = countByArea([
        'Puchong',
        'Klang',
        'Klang',
        'Shah Alam',
        'Puchong',
        'Kajang',
        'Kuala Lumpur',
        'Kuala Lumpur',
        'Kuala Lumpur',
      ]);
      expect(
        [for (final e in result) '${e.key} ${e.value}'],
        ['Kuala Lumpur 3', 'Klang 2', 'Puchong 2', 'Kajang 1', 'Shah Alam 1'],
      );
    });

    test('no area and unknown areas count as Other', () {
      final result = countByArea(['Bangi', '', null, 'Other', 'Puchong']);
      expect(
        [for (final e in result) '${e.key} ${e.value}'],
        ['Other 4', 'Puchong 1'],
      );
    });

    test('Other is sorted like any area, not always last', () {
      // Other and Klang tie on 2: alphabetical puts Klang first.
      expect(names(countByArea(['Klang', 'Klang', 'Bangi', null])), [
        'Klang',
        'Other',
      ]);
      // A bigger Other comes first.
      expect(names(countByArea(['Klang', 'Bangi', null, ''])), [
        'Other',
        'Klang',
      ]);
    });

    test(
      'areas without tickets are not listed, and an empty list is empty',
      () {
        final result = countByArea(['Puchong']);
        expect(names(result), ['Puchong']);
        expect(result.every((e) => e.value > 0), isTrue);
        expect(countByArea(const []), isEmpty);
      },
    );

    test('different spellings of one area are one entry', () {
      final result = countByArea(['puchong', 'Puchong', ' PUCHONG ']);
      expect(result, hasLength(1));
      expect(result.single.key, 'Puchong');
      expect(result.single.value, 3);
    });
  });

  group('HomeTicketFilter', () {
    bool matches(
      HomeTicketFilter f, {
      Object? category = 'Network',
      Object? area = 'Puchong',
      DateTime? createdAt,
    }) => f.matches(
      category: category,
      area: area,
      createdAt: createdAt ?? now,
      now: now,
    );

    test('a category filter keeps that category in the period', () {
      const f = HomeTicketFilter(
        category: 'Network',
        period: TicketPeriod.month,
      );
      expect(matches(f), isTrue);
      expect(matches(f, category: 'Hardware'), isFalse);
      expect(matches(f, createdAt: DateTime(2026, 11, 30, 23, 59)), isFalse);
      expect(matches(f, createdAt: DateTime(2026, 12, 1)), isTrue);
    });

    test('the Other category takes every other category', () {
      const f = HomeTicketFilter(category: 'Other', period: TicketPeriod.all);
      expect(matches(f, category: 'Billing'), isTrue);
      expect(matches(f, category: null), isTrue);
      expect(matches(f, category: 'Network'), isFalse);
    });

    test('an area filter keeps that area, spelling ignored', () {
      const f = HomeTicketFilter(area: 'Puchong', period: TicketPeriod.week);
      expect(matches(f), isTrue);
      expect(matches(f, area: 'puchong'), isTrue);
      expect(matches(f, area: 'Klang'), isFalse);
      expect(matches(f, createdAt: DateTime(2026, 12, 20, 23, 59)), isFalse);
      expect(matches(f, createdAt: DateTime(2026, 12, 21)), isTrue);
    });

    test('the Other area takes unknown and missing areas', () {
      const f = HomeTicketFilter(area: 'Other', period: TicketPeriod.all);
      expect(matches(f, area: 'Bangi'), isTrue);
      expect(matches(f, area: ''), isTrue);
      expect(matches(f, area: null), isTrue);
      expect(matches(f, area: 'Puchong'), isFalse);
    });

    test('the period All keeps old tickets and tickets without a date', () {
      const f = HomeTicketFilter(category: 'Network', period: TicketPeriod.all);
      expect(matches(f, createdAt: DateTime(2001)), isTrue);
      expect(
        f.matches(category: 'Network', area: '', createdAt: null, now: now),
        isTrue,
      );
    });

    test('the label, equality and the rule of one category or area', () {
      const a = HomeTicketFilter(
        category: 'Network',
        period: TicketPeriod.month,
      );
      expect(a.label, 'Network · This month');
      expect(
        const HomeTicketFilter(area: 'Puchong', period: TicketPeriod.all).label,
        'Puchong · All',
      );
      expect(
        a,
        const HomeTicketFilter(category: 'Network', period: TicketPeriod.month),
      );
      expect(
        a ==
            const HomeTicketFilter(
              category: 'Network',
              period: TicketPeriod.week,
            ),
        isFalse,
      );
    });
  });

  group('ticketCountText', () {
    test('"1 ticket" for one, "N tickets" otherwise', () {
      expect(ticketCountText(0), '0 tickets');
      expect(ticketCountText(1), '1 ticket');
      expect(ticketCountText(2), '2 tickets');
      expect(ticketCountText(120), '120 tickets');
    });
  });

  group('statusCountsInPeriod', () {
    ({Object? status, Object? createdAt}) t(String? status, DateTime? at) =>
        (status: status, createdAt: at);

    final tickets = [
      t('NEW', DateTime(2026, 12, 22)), // this week and month
      t('ASSIGNED', DateTime(2026, 12, 21)), // Monday 00:00: this week
      t('IN_PROGRESS', DateTime(2026, 12, 20, 23, 59)), // last week, this month
      t('RESOLVED', DateTime(2026, 12, 2)), // this month only
      t('CLOSED', DateTime(2026, 11, 30, 23, 59)), // last month
      t('CLOSED', DateTime(2025, 1, 1)),
      t('CANCELLED', DateTime(2026, 12, 22)), // never counted
      t('NEW', null), // no created date: only under All
    ];

    test('the week counts from Monday 00:00', () {
      final c = statusCountsInPeriod(tickets, TicketPeriod.week, now);
      expect([for (final s in overviewStatuses) c.of(s)], [1, 1, 0, 0, 0]);
      expect(c.total, 2);
    });

    test('the month counts from the 1st, grouped by current status', () {
      final c = statusCountsInPeriod(tickets, TicketPeriod.month, now);
      expect([for (final s in overviewStatuses) c.of(s)], [1, 1, 1, 1, 0]);
      expect(c.total, 4);
    });

    test('All counts every ticket but the cancelled one', () {
      final c = statusCountsInPeriod(tickets, TicketPeriod.all, now);
      expect([for (final s in overviewStatuses) c.of(s)], [2, 1, 1, 1, 2]);
      expect(c.total, 7);
      expect(c.of('CANCELLED'), 0);
    });

    test('an empty list and an empty period are all zero', () {
      final none = statusCountsInPeriod(const [], TicketPeriod.month, now);
      expect(none.total, 0);
      expect([for (final s in overviewStatuses) none.of(s)], [0, 0, 0, 0, 0]);
      final quiet = statusCountsInPeriod(
        [t('NEW', DateTime(2020))],
        TicketPeriod.week,
        now,
      );
      expect(quiet.total, 0);
    });

    test(
      'status spelling is ignored; an unknown status is in the total only',
      () {
        final c = statusCountsInPeriod(
          [
            t('new', DateTime(2026, 12, 22)),
            t('In_Progress', DateTime(2026, 12, 22)),
            t('DRAFT', DateTime(2026, 12, 22)),
            t(null, DateTime(2026, 12, 22)),
          ],
          TicketPeriod.week,
          now,
        );
        expect(c.of('NEW'), 1);
        expect(c.of('IN_PROGRESS'), 1);
        expect(c.total, 4);
      },
    );

    test('the rows add up to the total when every status is known', () {
      final c = statusCountsInPeriod(
        [for (final s in overviewStatuses) t(s, DateTime(2026, 12, 22))],
        TicketPeriod.week,
        now,
      );
      expect(overviewStatuses.fold<int>(0, (sum, s) => sum + c.of(s)), c.total);
    });
  });
}
