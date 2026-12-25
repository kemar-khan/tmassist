import 'package:flutter_test/flutter_test.dart';
import 'package:tmassist/utils/technician_performance.dart';
import 'package:tmassist/utils/ticket_period.dart';

void main() {
  // Wednesday 23 December 2026, 15:30. The week started on Monday 21 December.
  final now = DateTime(2026, 12, 23, 15, 30);

  TechnicianInfo tech(String id, String name) => (
    id: id,
    name: name,
    specialization: 'Network specialist',
    coverageAreas: const ['Puchong'],
  );

  TicketFacts ticket(String id, String technician, String status) =>
      (id: id, technicianId: technician, status: status);

  /// The stats of one technician for [period].
  TechnicianStats statsOf(
    List<TicketFacts> tickets,
    Map<String, DateTime?> reports,
    TicketPeriod period, {
    String id = 't1',
  }) => buildTechnicianStats(
    technicians: [tech(id, 'Ahmad')],
    tickets: tickets,
    reportDates: reports,
    period: period,
    now: now,
  ).single;

  group('counting by the resolved (report) date', () {
    test('the week starts on Monday 00:00', () {
      final tickets = [
        ticket('on-monday', 't1', 'RESOLVED'),
        ticket('before', 't1', 'RESOLVED'),
        ticket('sunday-late', 't1', 'CLOSED'),
        ticket('today', 't1', 'CLOSED'),
      ];
      final reports = <String, DateTime?>{
        'on-monday': DateTime(2026, 12, 21, 0, 0, 0),
        'before': DateTime(2026, 12, 20, 23, 59, 59),
        'sunday-late': DateTime(2026, 12, 27, 23, 59, 59),
        'today': DateTime(2026, 12, 23, 9),
      };
      final s = statsOf(tickets, reports, TicketPeriod.week);
      // Monday 00:00 is in, the second before it is out; no end limit.
      expect(s.resolved, 3);
      expect(s.reportsSubmitted, 3);
    });

    test('the month starts on the 1st at 00:00', () {
      final tickets = [
        ticket('first', 't1', 'RESOLVED'),
        ticket('last-month', 't1', 'RESOLVED'),
        ticket('mid', 't1', 'CLOSED'),
      ];
      final reports = <String, DateTime?>{
        'first': DateTime(2026, 12, 1, 0, 0, 0),
        'last-month': DateTime(2026, 11, 30, 23, 59, 59),
        'mid': DateTime(2026, 12, 15),
      };
      final s = statsOf(tickets, reports, TicketPeriod.month);
      expect(s.resolved, 2);
      expect(s.reportsSubmitted, 2);
    });

    test('a new year: the week can start in December', () {
      final newYear = DateTime(2027, 1, 1, 9); // a Friday
      final s = buildTechnicianStats(
        technicians: [tech('t1', 'Ahmad')],
        tickets: [ticket('a', 't1', 'RESOLVED'), ticket('b', 't1', 'RESOLVED')],
        reportDates: {
          'a': DateTime(2026, 12, 28), // Monday of this week
          'b': DateTime(2026, 12, 27, 23, 59),
        },
        period: TicketPeriod.week,
        now: newYear,
      ).single;
      expect(s.resolved, 1);
    });

    test('only the report date counts, not when the ticket was created', () {
      // The ticket facts carry no created date at all: a ticket resolved this
      // week counts this week, however old it is.
      final s = statsOf(
        [ticket('old-ticket', 't1', 'RESOLVED')],
        {'old-ticket': DateTime(2026, 12, 22)},
        TicketPeriod.week,
      );
      expect(s.resolved, 1);
    });

    test('RESOLVED and CLOSED count; open and cancelled tickets do not', () {
      final tickets = [
        ticket('r', 't1', 'RESOLVED'),
        ticket('c', 't1', 'CLOSED'),
        ticket('a', 't1', 'ASSIGNED'),
        ticket('p', 't1', 'IN_PROGRESS'),
        ticket('x', 't1', 'CANCELLED'),
        ticket('n', 't1', 'NEW'),
      ];
      final day = DateTime(2026, 12, 22);
      final s = statsOf(tickets, {
        for (final t in tickets) t.id: day,
      }, TicketPeriod.week);
      expect(s.resolved, 2);
      expect(s.open, 2); // ASSIGNED and IN_PROGRESS
      expect(s.reportsSubmitted, 2); // not the cancelled one
    });

    test('the status spelling is ignored', () {
      final s = statsOf(
        [ticket('r', 't1', 'resolved'), ticket('c', 't1', 'Closed')],
        {'r': DateTime(2026, 12, 22), 'c': DateTime(2026, 12, 22)},
        TicketPeriod.week,
      );
      expect(s.resolved, 2);
    });

    test('another technician\'s tickets are not counted', () {
      final stats = buildTechnicianStats(
        technicians: [tech('t1', 'Ahmad'), tech('t2', 'Danish')],
        tickets: [
          ticket('a', 't1', 'RESOLVED'),
          ticket('b', 't2', 'RESOLVED'),
          ticket('c', 't2', 'RESOLVED'),
        ],
        reportDates: {
          'a': DateTime(2026, 12, 22),
          'b': DateTime(2026, 12, 22),
          'c': DateTime(2026, 12, 22),
        },
        period: TicketPeriod.week,
        now: now,
      );
      expect(stats.map((s) => (s.name, s.resolved)).toList(), [
        ('Danish', 2),
        ('Ahmad', 1),
      ]);
    });

    test('a ticket with no technician is ignored', () {
      final stats = buildTechnicianStats(
        technicians: [tech('t1', 'Ahmad')],
        tickets: [(id: 'a', technicianId: null, status: 'RESOLVED')],
        reportDates: {'a': DateTime(2026, 12, 22)},
        period: TicketPeriod.all,
        now: now,
      );
      expect(stats.single.resolved, 0);
    });
  });

  group('tickets without a resolved date', () {
    final tickets = [
      ticket('dated', 't1', 'RESOLVED'),
      ticket('no-report', 't1', 'CLOSED'),
      ticket('no-date', 't1', 'RESOLVED'),
    ];
    final reports = <String, DateTime?>{
      'dated': DateTime(2026, 12, 22),
      'no-date': null, // a report without a usable date
    };

    test('they count only under All', () {
      expect(statsOf(tickets, reports, TicketPeriod.week).resolved, 1);
      expect(statsOf(tickets, reports, TicketPeriod.month).resolved, 1);
      expect(statsOf(tickets, reports, TicketPeriod.all).resolved, 3);
    });

    test('reports submitted: a report counts, a missing report does not', () {
      expect(statsOf(tickets, reports, TicketPeriod.week).reportsSubmitted, 1);
      // All: the two reports, dated or not; the ticket without one is not.
      expect(statsOf(tickets, reports, TicketPeriod.all).reportsSubmitted, 2);
    });

    test('a period never counts more than All', () {
      final all = statsOf(tickets, reports, TicketPeriod.all);
      for (final p in [TicketPeriod.week, TicketPeriod.month]) {
        expect(
          statsOf(tickets, reports, p).resolved,
          lessThanOrEqualTo(all.resolved),
        );
      }
    });
  });

  group('completion rate', () {
    test('resolved in the period out of resolved plus open now', () {
      final tickets = [
        ticket('r1', 't1', 'RESOLVED'),
        ticket('r2', 't1', 'RESOLVED'),
        ticket('r3', 't1', 'CLOSED'),
        ticket('old', 't1', 'CLOSED'), // resolved last year
        ticket('a', 't1', 'ASSIGNED'),
      ];
      final reports = <String, DateTime?>{
        'r1': DateTime(2026, 12, 22),
        'r2': DateTime(2026, 12, 22),
        'r3': DateTime(2026, 12, 22),
        'old': DateTime(2025, 6, 1),
      };
      final week = statsOf(tickets, reports, TicketPeriod.week);
      expect(week.resolved, 3);
      expect(week.open, 1);
      expect(week.completionRate, 75); // 3 of (3 + 1)

      // All: every resolved ticket out of all that are not cancelled, which is
      // the number the screen showed before the filter.
      final all = statsOf(tickets, reports, TicketPeriod.all);
      expect(all.completionRate, 80); // 4 of 5
    });

    test('0 when there is nothing resolved and nothing open', () {
      final s = statsOf(const [], const {}, TicketPeriod.month);
      expect(s.completionRate, 0);
    });

    test('0 when nothing was resolved but tickets are open', () {
      final s = statsOf(
        [ticket('a', 't1', 'IN_PROGRESS')],
        const {},
        TicketPeriod.week,
      );
      expect(s.completionRate, 0);
    });

    test('100 when nothing is open', () {
      final s = statsOf(
        [ticket('r', 't1', 'RESOLVED')],
        {'r': DateTime(2026, 12, 22)},
        TicketPeriod.week,
      );
      expect(s.completionRate, 100);
    });
  });

  group('ranking and the top performer', () {
    List<TechnicianStats> rank(
      Map<String, int> resolvedByName, {
      Map<String, String> ids = const {},
    }) {
      final techs = [
        for (final name in resolvedByName.keys)
          tech(ids[name] ?? name.toLowerCase(), name),
      ];
      final tickets = <TicketFacts>[];
      final reports = <String, DateTime?>{};
      resolvedByName.forEach((name, n) {
        for (var i = 0; i < n; i++) {
          final id = '$name-$i';
          tickets.add(ticket(id, ids[name] ?? name.toLowerCase(), 'RESOLVED'));
          reports[id] = DateTime(2026, 12, 22);
        }
      });
      return buildTechnicianStats(
        technicians: techs,
        tickets: tickets,
        reportDates: reports,
        period: TicketPeriod.week,
        now: now,
      );
    }

    test('most resolved first', () {
      final ranked = rank({
        'Nizai': 18,
        'Ahmad': 35,
        'Danish': 22,
        'Fahiim': 27,
      });
      expect(ranked.map((s) => s.name).toList(), [
        'Ahmad',
        'Fahiim',
        'Danish',
        'Nizai',
      ]);
      expect(topPerformerOf(ranked)!.name, 'Ahmad');
    });

    test('a tie goes to the first name alphabetically', () {
      final ranked = rank({'Zainal': 5, 'Danish': 5, 'Ahmad': 2});
      expect(ranked.map((s) => s.name).toList(), ['Danish', 'Zainal', 'Ahmad']);
      expect(topPerformerOf(ranked)!.name, 'Danish');
    });

    test('case does not decide a tie, and the id is the last resort', () {
      final ranked = rank({'ahmad': 4, 'Bala': 4, 'Chong': 4});
      expect(ranked.map((s) => s.name).toList(), ['ahmad', 'Bala', 'Chong']);

      final same = rank(
        {'Sam': 3, 'sam': 3},
        ids: {'Sam': 'b-id', 'sam': 'a-id'},
      );
      expect(same.map((s) => s.id).toList(), ['a-id', 'b-id']);
    });

    test('earlier all-time totals do not matter, only the period', () {
      // Danish has far more resolved in all, but Ahmad leads this week.
      final stats = buildTechnicianStats(
        technicians: [tech('d', 'Danish'), tech('a', 'Ahmad')],
        tickets: [
          for (var i = 0; i < 10; i++) ticket('d$i', 'd', 'CLOSED'),
          ticket('a1', 'a', 'RESOLVED'),
        ],
        reportDates: {
          for (var i = 0; i < 10; i++) 'd$i': DateTime(2025, 1, 1),
          'a1': DateTime(2026, 12, 22),
        },
        period: TicketPeriod.week,
        now: now,
      );
      expect(stats.first.name, 'Ahmad');
      expect(topPerformerOf(stats)!.name, 'Ahmad');
    });

    test('the top performer is always rank 1, never someone else', () {
      for (final counts in [
        {'A': 1, 'B': 2, 'C': 3},
        {'A': 3, 'B': 3, 'C': 3},
        {'C': 9, 'B': 9, 'A': 1},
        {'A': 0, 'B': 0, 'C': 1},
      ]) {
        final ranked = rank(counts);
        expect(topPerformerOf(ranked), same(ranked.first));
        expect(
          ranked.first.resolved,
          ranked.map((s) => s.resolved).reduce((a, b) => a > b ? a : b),
        );
      }
    });

    test('technicians with none resolved come last, in alphabetical order', () {
      final ranked = rank({'Zed': 0, 'Ben': 0, 'Amy': 0, 'Cho': 2});
      expect(ranked.map((s) => s.name).toList(), ['Cho', 'Amy', 'Ben', 'Zed']);
    });

    test('nobody resolved anything: no top performer', () {
      final ranked = rank({'Amy': 0, 'Ben': 0});
      expect(topPerformerOf(ranked), isNull);
      expect(totalResolved(ranked), 0);
      expect(topPerformerOf(const []), isNull);
    });

    test('the total is the sum of every technician', () {
      expect(totalResolved(rank({'Amy': 3, 'Ben': 4, 'Cho': 0})), 7);
    });
  });

  group('wording', () {
    test('the summary label and the empty text for each period', () {
      expect(resolvedSummaryLabel(TicketPeriod.week), 'Resolved this week');
      expect(resolvedSummaryLabel(TicketPeriod.month), 'Resolved this month');
      expect(resolvedSummaryLabel(TicketPeriod.all), 'Total resolved');
      expect(
        noResolvedText(TicketPeriod.week),
        'No tickets were resolved this week.',
      );
      expect(
        noResolvedText(TicketPeriod.month),
        'No tickets were resolved this month.',
      );
      expect(
        noResolvedText(TicketPeriod.all),
        'No tickets have been resolved yet.',
      );
    });
  });
}
