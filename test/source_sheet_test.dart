import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tmassist/core/theme/app_theme.dart';
import 'package:tmassist/features/technician/source_sheet.dart';

const _markTint = Color(0xFFFFE3C7);
const _thisStep = 'This step';
const _source = 'TM Training Deck, p. 63';
const _showRest = 'Show more from this page';
const _showLess = 'Show less';
const _where = 'Where This Came From';

/// A table row (the Power / Light off row of Service Guide p. 56).
const _row =
    'LED Indicator: Power | Status: Light off | Description: The device is '
    'switched OFF | Resolution Procedure: 1-Check if power supply at RG is '
    'properly connected. 2-Turn ON power switch 3-If still OFF, try to use a '
    'different power source 4-Check if RG is ON 5-Wait 45sec for Solid Green '
    '| Investigation Result: Power indicator still OFF | Next Action: Call '
    'TMUC if power indicator is still OFF';

/// The same row with a Next Action that does not say TMUC.
final _rowNoTmuc = _row.replaceAll(
  'Call TMUC if power indicator is still OFF',
  'Check the cable again',
);

const _customerNote =
    'This TM guide was written for customers. '
    'Where it says to call TMUC, inform your supervisor instead.';

/// The page text of every page in the data file, by id.
Map<String, String> _realPages() {
  final data =
      jsonDecode(File('assets/rag/rag_index.json').readAsStringSync())
          as Map<String, dynamic>;
  return {
    for (final c in data['chunks'] as List)
      (c as Map<String, dynamic>)['id'] as String: c['text'] as String,
  };
}

void main() {
  Future<void> pumpSheet(
    WidgetTester tester, {
    String source = _source,
    String evidence = '',
    String? pageText,
    String? title,
    String stepTitle = '',
    String stepDetail = '',
    String expected = '',
    String ifFailed = '',
    bool loading = false,
    double scale = 1,
  }) async {
    tester.view.physicalSize = const Size(420, 900);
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
          body: SourceSheet(
            source: source,
            evidence: evidence,
            pageText: pageText,
            title: title,
            stepTitle: stepTitle,
            stepDetail: stepDetail,
            expected: expected,
            ifFailed: ifFailed,
            loading: loading,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// Opens "Where This Came From".
  Future<void> openWhere(WidgetTester tester) async {
    await tester.ensureVisible(find.byKey(const ValueKey('where-from-toggle')));
    await tester.tap(find.byKey(const ValueKey('where-from-toggle')));
    await tester.pumpAndSettle();
  }

  /// The spans that are marked (tinted), from all text on the screen, or only
  /// inside [within].
  List<TextSpan> marked(WidgetTester tester, {Finder? within}) {
    final texts = within == null
        ? find.byType(RichText)
        : find.descendant(of: within, matching: find.byType(RichText));
    final out = <TextSpan>[];
    for (final rich in tester.widgetList<RichText>(texts)) {
      rich.text.visitChildren((span) {
        if (span is TextSpan && span.style?.backgroundColor == _markTint) {
          out.add(span);
        }
        return true;
      });
    }
    return out;
  }

  double top(WidgetTester tester, Finder finder) =>
      tester.getTopLeft(finder.first).dy;

  /// The text of every Text widget on the screen.
  List<String> allTexts(WidgetTester tester) => [
    for (final t in tester.widgetList<Text>(find.byType(Text)))
      t.data ?? t.textSpan?.toPlainText() ?? '',
  ];

  Finder pageBlock() => find.byKey(const ValueKey('page-block'));
  Finder foundPage() => find.byKey(const ValueKey('found-line-page'));
  Finder foundPicture() => find.byKey(const ValueKey('found-line-picture'));

  group('marked in the page text', () {
    testWidgets('running text: every line, matched words bold', (tester) async {
      await pumpSheet(
        tester,
        evidence: 'the LED is green',
        pageText:
            'Check that the RG is on and the LED is green.\n'
            'A second line.\nThird line here.',
      );

      expect(find.text('From the TM Page'), findsOneWidget);
      final spans = marked(tester);
      expect([for (final s in spans) s.text], ['the LED is green']);
      expect(spans.single.style!.fontWeight, FontWeight.w700);

      // Every line, in the original order, and nothing to expand.
      final lines = [
        'Check that the RG is on and the LED is green.',
        'A second line.',
        'Third line here.',
      ];
      for (final l in lines) {
        expect(find.text(l), findsOneWidget);
      }
      expect(
        top(tester, find.text(lines[0])),
        lessThan(top(tester, find.text(lines[1]))),
      );
      expect(
        top(tester, find.text(lines[1])),
        lessThan(top(tester, find.text(lines[2]))),
      );
      expect(find.text(_showRest), findsNothing);
      expect(find.text(_showLess), findsNothing);
      // Running text has no label or box.
      expect(find.text(_thisStep), findsNothing);
    });

    testWidgets(
      'a table row shows its fields in order; Next Action (TMUC) is never shown',
      (tester) async {
        await pumpSheet(
          tester,
          evidence: 'Wait 45sec for Solid Green',
          pageText: _realPages()['G56']!,
        );

        const labels = [
          'LED Indicator',
          'Status',
          'Description',
          'Resolution Procedure',
          'Investigation Result',
        ];
        var previous = -1.0;
        for (final label in labels) {
          expect(find.text(label), findsOneWidget, reason: label);
          final y = top(tester, find.text(label));
          expect(y, greaterThan(previous), reason: '$label is out of order');
          previous = y;
        }
        // The first fields' values are there too.
        expect(find.text('Power'), findsOneWidget);
        expect(find.text('Light off'), findsOneWidget);
        // Next Action says TMUC and the quote is not in it: not shown.
        expect(find.text('Next Action'), findsNothing);
        // Only the matched row; the other rows wait behind the button.
        expect(find.text('Internet (WAN)'), findsNothing);

        // Opened, the other rows come in, but this Next Action never does: the
        // other three rows keep theirs.
        await tester.ensureVisible(find.text(_showRest));
        await tester.tap(find.text(_showRest));
        await tester.pumpAndSettle();
        expect(find.text('Next Action'), findsNWidgets(3));
        expect(find.textContaining('TMUC'), findsNothing);
      },
    );

    testWidgets('a table row: "This step" on the matched item only', (
      tester,
    ) async {
      await pumpSheet(
        tester,
        evidence: 'Wait 45sec for Solid Green',
        pageText: _realPages()['G56']!,
      );

      expect(find.text(_thisStep), findsOneWidget);
      expect(find.byIcon(Icons.location_on_outlined), findsOneWidget);
      expect(find.text('5-Wait 45sec for Solid Green'), findsOneWidget);
      // The other numbered items are on their own lines, not marked.
      expect(find.text('4-Check if RG is ON'), findsOneWidget);
      // The label and the matched item are in the same box.
      final box = find
          .ancestor(of: find.text(_thisStep), matching: find.byType(Container))
          .first;
      expect(
        find.descendant(
          of: box,
          matching: find.text('5-Wait 45sec for Solid Green'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: box, matching: find.text('4-Check if RG is ON')),
        findsNothing,
      );
    });

    testWidgets(
      'the rest of the page: collapsed row only, expanded all lines',
      (tester) async {
        await pumpSheet(
          tester,
          evidence: 'Wait 45sec for Solid Green',
          pageText: _realPages()['G56']!,
        );

        // Collapsed: only the matched row.
        expect(find.text(_showRest), findsOneWidget);
        expect(find.text('LED Indicator'), findsOneWidget);
        expect(find.text('Solid Orange (continued)'), findsNothing);

        await tester.ensureVisible(find.text(_showRest));
        await tester.tap(find.text(_showRest));
        await tester.pumpAndSettle();

        // Expanded: every row, in the page's order, the matched one marked in
        // place; the button now says "Show less".
        expect(find.text(_showLess), findsOneWidget);
        expect(find.text(_showRest), findsNothing);
        expect(find.text('LED Indicator'), findsNWidgets(4));
        final orange = top(tester, find.text('Solid Orange (continued)'));
        final off = top(tester, find.text('Light off'));
        final green = top(tester, find.text('Solid Green'));
        expect(orange, lessThan(off));
        expect(off, lessThan(green));
        expect(find.text(_thisStep), findsOneWidget);

        await tester.ensureVisible(find.text(_showLess));
        await tester.tap(find.text(_showLess));
        await tester.pumpAndSettle();
        expect(find.text(_showRest), findsOneWidget);
        expect(find.text('Solid Orange (continued)'), findsNothing);
      },
    );

    testWidgets('the button appears only when the page has other text', (
      tester,
    ) async {
      const quote = 'Check if power supply at RG is properly connected';

      // A row alone, with a Next Action that does not say TMUC: no button.
      await pumpSheet(tester, evidence: quote, pageText: _rowNoTmuc);
      expect(find.text(_thisStep), findsOneWidget);
      expect(find.text('Next Action'), findsOneWidget);
      expect(find.text(_showRest), findsNothing);

      // A row alone whose Next Action says TMUC: that field is not shown, and
      // it is never shown, so there is nothing more to show: no button.
      await pumpSheet(tester, evidence: quote, pageText: _row);
      expect(find.text('Next Action'), findsNothing);
      expect(find.text(_showRest), findsNothing);

      // A row and a picture description: the picture is not page text.
      await pumpSheet(
        tester,
        evidence: quote,
        pageText: '$_rowNoTmuc\nPictures on the page: A photo of the unit.',
      );
      expect(find.text(_showRest), findsNothing);

      // A row and another line of text.
      await pumpSheet(
        tester,
        evidence: quote,
        pageText: '$_rowNoTmuc\nNote: see the guide for more.',
      );
      expect(find.text(_showRest), findsOneWidget);
      expect(find.text('Note: see the guide for more.'), findsNothing);
      await tester.ensureVisible(find.text(_showRest));
      await tester.tap(find.text(_showRest));
      await tester.pumpAndSettle();
      expect(find.text('Note: see the guide for more.'), findsOneWidget);
    });

    testWidgets('a flowchart: every branch, "This step" on the matched one', (
      tester,
    ) async {
      await pumpSheet(
        tester,
        evidence: 'Change power adapter or power port or ONU',
        pageText: _realPages()['D63']!,
      );

      expect(find.text(_thisStep), findsOneWidget);
      expect(find.text(_showRest), findsNothing);
      expect(find.text(_showLess), findsNothing);

      // The results, all of them, in the page's order.
      final results = [
        'Change power adapter or power port or ONU',
        'Repair internal wiring',
        'Reconfigure password ONU',
        'Call FTC to check Service VLAN in ONU and OLT',
      ];
      var previous = -1.0;
      for (final r in results) {
        expect(find.text(r), findsOneWidget, reason: r);
        final y = top(tester, find.text(r));
        expect(y, greaterThan(previous), reason: r);
        previous = y;
      }
      expect(find.text("ONU LED Power can 'ON' ?"), findsOneWidget);
      expect(find.text('Yes'), findsNWidgets(3));
      expect(find.text('No'), findsNWidgets(3));
      expect(find.byIcon(Icons.arrow_forward), findsNWidgets(6));
    });

    testWidgets('a quote over two numbered items marks both', (tester) async {
      await pumpSheet(
        tester,
        evidence:
            'Check if power supply at RG is properly connected '
            'Turn ON power switch',
        pageText: _realPages()['G56']!,
      );

      expect(find.text(_thisStep), findsNWidgets(2));
      expect(
        find.text('1-Check if power supply at RG is properly connected.'),
        findsOneWidget,
      );
      expect(find.text('2-Turn ON power switch'), findsOneWidget);
    });
  });

  group('customer instructions to call TMUC', () {
    const noteNew = 'Customer instructions to call TMUC are not shown.';

    /// A table row. The quote 'The device is switched OFF' is in Description.
    String row({
      String description = 'The device is switched OFF',
      String resolution = '1-Check the power 2-Replace the adapter',
      String next = 'Check the cable again',
    }) =>
        'LED Indicator: Power | Status: Light off | Description: $description '
        '| Resolution Procedure: $resolution | Investigation Result: Power '
        'indicator still OFF | Next Action: $next';
    const inDescription = 'The device is switched OFF';

    void expectNoNote() {
      expect(find.text(_customerNote), findsNothing);
      expect(find.text(noteNew), findsNothing);
      expect(find.byKey(const ValueKey('customer-note')), findsNothing);
      expect(find.textContaining('written for customers'), findsNothing);
      expect(find.textContaining('not shown'), findsNothing);
    }

    group('Next Action', () {
      testWidgets('with TMUC: hidden in the first view and after opening', (
        tester,
      ) async {
        await pumpSheet(
          tester,
          evidence: inDescription,
          pageText:
              '${row(next: 'Call TMUC if the light stays off')}\nNote: more text.',
        );
        expect(find.text('Next Action'), findsNothing);
        expect(find.textContaining('TMUC'), findsNothing);
        expect(find.text(_showRest), findsOneWidget);

        await tester.ensureVisible(find.text(_showRest));
        await tester.tap(find.text(_showRest));
        await tester.pumpAndSettle();

        // The other text comes in; the Next Action does not.
        expect(find.text('Note: more text.'), findsOneWidget);
        expect(find.text('Next Action'), findsNothing);
        expect(find.textContaining('TMUC'), findsNothing);
        expect(find.text('LED Indicator'), findsOneWidget);
        expect(find.text('Investigation Result'), findsOneWidget);
      });

      testWidgets('any letter case, and in every row of the page', (
        tester,
      ) async {
        await pumpSheet(
          tester,
          evidence: '',
          pageText:
              '${row(next: 'call tmuc now')}\n${row(next: 'Contact TMUC')}\n'
              '${row(next: 'Wait for the light')}',
        );
        // Only the one without TMUC keeps its Next Action.
        expect(find.text('Next Action'), findsOneWidget);
        expect(find.text('Wait for the light'), findsOneWidget);
        expect(
          find.textContaining(RegExp('tmuc', caseSensitive: false)),
          findsNothing,
        );
      });

      testWidgets('without TMUC: always shown', (tester) async {
        await pumpSheet(
          tester,
          evidence: inDescription,
          pageText: '${row()}\nNote: more text.',
        );
        expect(find.text('Next Action'), findsOneWidget);
        expect(find.text('Check the cable again'), findsOneWidget);
        await tester.ensureVisible(find.text(_showRest));
        await tester.tap(find.text(_showRest));
        await tester.pumpAndSettle();
        expect(find.text('Next Action'), findsOneWidget);
      });
    });

    group('Resolution Procedure', () {
      testWidgets('one numbered item hidden, the others keep their numbers', (
        tester,
      ) async {
        await pumpSheet(
          tester,
          evidence: inDescription,
          pageText: row(
            resolution:
                '1-Check the power 2-If it fails, call TMUC 3-Replace the adapter',
          ),
        );
        expect(find.text('Resolution Procedure'), findsOneWidget);
        expect(find.text('1-Check the power'), findsOneWidget);
        expect(find.text('3-Replace the adapter'), findsOneWidget);
        // Item 2 is gone and nothing was renumbered.
        expect(find.textContaining('call TMUC'), findsNothing);
        expect(find.textContaining('2-'), findsNothing);
        expect(find.text('2-Replace the adapter'), findsNothing);
        expect(find.text('Next Action'), findsOneWidget);
      });

      testWidgets('the first item hidden: 2 and 3 stay 2 and 3', (
        tester,
      ) async {
        await pumpSheet(
          tester,
          evidence: inDescription,
          pageText: row(
            resolution:
                '1-Call TMUC first 2-Check the power 3-Replace the adapter',
          ),
        );
        expect(find.text('2-Check the power'), findsOneWidget);
        expect(find.text('3-Replace the adapter'), findsOneWidget);
        expect(find.textContaining('1-'), findsNothing);
      });

      testWidgets('every item hidden: the label goes too', (tester) async {
        await pumpSheet(
          tester,
          evidence: inDescription,
          pageText: row(resolution: '1-Call TMUC 2-Or call TMUC again'),
        );
        expect(find.text('Resolution Procedure'), findsNothing);
        expect(find.textContaining('TMUC'), findsNothing);
        // The rest of the row is there.
        expect(find.text('Description'), findsOneWidget);
        expect(find.text('Investigation Result'), findsOneWidget);
      });

      testWidgets('a value that is not numbered is one item', (tester) async {
        // With TMUC: hidden, label too.
        await pumpSheet(
          tester,
          evidence: inDescription,
          pageText: row(
            resolution: 'Call TMUC. TMUC will set an appointment with you',
          ),
        );
        expect(find.text('Resolution Procedure'), findsNothing);
        expect(find.textContaining('appointment'), findsNothing);

        // Without TMUC: shown as TM wrote it.
        await pumpSheet(
          tester,
          evidence: inDescription,
          pageText: row(resolution: 'Restart the unit and wait'),
        );
        expect(find.text('Resolution Procedure'), findsOneWidget);
        expect(find.text('Restart the unit and wait'), findsOneWidget);
      });

      testWidgets('numbered items without TMUC are all shown', (tester) async {
        await pumpSheet(
          tester,
          evidence: inDescription,
          pageText: row(resolution: '1-Check the power 2-Replace the adapter'),
        );
        expect(find.text('1-Check the power'), findsOneWidget);
        expect(find.text('2-Replace the adapter'), findsOneWidget);
      });
    });

    group('the highlighted step is never hidden', () {
      testWidgets('a numbered item that says TMUC', (tester) async {
        await pumpSheet(
          tester,
          evidence: 'If it fails call TMUC',
          pageText: row(
            resolution:
                '1-Check the power 2-If it fails, call TMUC 3-Call TMUC again',
          ),
        );
        // The quoted item stays, in the "This step" box; the other TMUC item
        // (item 3) is hidden.
        expect(find.text('2-If it fails, call TMUC'), findsOneWidget);
        expect(find.text(_thisStep), findsOneWidget);
        expect(find.text('1-Check the power'), findsOneWidget);
        expect(find.textContaining('Call TMUC again'), findsNothing);
      });

      testWidgets('a Next Action that says TMUC', (tester) async {
        await pumpSheet(
          tester,
          evidence: 'Call TMUC if the light stays off',
          pageText: row(next: 'Call TMUC if the light stays off'),
        );
        expect(find.text('Next Action'), findsOneWidget);
        expect(find.text('Call TMUC if the light stays off'), findsOneWidget);
        expect(find.text(_thisStep), findsOneWidget);
      });

      testWidgets('an unnumbered Resolution Procedure that says TMUC', (
        tester,
      ) async {
        await pumpSheet(
          tester,
          evidence: 'TMUC will set an appointment with you',
          pageText: row(
            resolution: 'Call TMUC. TMUC will set an appointment with you',
          ),
        );
        expect(find.text('Resolution Procedure'), findsOneWidget);
        expect(
          find.text('Call TMUC. TMUC will set an appointment with you'),
          findsOneWidget,
        );
        expect(find.text(_thisStep), findsOneWidget);
      });

      testWidgets('only the highlighted one stays, the rest is cut', (
        tester,
      ) async {
        await pumpSheet(
          tester,
          evidence: 'Call TMUC if the light stays off',
          pageText: row(
            resolution: '1-Call TMUC 2-Check the power',
            next: 'Call TMUC if the light stays off',
          ),
        );
        expect(find.text('Next Action'), findsOneWidget);
        expect(find.text('2-Check the power'), findsOneWidget);
        expect(find.text('1-Call TMUC'), findsNothing);
      });
    });

    group('no note about TMUC', () {
      testWidgets('not when something was hidden', (tester) async {
        await pumpSheet(
          tester,
          evidence: inDescription,
          pageText: row(next: 'Call TMUC'),
        );
        expect(find.text('Next Action'), findsNothing);
        expectNoNote();
      });

      testWidgets('not when TMUC is visible either', (tester) async {
        await pumpSheet(
          tester,
          evidence: 'Call TMUC if the light stays off',
          pageText: row(next: 'Call TMUC if the light stays off'),
        );
        expect(find.textContaining('TMUC'), findsWidgets);
        expectNoNote();
      });

      testWidgets('not for TMUC in a plain line', (tester) async {
        await pumpSheet(
          tester,
          evidence: 'the light stays off',
          pageText: 'Call TMUC if the light stays off.',
        );
        expectNoNote();
      });
    });

    group('all other TM text is shown as written', () {
      testWidgets('TMUC in another field or a plain line stays', (
        tester,
      ) async {
        await pumpSheet(
          tester,
          evidence: '',
          pageText:
              '${row(description: 'Call TMUC about the device')}\n'
              'Plain line: call TMUC here.',
        );
        expect(find.text('Call TMUC about the device'), findsOneWidget);
        expect(find.text('Plain line: call TMUC here.'), findsOneWidget);
        expect(find.text('Next Action'), findsOneWidget);
      });

      testWidgets('the real pages with TMUC show none of the instructions', (
        tester,
      ) async {
        final pages = _realPages();
        for (final id in ['G55', 'G56', 'G57', 'G59', 'G60']) {
          await pumpSheet(tester, evidence: '', pageText: pages[id]!);
          expect(find.textContaining('TMUC'), findsNothing, reason: id);
          expectNoNote();
          // The page itself is still there.
          expect(find.text('LED Indicator'), findsWidgets, reason: id);
        }
      });
    });
  });

  group('one drag handle', () {
    Future<void> openUnderAppTheme(
      WidgetTester tester,
      Future<void> Function(BuildContext) open,
    ) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => open(context),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    Finder themeHandle() => find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_DragHandle',
    );

    testWidgets('the source sheet shows only its own handle', (tester) async {
      await openUnderAppTheme(
        tester,
        (context) => showSourceSheet(
          context,
          source: _source,
          evidence: 'the LED is green',
          pageText: Future.value(
            'Check that the RG is on and the LED is green.',
          ),
          pageTitle: Future.value(null),
        ),
      );
      expect(find.byKey(const ValueKey('source-sheet-handle')), findsOneWidget);
      expect(themeHandle(), findsNothing);
    });

    testWidgets('control: another sheet still gets the theme handle', (
      tester,
    ) async {
      await openUnderAppTheme(
        tester,
        (context) => showModalBottomSheet<void>(
          context: context,
          builder: (_) => const SizedBox(height: 100, child: Text('Other')),
        ),
      );
      expect(find.text('Other'), findsOneWidget);
      expect(themeHandle(), findsOneWidget);
    });
  });

  group('where this came from', () {
    const page = 'Check that the RG is on and the LED is green.';

    testWidgets('closed at first; opening shows the green line and the quote', (
      tester,
    ) async {
      await pumpSheet(tester, evidence: 'the LED is green', pageText: page);

      expect(find.text(_where), findsOneWidget);
      expect(find.text('Quote Used for This Step'), findsNothing);
      expect(foundPage(), findsNothing);

      await openWhere(tester);
      expect(foundPage(), findsOneWidget);
      expect(find.text('Quote found on this TM page'), findsOneWidget);
      expect(foundPicture(), findsNothing);
      expect(find.text('Quote Used for This Step'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('quote-text'))).data,
        'the LED is green',
      );
      // A plain line: the text is green, with no chip behind it.
      final line = tester.widget<Text>(
        find.text('Quote found on this TM page'),
      );
      expect(line.style!.color, const Color(0xFF166534));

      await tester.tap(find.byKey(const ValueKey('where-from-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('Quote Used for This Step'), findsNothing);
    });

    testWidgets('picture: a grey line, no green line, the mark in the picture', (
      tester,
    ) async {
      const picture =
          'The power card has 8 blue connectors with yellow cables plugged in.';
      await pumpSheet(
        tester,
        evidence: 'power card has 8 blue connectors',
        pageText: 'Some page text here\nPictures on the page: $picture',
      );

      expect(
        find.text('The quote was not found in the page text.'),
        findsOneWidget,
      );
      await openWhere(tester);
      expect(foundPicture(), findsOneWidget);
      expect(
        find.text('From the picture description (written by AI)'),
        findsOneWidget,
      );
      expect(foundPage(), findsNothing);
      expect(find.text('Quote found on this TM page'), findsNothing);

      // The picture section has the heading, the AI line and the mark.
      final section = find.byKey(const ValueKey('picture-section'));
      expect(find.text('Picture Description'), findsOneWidget);
      expect(find.text('Written by AI, not by TM'), findsOneWidget);
      expect(marked(tester, within: section), hasLength(1));
      expect(marked(tester).single.text, 'power card has 8 blue connectors');
      expect(marked(tester).single.style!.fontWeight, FontWeight.w700);
      // Nothing is marked in the page text.
      expect(marked(tester, within: pageBlock()), isEmpty);
    });

    testWidgets('not marked: no line, a note, the quote, no marks', (
      tester,
    ) async {
      await pumpSheet(
        tester,
        evidence: 'something that is not on this page',
        pageText: page,
      );

      expect(
        find.text(
          'The quote could not be marked in this text. '
          'You can read it under Where This Came From.',
        ),
        findsOneWidget,
      );
      expect(find.text(page), findsOneWidget);
      expect(marked(tester), isEmpty);

      await openWhere(tester);
      expect(foundPage(), findsNothing);
      expect(foundPicture(), findsNothing);
      expect(find.text('something that is not on this page'), findsOneWidget);
    });

    testWidgets('unavailable: open from the start, no line, the quote', (
      tester,
    ) async {
      await pumpSheet(
        tester,
        evidence: 'the quote of the step',
        pageText: null,
      );

      expect(find.text('Page Text Not Available'), findsOneWidget);
      expect(
        find.text('The text of this TM page could not be loaded.'),
        findsOneWidget,
      );
      // Open without a tap.
      expect(find.text('Quote Used for This Step'), findsOneWidget);
      expect(find.text('the quote of the step'), findsOneWidget);
      expect(foundPage(), findsNothing);
      expect(foundPicture(), findsNothing);
      expect(find.text(_showRest), findsNothing);
      expect(find.text('Picture Description'), findsNothing);
    });

    testWidgets('no quote: no "Where This Came From" and no marks', (
      tester,
    ) async {
      await pumpSheet(tester, evidence: '   ', pageText: page);
      expect(find.text(_where), findsNothing);
      expect(marked(tester), isEmpty);
      expect(find.text(page), findsOneWidget);
      expect(find.textContaining('could not be marked'), findsNothing);

      await pumpSheet(tester, evidence: '', pageText: null);
      expect(find.text(_where), findsNothing);
      expect(find.text('Page Text Not Available'), findsOneWidget);
    });

    testWidgets('loading shows a spinner and the Close button', (tester) async {
      await pumpSheet(tester, evidence: 'x y z', loading: true);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);
      expect(find.text(_where), findsNothing);
    });
  });

  group('the step', () {
    const page = 'Check that the RG is on and the LED is green.';

    Future<void> withStep(
      WidgetTester tester, {
      String stepTitle = 'Check the LED',
      String stepDetail = 'Look at the LED on the RG.',
      String expected = 'The LED is solid green',
      String ifFailed = 'Call TMUC',
    }) => pumpSheet(
      tester,
      evidence: 'the LED is green',
      pageText: page,
      stepTitle: stepTitle,
      stepDetail: stepDetail,
      expected: expected,
      ifFailed: ifFailed,
    );

    testWidgets('title, detail, what you should see and if it fails', (
      tester,
    ) async {
      await withStep(tester);
      expect(find.text('This Step'), findsOneWidget);
      expect(find.text('Written by AI from the TM page'), findsOneWidget);
      expect(find.text('Check the LED'), findsOneWidget);
      expect(find.text('Look at the LED on the RG.'), findsOneWidget);
      expect(find.text('What you should see'), findsOneWidget);
      expect(find.text('The LED is solid green'), findsOneWidget);
      expect(find.text('If it fails'), findsOneWidget);
      expect(find.text('Call TMUC'), findsOneWidget);

      // This step comes before the TM page.
      expect(
        top(tester, find.text('This Step')),
        lessThan(top(tester, find.text('From the TM Page'))),
      );
    });

    testWidgets('an empty or spaces-only expected hides its label', (
      tester,
    ) async {
      for (final expected in ['', '   ', ' \n ']) {
        await withStep(tester, expected: expected);
        expect(find.text('What you should see'), findsNothing);
        expect(find.text('If it fails'), findsOneWidget);
        expect(find.text('Check the LED'), findsOneWidget);
      }
    });

    testWidgets('an empty or spaces-only ifFailed hides its label', (
      tester,
    ) async {
      for (final ifFailed in ['', '  ']) {
        await withStep(tester, ifFailed: ifFailed);
        expect(find.text('If it fails'), findsNothing);
        expect(find.text('What you should see'), findsOneWidget);
      }
    });

    testWidgets('both empty: neither label, nothing left behind', (
      tester,
    ) async {
      await withStep(tester, expected: '', ifFailed: ' ');
      expect(find.text('What you should see'), findsNothing);
      expect(find.text('If it fails'), findsNothing);
      expect(find.text('This Step'), findsOneWidget);
      expect(find.text('Check the LED'), findsOneWidget);
      expect(find.text('Look at the LED on the RG.'), findsOneWidget);
    });

    testWidgets('an empty title or detail is left out, with no placeholder', (
      tester,
    ) async {
      await withStep(tester, stepTitle: '', expected: '', ifFailed: '');
      expect(find.text('Look at the LED on the RG.'), findsOneWidget);
      expect(find.text('Check the LED'), findsNothing);

      await withStep(tester, stepDetail: '  ', expected: '', ifFailed: '');
      expect(find.text('Check the LED'), findsOneWidget);
      expect(find.text('Look at the LED on the RG.'), findsNothing);
    });

    testWidgets('no step fields at all: the whole section is left out', (
      tester,
    ) async {
      await withStep(
        tester,
        stepTitle: '',
        stepDetail: '',
        expected: '',
        ifFailed: '',
      );
      expect(find.text('This Step'), findsNothing);
      expect(find.text('Written by AI from the TM page'), findsNothing);
      expect(find.text('From the TM Page'), findsOneWidget);
    });
  });

  group('page title', () {
    const page = 'Check that the RG is on and the LED is green.';

    testWidgets('"(no title)" is never shown and leaves no row', (
      tester,
    ) async {
      for (final title in ['(no title)', '(No Title)', '   ', null]) {
        await pumpSheet(
          tester,
          evidence: 'the LED is green',
          pageText: page,
          title: title,
        );
        expect(find.textContaining('no title'), findsNothing);
        expect(find.textContaining('No Title'), findsNothing);
        expect(find.text('Page Title'), findsNothing);
      }
    });

    testWidgets('a real title comes first in the block, as stored', (
      tester,
    ) async {
      const title = 'Test Method :Fault in the ONU equipment';
      await pumpSheet(
        tester,
        evidence: 'the LED is green',
        pageText: page,
        title: title,
      );
      expect(find.text(title), findsOneWidget);
      expect(find.text('Page Title'), findsNothing);
      expect(
        top(tester, find.text(title)),
        lessThan(top(tester, find.text(page))),
      );
      // It is inside the grey block.
      expect(
        find.descendant(of: pageBlock(), matching: find.text(title)),
        findsOneWidget,
      );
    });
  });

  group('layout', () {
    testWidgets('large text and a very long page: no overflow, still usable', (
      tester,
    ) async {
      final longPage = [
        for (var i = 1; i <= 250; i++)
          'Line $i of a very long page with some more words to make it wrap',
      ].join('\n');
      await pumpSheet(
        tester,
        source:
            'Service Guide for the Residential Customer, a very long source '
            'name, p. 56',
        evidence: 'Line 120 of a very long page',
        pageText:
            '$longPage\nPictures on the page: A long picture description.',
        title: 'A rather long page title that has to wrap on a small screen',
        stepTitle: 'A long step title that has to wrap on a small screen',
        stepDetail: 'A long detail. ' * 20,
        expected: 'A long expected result. ' * 10,
        ifFailed: 'A long instruction. ' * 10,
        scale: 1.5,
      );

      expect(tester.takeException(), isNull);

      // The Close button is always visible, inside the screen.
      final close = tester.getRect(
        find.widgetWithText(OutlinedButton, 'Close'),
      );
      expect(close.bottom, lessThanOrEqualTo(900));
      expect(close.top, greaterThan(0));

      // The body scrolls; the header and the button stay.
      final body = find.byKey(const ValueKey('source-sheet-body'));
      final scrollable = find.descendant(
        of: body,
        matching: find.byType(Scrollable),
      );
      final before = tester.state<ScrollableState>(scrollable).position.pixels;
      await tester.drag(body, const Offset(0, -600));
      await tester.pump();
      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        greaterThan(before),
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('source-sheet-title')), findsOneWidget);
      expect(
        tester.getRect(find.widgetWithText(OutlinedButton, 'Close')).bottom,
        lessThanOrEqualTo(900),
      );
    });

    testWidgets('large text with a table and the sections open', (
      tester,
    ) async {
      await pumpSheet(
        tester,
        evidence: 'Wait 45sec for Solid Green',
        pageText: _realPages()['G56']!,
        scale: 1.5,
        stepTitle: 'Wait for the light',
        stepDetail: 'Wait for a solid green light.',
        expected: 'Solid green',
        ifFailed: 'Call TMUC',
      );
      await openWhere(tester);
      await tester.ensureVisible(find.text(_showRest));
      await tester.tap(find.text(_showRest));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.widgetWithText(OutlinedButton, 'Close'), findsOneWidget);
    });

    testWidgets('the Close button and the close icon are at least 44 px', (
      tester,
    ) async {
      await pumpSheet(tester, evidence: '', pageText: 'Some text on the page.');
      expect(
        tester.getSize(find.widgetWithText(OutlinedButton, 'Close')).height,
        greaterThanOrEqualTo(48),
      );
      final icon = tester.getSize(find.widgetWithIcon(IconButton, Icons.close));
      expect(icon.width, greaterThanOrEqualTo(44));
      expect(icon.height, greaterThanOrEqualTo(44));
    });

    testWidgets('the toggle rows are at least 44 px high', (tester) async {
      await pumpSheet(
        tester,
        evidence: 'Wait 45sec for Solid Green',
        pageText: _realPages()['G56']!,
      );
      for (final label in [_where, _showRest]) {
        await tester.ensureVisible(find.text(label));
        final row = find.ancestor(
          of: find.text(label),
          matching: find.byType(InkWell),
        );
        expect(
          tester.getSize(row.first).height,
          greaterThanOrEqualTo(44),
          reason: label,
        );
      }
    });

    testWidgets('"You are here" and "(no title)" never appear', (tester) async {
      await pumpSheet(
        tester,
        evidence: 'Change power adapter or power port or ONU',
        pageText: _realPages()['D63']!,
        title: '(no title)',
        stepTitle: 'A step',
      );
      await openWhere(tester);
      for (final text in allTexts(tester)) {
        expect(text.toLowerCase(), isNot(contains('you are here')));
        expect(text.toLowerCase(), isNot(contains('(no title)')));
      }
    });

    testWidgets('the sheet adds no label or note with the word "exact"', (
      tester,
    ) async {
      // The page, the step and the quote may use the word; they are shown as
      // they are. Everything else the sheet writes must not.
      const lines = ['Use the exact cable.', 'A second line here.'];
      const picture = 'An exact picture of the unit.';
      const data = {
        'The exact cable',
        'Check the exact length',
        'The exact result',
        'Call the exact number',
        'Exact guide',
      };
      for (final evidence in [
        'Use the exact cable',
        'nothing like this is on the page',
      ]) {
        await pumpSheet(
          tester,
          evidence: evidence,
          pageText: '${lines.join('\n')}\nPictures on the page: $picture',
          title: 'Exact guide',
          stepTitle: 'The exact cable',
          stepDetail: 'Check the exact length',
          expected: 'The exact result',
          ifFailed: 'Call the exact number',
        );
        await openWhere(tester);

        final shown = allTexts(tester);
        // The data is shown unchanged.
        for (final d in [...lines, picture, ...data, evidence]) {
          expect(shown, contains(d), reason: d);
        }
        // Nothing the sheet adds has the word.
        final added = [
          for (final text in shown)
            if (!lines.contains(text) &&
                text != picture &&
                !data.contains(text) &&
                text != evidence)
              text,
        ];
        expect(added, isNotEmpty);
        for (final text in added) {
          expect(text.toLowerCase(), isNot(contains('exact')), reason: text);
        }
      }
    });

    testWidgets('both Close controls close the sheet', (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showSourceSheet(
                    context,
                    source: _source,
                    evidence: 'the LED is green',
                    stepTitle: 'Check the LED',
                    pageText: Future.value(
                      'Check that the RG is on and the LED is green.',
                    ),
                    pageTitle: Future.value('A title'),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      for (final closeWith in [
        () => find.widgetWithText(OutlinedButton, 'Close'),
        () => find.widgetWithIcon(IconButton, Icons.close),
      ]) {
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('source-sheet-title')),
          findsOneWidget,
        );
        expect(find.text('A title'), findsOneWidget);
        expect(find.text('Check the LED'), findsOneWidget);

        await tester.tap(closeWith());
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('source-sheet-title')), findsNothing);
      }
    });
  });
}
