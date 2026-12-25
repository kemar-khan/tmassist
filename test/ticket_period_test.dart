import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tmassist/utils/ticket_period.dart';

void main() {
  // Wednesday 23 December 2026, 15:30. Its week starts on Monday 21 December.
  final wednesday = DateTime(2026, 12, 23, 15, 30);

  group('period start', () {
    test('week: Monday 00:00, as the This week chart', () {
      expect(periodStart(TicketPeriod.week, wednesday), DateTime(2026, 12, 21));
      // On the Monday itself, and on the Sunday before the next Monday.
      expect(
        periodStart(TicketPeriod.week, DateTime(2026, 12, 21, 0, 0)),
        DateTime(2026, 12, 21),
      );
      expect(
        periodStart(TicketPeriod.week, DateTime(2026, 12, 27, 23, 59)),
        DateTime(2026, 12, 21),
      );
    });

    test('month: the 1st at 00:00', () {
      expect(periodStart(TicketPeriod.month, wednesday), DateTime(2026, 12, 1));
      expect(
        periodStart(TicketPeriod.month, DateTime(2026, 2, 28, 23, 59)),
        DateTime(2026, 2, 1),
      );
    });

    test('all has no start', () {
      expect(periodStart(TicketPeriod.all, wednesday), isNull);
    });
  });

  group('this week', () {
    bool inWeek(DateTime? d, [DateTime? now]) =>
        inPeriod(d, TicketPeriod.week, now ?? wednesday);

    test('Monday 00:00 is in, the second before it is out', () {
      expect(inWeek(DateTime(2026, 12, 21, 0, 0, 0)), isTrue);
      expect(inWeek(DateTime(2026, 12, 20, 23, 59, 59)), isFalse);
    });

    test('later days of the week are in', () {
      expect(inWeek(DateTime(2026, 12, 23, 9)), isTrue);
      expect(inWeek(DateTime(2026, 12, 27, 23, 59, 59)), isTrue);
    });

    test('the week of a new year starts in the old year', () {
      final newYear = DateTime(2027, 1, 1, 9); // a Friday
      expect(periodStart(TicketPeriod.week, newYear), DateTime(2026, 12, 28));
      expect(inWeek(DateTime(2026, 12, 28), newYear), isTrue);
      expect(inWeek(DateTime(2026, 12, 27, 23, 59), newYear), isFalse);
    });

    test('on a Monday morning only this Monday counts', () {
      final monday = DateTime(2026, 12, 21, 0, 5);
      expect(inWeek(DateTime(2026, 12, 21, 0, 0), monday), isTrue);
      expect(inWeek(DateTime(2026, 12, 20, 23, 0), monday), isFalse);
    });
  });

  group('this month', () {
    bool inMonth(DateTime? d, [DateTime? now]) =>
        inPeriod(d, TicketPeriod.month, now ?? wednesday);

    test('the 1st at 00:00 is in, the second before it is out', () {
      expect(inMonth(DateTime(2026, 12, 1, 0, 0, 0)), isTrue);
      expect(inMonth(DateTime(2026, 11, 30, 23, 59, 59)), isFalse);
    });

    test('the rest of the month is in', () {
      expect(inMonth(DateTime(2026, 12, 15)), isTrue);
      expect(inMonth(DateTime(2026, 12, 31, 23, 59, 59)), isTrue);
    });

    test('a new year starts a new month', () {
      final newYear = DateTime(2027, 1, 1, 9);
      expect(inMonth(DateTime(2027, 1, 1, 0, 0), newYear), isTrue);
      expect(inMonth(DateTime(2026, 12, 31, 23, 59), newYear), isFalse);
    });

    test('the month can start before the week does', () {
      // Monday 21 December is in the month; Wednesday 2 December is too, but
      // it is not in this week.
      final early = DateTime(2026, 12, 2, 10);
      expect(inMonth(early), isTrue);
      expect(inPeriod(early, TicketPeriod.week, wednesday), isFalse);
    });
  });

  group('all and missing dates', () {
    test('all counts every ticket, even one without a date', () {
      expect(inPeriod(DateTime(2001), TicketPeriod.all, wednesday), isTrue);
      expect(inPeriod(null, TicketPeriod.all, wednesday), isTrue);
    });

    test('a ticket without a created date is not in a week or month', () {
      expect(inPeriod(null, TicketPeriod.week, wednesday), isFalse);
      expect(inPeriod(null, TicketPeriod.month, wednesday), isFalse);
    });

    test('createdAtOf reads a timestamp or a date, otherwise null', () {
      final date = DateTime(2026, 12, 23, 9);
      expect(createdAtOf(Timestamp.fromDate(date)), date);
      expect(createdAtOf(date), date);
      expect(createdAtOf(null), isNull);
      expect(createdAtOf('2026-12-23'), isNull);
    });
  });

  test('labels and empty texts', () {
    expect(
      [for (final p in TicketPeriod.values) p.label],
      ['This week', 'This month', 'All'],
    );
    expect(TicketPeriod.week.emptyText, 'No tickets this week.');
    expect(TicketPeriod.month.emptyText, 'No tickets this month.');
    expect(TicketPeriod.all.emptyText, 'No tickets yet.');
  });
}
