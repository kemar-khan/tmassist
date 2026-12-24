import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tmassist/core/services/checklist_service.dart';
import 'package:tmassist/core/theme/app_tokens.dart';
import 'package:tmassist/features/technician/checklist_screen.dart';
import 'package:tmassist/utils/checklist_kb.dart';
import 'package:tmassist/utils/subcategory_labels.dart';

const _fallbackTitle = 'AI checklist unavailable';
const _fallbackBody =
    'Showing a backup checklist with general steps. '
    'Tap Regenerate to try the AI again.';

List<Map<String, dynamic>> _items(int n, [List<int?>? kbSteps]) => [
  for (var i = 1; i <= n; i++)
    {
      if (kbSteps != null && kbSteps[i - 1] != null) 'kbStep': kbSteps[i - 1],
      'title': 'Step $i',
      'detail': 'Detail $i',
      'priority': i == 1 ? 'High' : (i == 2 ? 'Medium' : 'Low'),
      'estimatedTime': '5 mins',
    },
];

void main() {
  Future<void> pump(
    WidgetTester tester, {
    String subcategory = 'vlan_config',
    String confidence = 'high',
    bool fromKnowledgeBase = false,
    String classificationSource = '',
    String aiReason = '',
    List<bool> done = const [false, false, false],
    int count = 3,
    List<int?>? kbSteps,
    List<KbStepRef> otherSteps = const [],
    List<Map<String, dynamic>>? items,
    bool isRag = false,
    String ragProblem = '',
    bool ragCovered = true,
    Future<String?> Function(String source)? loadPageText,
    Future<String?> Function(String source)? loadPageTitle,
    void Function(int index, bool value)? onToggle,
    bool isGenerating = false,
    bool showSlowHint = false,
    List<String> safetyNotes = const ['Inform the customer first'],
    VoidCallback? onGenerate,
    VoidCallback? onReady,
  }) async {
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: ChecklistView(
          ticketTitle: 'TV box shows no signal',
          category: 'Software',
          items: items ?? _items(count, kbSteps),
          done: done,
          isGenerating: isGenerating,
          showSlowHint: showSlowHint,
          detectedSubcategory: subcategory,
          detectedConfidence: confidence,
          fromKnowledgeBase: fromKnowledgeBase,
          classificationSource: classificationSource,
          aiReason: aiReason,
          safetyNotes: safetyNotes,
          otherSteps: otherSteps,
          isRag: isRag,
          ragProblem: ragProblem,
          ragCovered: ragCovered,
          loadPageText: loadPageText ?? (_) async => null,
          loadPageTitle: loadPageTitle ?? (_) async => null,
          onToggle: onToggle ?? (_, _) {},
          onGenerate: onGenerate ?? () {},
          onReady: onReady ?? () {},
        ),
      ),
    );
  }

  /// How many of the three confidence segments are filled.
  int filled(WidgetTester tester) {
    var on = 0;
    var all = 0;
    for (var i = 0; i < 3; i++) {
      final isOn = find.byKey(ValueKey('confidence-segment-$i-on'));
      final isOff = find.byKey(ValueKey('confidence-segment-$i-off'));
      on += isOn.evaluate().length;
      all += isOn.evaluate().length + isOff.evaluate().length;
    }
    expect(all, 3);
    return on;
  }

  group('basedOnInfo', () {
    test('known subcategory, low, general, unknown and missing', () {
      expect(basedOnInfo('vlan_config', 'high'), (
        title: 'IPTV / VLAN configuration',
        level: 'High',
      ));
      expect(basedOnInfo('wifi_issue', 'MEDIUM')?.level, 'Medium');
      expect(basedOnInfo('general', 'low'), (
        title: generalProcedureText,
        level: 'Low',
      ));
      // A specific subcategory with low confidence keeps its own title.
      expect(basedOnInfo('fiber_loss', 'low'), (
        title: subcategoryNames['fiber_loss']!,
        level: 'Low',
      ));
      expect(basedOnInfo('mystery', 'high'), (
        title: generalProcedureText,
        level: null,
      ));
      expect(basedOnInfo('fiber_loss', 'odd')?.level, isNull);
      expect(basedOnInfo('', ''), isNull);
      expect(basedOnInfo('fiber_loss', null), isNull);
    });
  });

  group('"Based on" card', () {
    for (final (confidence, word, segments) in [
      ('high', 'High', 3),
      ('medium', 'Medium', 2),
    ]) {
      testWidgets('$word: name, $segments segments and the word', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await pump(tester, confidence: confidence);

        expect(find.text('Based on'), findsOneWidget);
        expect(find.text('IPTV / VLAN configuration'), findsOneWidget);
        expect(find.text('Confidence'), findsOneWidget);
        expect(filled(tester), segments);
        expect(find.bySemanticsLabel('Confidence: $word'), findsOneWidget);
        semantics.dispose();
      });
    }

    testWidgets('the level is a small chip, the same text size as the label', (
      tester,
    ) async {
      await pump(tester);

      final label = tester.widget<Text>(find.text('Confidence')).style!;
      // "High" is also the priority chip of step 1; the card's comes first.
      final word = find.text('High').first;
      final style = tester.widget<Text>(word).style!;
      expect(style.fontSize, label.fontSize);
      expect(style.fontWeight, label.fontWeight);

      // It sits in a chip inside the confidence row.
      final row = find.ancestor(of: word, matching: find.byType(Wrap));
      expect(
        find.descendant(of: row, matching: find.byType(Container)),
        findsWidgets,
      );
    });

    testWidgets('general / low: the sentence, 1 segment and "Low"', (
      tester,
    ) async {
      await pump(tester, subcategory: 'general', confidence: 'low');

      expect(find.text(generalProcedureText), findsOneWidget);
      expect(filled(tester), 1);
      // The word beside the bar, plus the Low priority chip of step 3.
      expect(find.text('Low'), findsNWidgets(2));
    });

    testWidgets('unrecognised subcategory: the sentence and no bar', (
      tester,
    ) async {
      await pump(tester, subcategory: 'mystery', confidence: 'high');

      expect(find.text(generalProcedureText), findsOneWidget);
      expect(find.text('Confidence'), findsNothing);
      expect(
        find.byKey(const ValueKey('confidence-segment-0-on')),
        findsNothing,
      );
    });

    testWidgets('no saved detection: no card, note or safety notes', (
      tester,
    ) async {
      await pump(
        tester,
        subcategory: '',
        confidence: '',
        fromKnowledgeBase: true,
      );

      expect(find.text('Based on'), findsNothing);
      expect(find.text(_fallbackTitle), findsNothing);
      expect(find.text('Safety Notes'), findsNothing);
    });
  });

  group('classification on the card', () {
    const ruleText =
        'AI classification was unavailable, so keyword rules matched this '
        'issue type from the ticket text.';

    testWidgets('ai: "AI classification" label and the reason, open', (
      tester,
    ) async {
      await pump(
        tester,
        classificationSource: 'ai',
        aiReason: 'The TV box shows no channels.',
      );
      expect(find.text('AI classification'), findsOneWidget);
      expect(find.text('Based on'), findsNothing);
      expect(find.text('Keyword match'), findsNothing);
      expect(find.text('AI'), findsNothing);
      expect(find.text('Why this issue type?'), findsOneWidget);
      expect(find.text('Why this match?'), findsNothing);
      expect(find.text('The TV box shows no channels.'), findsOneWidget);
    });

    testWidgets('tapping the header collapses and re-opens the body', (
      tester,
    ) async {
      await pump(tester, classificationSource: 'ai', aiReason: 'Because.');
      expect(find.text('Because.'), findsOneWidget);
      await tester.tap(find.text('Why this issue type?'));
      await tester.pumpAndSettle();
      expect(find.text('Because.'), findsNothing);
      await tester.tap(find.text('Why this issue type?'));
      await tester.pumpAndSettle();
      expect(find.text('Because.'), findsOneWidget);
    });

    testWidgets('ai without a reason hides the section', (tester) async {
      await pump(tester, classificationSource: 'ai', aiReason: '');
      expect(find.text('AI classification'), findsOneWidget);
      expect(find.text('Why this issue type?'), findsNothing);
    });

    testWidgets('rule: "Keyword match" label and the fixed explanation', (
      tester,
    ) async {
      await pump(tester, classificationSource: 'rule');
      expect(find.text('Keyword match'), findsOneWidget);
      expect(find.text('Based on'), findsNothing);
      expect(find.text('AI classification'), findsNothing);
      expect(find.text('Keyword rules'), findsNothing);
      expect(find.text(ruleText), findsOneWidget);
    });

    testWidgets('no source: "Based on" label and no section', (tester) async {
      await pump(tester);
      expect(find.text('Based on'), findsOneWidget);
      expect(find.text('AI classification'), findsNothing);
      expect(find.text('Keyword match'), findsNothing);
      expect(find.text('Why this issue type?'), findsNothing);
    });

    testWidgets('confidence word is a coloured chip', (tester) async {
      for (final (level, word, bg) in [
        ('high', 'High', AppColors.resolvedBg),
        ('medium', 'Medium', AppColors.newBg),
        ('low', 'Low', AppColors.closedBg),
      ]) {
        await pump(tester, confidence: level);
        final chip = tester.widget<Container>(
          find
              .ancestor(of: find.text(word), matching: find.byType(Container))
              .first,
        );
        expect((chip.decoration as BoxDecoration).color, bg);
      }
    });
  });

  group('kbStep is not shown', () {
    testWidgets('no "TM step" caption, with or without kbStep', (tester) async {
      await pump(tester, kbSteps: const [1, null, 4]);
      expect(find.textContaining('TM step'), findsNothing);
      await pump(tester);
      expect(find.textContaining('TM step'), findsNothing);
    });
  });
  group('other TM procedure steps', () {
    const other = <KbStepRef>[
      (number: 2, text: 'Check the second thing: with extra detail after it'),
      (number: 4, text: 'Replace the fourth part - then test again'),
    ];
    const title = 'Other TM Procedure Steps (2)';
    const subtitle = 'Not included in this checklist. Shown for reference.';

    testWidgets('hidden when otherSteps is empty', (tester) async {
      await pump(tester, kbSteps: const [1, 3, 5]);
      expect(find.textContaining('Other TM Procedure Steps'), findsNothing);
      expect(find.byKey(const ValueKey('other-steps-section')), findsNothing);
    });

    testWidgets('collapsed by default, with the count and subtitle', (
      tester,
    ) async {
      await pump(tester, kbSteps: const [1, 3, 5], otherSteps: other);
      expect(find.text(title), findsOneWidget);
      expect(find.text(subtitle), findsOneWidget);
      expect(find.text('Check the second thing'), findsNothing);
      expect(find.text('Replace the fourth part'), findsNothing);
    });

    testWidgets('expands and collapses; full text, no numbers', (tester) async {
      await pump(tester, kbSteps: const [1, 3, 5], otherSteps: other);
      await tester.ensureVisible(find.text(title));
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();

      // The full knowledge-base text, with no step number in front.
      expect(
        find.text('Check the second thing: with extra detail after it'),
        findsOneWidget,
      );
      expect(
        find.text('Replace the fourth part - then test again'),
        findsOneWidget,
      );
      expect(find.textContaining('2.'), findsNothing);
      expect(find.textContaining('4.'), findsNothing);

      // Grey body text.
      final style = tester
          .widget<Text>(
            find.text('Check the second thing: with extra detail after it'),
          )
          .style!;
      expect(style.color, AppColors.inkMuted);

      final section = find.byKey(const ValueKey('other-steps-section'));
      // No checkbox; one divider above each step.
      expect(
        find.descendant(of: section, matching: find.byType(Checkbox)),
        findsNothing,
      );
      expect(
        find.descendant(of: section, matching: find.byType(Divider)),
        findsNWidgets(2),
      );

      // Knowledge-base order.
      expect(
        tester
            .getTopLeft(
              find.text('Check the second thing: with extra detail after it'),
            )
            .dy,
        lessThan(
          tester
              .getTopLeft(
                find.text('Replace the fourth part - then test again'),
              )
              .dy,
        ),
      );

      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(
        find.text('Check the second thing: with extra detail after it'),
        findsNothing,
      );
      expect(
        find.descendant(of: section, matching: find.byType(Divider)),
        findsNothing,
      );
    });
    testWidgets('sits after the last checklist item', (tester) async {
      await pump(tester, kbSteps: const [1, 3, 5], otherSteps: other);
      final lastItem = tester.getTopLeft(find.text('Step 3')).dy;
      final section = tester.getTopLeft(find.text(title)).dy;
      expect(section, greaterThan(lastItem));
    });

    testWidgets('progress and the ready button count only the items', (
      tester,
    ) async {
      await pump(
        tester,
        kbSteps: const [1, 3, 5],
        otherSteps: other,
        done: const [true, false, false],
      );
      expect(find.text('1 of 3 (33%)'), findsOneWidget);
      expect(find.text('Ticket Ready for Report'), findsNothing);

      await pump(
        tester,
        kbSteps: const [1, 3, 5],
        otherSteps: other,
        done: const [true, true, true],
      );
      expect(find.text('3 of 3 (100%)'), findsOneWidget);
      expect(find.text('Ticket Ready for Report'), findsOneWidget);
    });
  });
  group('fallback banner', () {
    testWidgets('shown above the first item, below the safety notes', (
      tester,
    ) async {
      await pump(tester, fromKnowledgeBase: true);

      expect(find.text(_fallbackTitle), findsOneWidget);
      expect(find.text(_fallbackBody), findsOneWidget);
      final card = tester.getTopLeft(find.text('Based on')).dy;
      final safety = tester.getTopLeft(find.text('Safety Notes')).dy;
      final banner = tester.getTopLeft(find.text(_fallbackTitle)).dy;
      final firstItem = tester.getTopLeft(find.text('Step 1')).dy;
      expect(card, lessThan(safety));
      expect(safety, lessThan(banner));
      expect(banner, lessThan(firstItem));
    });

    testWidgets('is an amber warning with an icon', (tester) async {
      await pump(tester, fromKnowledgeBase: true);
      const key = ValueKey('ai-unavailable-banner');
      final box = tester.widget<Container>(find.byKey(key));
      expect((box.decoration as BoxDecoration).color, AppColors.newBg);
      expect(
        find.descendant(
          of: find.byKey(key),
          matching: find.byIcon(Icons.warning_amber_rounded),
        ),
        findsOneWidget,
      );
      final title = tester.widget<Text>(find.text(_fallbackTitle));
      expect(title.style!.fontWeight, FontWeight.w600);
    });

    testWidgets('shown without safety notes too', (tester) async {
      await pump(tester, fromKnowledgeBase: true, safetyNotes: const []);
      expect(find.text(_fallbackTitle), findsOneWidget);
    });

    testWidgets('not shown for an AI checklist', (tester) async {
      await pump(tester);
      expect(find.text(_fallbackTitle), findsNothing);
      expect(find.text(_fallbackBody), findsNothing);
      expect(find.text('Inform the customer first'), findsOneWidget);
    });
  });
  group('safety notes card', () {
    const key = ValueKey('safety-notes-card');

    testWidgets('a plain white card: no bar or tint, dark bullet text', (
      tester,
    ) async {
      await pump(tester);

      final card = tester.widget<Container>(find.byKey(key));
      final decoration = card.decoration! as BoxDecoration;
      expect(decoration.color, AppColors.surfaceCard);
      expect(decoration.borderRadius, AppRadius.brLg);
      expect(decoration.boxShadow, AppShadows.card);
      expect(decoration.border, isNull);

      // The card's own box is the only decoration: no accent bar inside it.
      expect(
        find.descendant(
          of: find.byKey(key),
          matching: find.byType(DecoratedBox),
        ),
        findsOneWidget,
      );

      final note = tester.widget<Text>(find.text('Inform the customer first'));
      expect(note.style!.color, AppColors.ink);
      expect(find.text('\u2022'), findsOneWidget);
      expect(find.text('Safety Notes'), findsOneWidget);
    });

    testWidgets('no card when there are no notes', (tester) async {
      await pump(tester, safetyNotes: const []);

      expect(find.byKey(key), findsNothing);
      expect(find.text('Safety Notes'), findsNothing);
    });
  });

  group('pinned bar', () {
    testWidgets('not all ticked: only Regenerate, at the bottom', (
      tester,
    ) async {
      var taps = 0;
      await pump(tester, onGenerate: () => taps++);

      expect(find.text('Ticket Ready for Report'), findsNothing);
      final button = find.text('Regenerate Checklist');
      expect(
        find.ancestor(of: button, matching: find.byType(ListView)),
        findsNothing,
      );
      expect(tester.getCenter(button).dy, greaterThan(1500));
      await tester.tap(button);
      expect(taps, 1);
    });

    testWidgets('all ticked: Ready above Regenerate, list ends above them', (
      tester,
    ) async {
      var ready = 0;
      await pump(
        tester,
        done: const [true, true, true],
        onReady: () => ready++,
      );

      final readyText = find.text('Ticket Ready for Report');
      final regenerate = find.text('Regenerate Checklist');
      expect(
        tester.getCenter(readyText).dy,
        lessThan(tester.getCenter(regenerate).dy),
      );
      expect(
        tester.getBottomLeft(find.byType(ListView)).dy,
        lessThan(tester.getTopLeft(readyText).dy),
      );
      await tester.tap(readyText);
      expect(ready, 1);
    });

    testWidgets('generating: disabled, with the hint under the button', (
      tester,
    ) async {
      var taps = 0;
      await pump(
        tester,
        isGenerating: true,
        showSlowHint: true,
        onGenerate: () => taps++,
      );

      final button = find.text('Generating...');
      await tester.tap(button);
      expect(taps, 0);
      final hint = find.textContaining('Still working');
      expect(
        tester.getTopLeft(hint).dy,
        greaterThan(tester.getBottomLeft(button).dy),
      );
    });

    testWidgets('no checklist yet: the empty state and no bar', (tester) async {
      await pump(tester, count: 0, done: const []);

      expect(find.text('No checklist yet'), findsOneWidget);
      expect(find.text('Generate AI Checklist'), findsOneWidget);
      expect(find.text('Regenerate Checklist'), findsNothing);
    });

    testWidgets('a long list can be scrolled to its last item', (tester) async {
      await pump(tester, count: 12, done: List.filled(12, true));

      await tester.scrollUntilVisible(find.text('Detail 12'), 300);
      await tester.drag(find.byType(ListView), const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(
        tester
            .getBottomLeft(find.byKey(const ValueKey('checklist-item-11')))
            .dy,
        lessThanOrEqualTo(
          tester.getTopLeft(find.text('Ticket Ready for Report')).dy,
        ),
      );
    });
  });

  group('ticked items', () {
    BoxDecoration card(WidgetTester tester, int i) {
      final box = tester.widget<Container>(
        find
            .descendant(
              of: find.byKey(ValueKey('checklist-item-$i')),
              matching: find.byType(Container),
            )
            .first,
      );
      return box.decoration! as BoxDecoration;
    }

    testWidgets('struck through with muted text; the card is unchanged', (
      tester,
    ) async {
      await pump(tester, done: const [true, false, false]);

      final ticked = tester.widget<Text>(find.text('Step 1')).style!;
      final open = tester.widget<Text>(find.text('Step 2')).style!;
      expect(ticked.decoration, TextDecoration.lineThrough);
      expect(ticked.color, AppColors.inkFaint);
      expect(open.decoration, isNot(TextDecoration.lineThrough));
      expect(open.color, AppColors.ink);

      for (final i in [0, 1]) {
        expect(card(tester, i).color, AppColors.surfaceCard);
        expect(card(tester, i).boxShadow, AppShadows.card);
        expect(card(tester, i).border, isNull);
      }
    });

    testWidgets('the checkbox tap area stays 44 px', (tester) async {
      await pump(tester);
      final tap = find.descendant(
        of: find.byKey(const ValueKey('checklist-item-0')),
        matching: find.byType(InkWell),
      );
      expect(tester.getSize(tap), const Size(44, 44));
    });
  });

  group('checklist made from the TM documents', () {
    const evidence = 'hidden evidence words from the page';
    List<Map<String, dynamic>> ragItems() => [
      {
        'title': 'Replace the cable',
        'detail': 'Replace the optical cable.',
        'expected': 'LINK light turns white',
        'ifFailed': 'Repair the wiring',
        'source': 'TM Training Deck, p. 62',
        'evidence': evidence,
      },
      {
        'title': 'Escalate if not solved',
        'detail': 'Escalate to the TM technical team.',
        'source': 'TMAssist system rule',
      },
    ];

    List<Map<String, dynamic>> oldItems() => [
      {
        'title': 'Old step',
        'detail': 'Old detail',
        'priority': 'Medium',
        'estimatedTime': '7 mins',
      },
    ];

    testWidgets('an item with a source shows expected, if not and the source', (
      tester,
    ) async {
      await pump(
        tester,
        items: ragItems(),
        done: const [false, false],
        isRag: true,
        ragProblem: 'No signal',
      );

      expect(find.text('Replace the cable'), findsOneWidget);
      expect(find.text('Replace the optical cable.'), findsOneWidget);
      expect(find.text('Expected: LINK light turns white'), findsOneWidget);
      expect(find.text('If not: Repair the wiring'), findsOneWidget);
      expect(find.text('TM Training Deck, p. 62'), findsOneWidget);
      expect(find.byIcon(Icons.description_outlined), findsOneWidget);

      // The system rule has the settings icon, and no expected or if-not line.
      expect(find.text('TMAssist system rule'), findsOneWidget);
      expect(find.byIcon(Icons.settings_outlined), findsOneWidget);

      // No priority pill and no time on these items; evidence is never shown.
      expect(find.text('High'), findsNothing);
      expect(find.text('Medium'), findsNothing);
      expect(find.text('Low'), findsNothing);
      expect(find.byIcon(Icons.access_time_rounded), findsNothing);
      expect(find.textContaining('hidden evidence'), findsNothing);
      expect(find.textContaining('D62'), findsNothing);
    });

    testWidgets('an item without a source looks as it always did', (
      tester,
    ) async {
      await pump(tester, items: oldItems(), done: const [false]);

      expect(find.text('Old step'), findsOneWidget);
      expect(find.text('Old detail'), findsOneWidget);
      expect(find.text('Medium'), findsOneWidget); // the priority pill
      expect(find.text('7 mins'), findsOneWidget);
      expect(find.byIcon(Icons.access_time_rounded), findsOneWidget);
      expect(find.byIcon(Icons.description_outlined), findsNothing);
      expect(find.byIcon(Icons.settings_outlined), findsNothing);
      expect(find.textContaining('Expected:'), findsNothing);
      expect(find.textContaining('If not:'), findsNothing);
    });

    testWidgets('the card shows the problem, with no confidence or why', (
      tester,
    ) async {
      await pump(
        tester,
        items: ragItems(),
        done: const [false, false],
        isRag: true,
        ragProblem: 'No signal',
        classificationSource: 'rule',
      );
      expect(find.text('Generated by AI from TM documents'), findsOneWidget);
      expect(find.text('No signal'), findsOneWidget);
      expect(find.text('Confidence'), findsNothing);
      expect(find.text('Why this issue type?'), findsNothing);
      expect(find.text('Keyword match'), findsNothing);
    });

    testWidgets('documents that do not cover the problem say so', (
      tester,
    ) async {
      await pump(
        tester,
        items: ragItems(),
        done: const [false, false],
        isRag: true,
        ragProblem: 'No matching TM procedure found',
        ragCovered: false,
      );
      expect(find.text('TM documents checked'), findsOneWidget);
      expect(find.text('Generated by AI from TM documents'), findsNothing);
    });

    testWidgets('other steps stay hidden', (tester) async {
      await pump(
        tester,
        items: ragItems(),
        done: const [false, false],
        isRag: true,
        ragProblem: 'No signal',
        otherSteps: const [(number: 3, text: 'Some other step')],
      );
      expect(find.textContaining('Other TM Procedure Steps'), findsNothing);
    });

    testWidgets(
      '"General practice" under Safety Notes on a RAG checklist only',
      (tester) async {
        const note = 'Never look into a fibre end-face';

        await pump(
          tester,
          items: ragItems(),
          done: const [false, false],
          isRag: true,
          ragProblem: 'No signal',
          safetyNotes: const [note],
        );
        expect(find.text('Safety Notes'), findsOneWidget);
        expect(find.text(note), findsOneWidget);
        expect(find.text('General practice'), findsOneWidget);
        expect(find.text('Reviewed by TM collaborator'), findsNothing);

        // A fallback checklist (the knowledge base) looks as it always did.
        await pump(
          tester,
          items: oldItems(),
          done: const [false],
          fromKnowledgeBase: true,
          safetyNotes: const [note],
        );
        expect(find.text('Safety Notes'), findsOneWidget);
        expect(find.text(note), findsOneWidget);
        expect(find.text('General practice'), findsNothing);

        // So does an AI checklist of the earlier pipeline.
        await pump(
          tester,
          items: oldItems(),
          done: const [false],
          safetyNotes: const [note],
        );
        expect(find.text('General practice'), findsNothing);
      },
    );

    group('source sheet', () {
      const page = 'TM Training Deck, p. 62';
      const pageText = 'Optical Cable connected to ONU faulty, try replace';

      testWidgets('tapping a TM source opens the page text, without a tick', (
        tester,
      ) async {
        final asked = <String>[];
        final ticks = <int>[];
        await pump(
          tester,
          items: ragItems(),
          done: const [false, false],
          isRag: true,
          ragProblem: 'No signal',
          loadPageText: (source) async {
            asked.add(source);
            return source == page ? pageText : null;
          },
          onToggle: (i, _) => ticks.add(i),
        );

        // The source line is a tap target at least 44 px high.
        final tap = find.ancestor(
          of: find.text(page),
          matching: find.byType(InkWell),
        );
        expect(tap, findsOneWidget);
        expect(tester.getSize(tap).height, greaterThanOrEqualTo(44));
        expect(find.text('Quote Used for This Step'), findsNothing);

        await tester.tap(find.text(page));
        await tester.pumpAndSettle();

        expect(asked, [page]);
        expect(
          find.byKey(const ValueKey('source-sheet-title')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('source-sheet-title')))
              .data,
          page,
        );
        expect(find.text(pageText), findsOneWidget);
        // The step's own fields are passed to the sheet (the item card shows
        // the title too, so it is found twice).
        expect(find.text('This Step'), findsOneWidget);
        expect(find.text('Replace the cable'), findsNWidgets(2));
        expect(find.text('What you should see'), findsOneWidget);
        expect(find.text('If it fails'), findsOneWidget);
        // The quote is under "Where This Came From", closed at first.
        expect(find.text('Where This Came From'), findsOneWidget);
        expect(find.text('Quote Used for This Step'), findsNothing);
        await tester.tap(find.text('Where This Came From'));
        await tester.pumpAndSettle();
        expect(find.text('Quote Used for This Step'), findsOneWidget);
        expect(ticks, isEmpty);

        // Closing the sheet leaves the checklist as it was.
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.text('Quote Used for This Step'), findsNothing);
        expect(ticks, isEmpty);
      });

      testWidgets('a page that is not found says so', (tester) async {
        await pump(
          tester,
          items: ragItems(),
          done: const [false, false],
          isRag: true,
          ragProblem: 'No signal',
          loadPageText: (_) async => null,
        );
        await tester.tap(find.text(page));
        await tester.pumpAndSettle();
        expect(find.text('Page Text Not Available'), findsOneWidget);
        expect(find.text('Quote Used for This Step'), findsOneWidget);
      });

      testWidgets('a loader that throws also says so', (tester) async {
        await pump(
          tester,
          items: ragItems(),
          done: const [false, false],
          isRag: true,
          ragProblem: 'No signal',
          loadPageText: (_) async => throw StateError('no file'),
        );
        await tester.tap(find.text(page));
        await tester.pumpAndSettle();
        expect(find.text('Page Text Not Available'), findsOneWidget);
      });

      testWidgets('the system rule source is not tappable', (tester) async {
        var asked = 0;
        await pump(
          tester,
          items: ragItems(),
          done: const [false, false],
          isRag: true,
          ragProblem: 'No signal',
          loadPageText: (_) async {
            asked++;
            return 'x';
          },
        );
        expect(find.text('TMAssist system rule'), findsOneWidget);
        expect(
          find.ancestor(
            of: find.text('TMAssist system rule'),
            matching: find.byType(InkWell),
          ),
          findsNothing,
        );
        await tester.tap(find.text('TMAssist system rule'));
        await tester.pumpAndSettle();
        expect(asked, 0);
        expect(find.text('Quote Used for This Step'), findsNothing);
      });

      testWidgets('an item without a source has no source line to tap', (
        tester,
      ) async {
        await pump(tester, items: oldItems(), done: const [false]);
        expect(find.text('7 mins'), findsOneWidget);
        expect(
          find.ancestor(
            of: find.text('7 mins'),
            matching: find.byType(InkWell),
          ),
          findsNothing,
        );
      });
    });
  });

  group('safetyNotesForChecklist', () {
    final fiber = ChecklistService.safetyNotesFor('fiber_loss');
    final general = ChecklistService.safetyNotesFor('general');

    test('the two entries really have different notes', () {
      expect(fiber, isNotEmpty);
      expect(general, isNotEmpty);
      expect(general, isNot(fiber));
    });

    test('a RAG result that is not covered gets the general notes', () {
      expect(
        safetyNotesForChecklist(
          detectedSubcategory: 'fiber_loss',
          isRag: true,
          ragCovered: false,
        ),
        general,
      );
      // Also when no fault type was saved.
      expect(
        safetyNotesForChecklist(
          detectedSubcategory: '',
          isRag: true,
          ragCovered: false,
        ),
        general,
      );
    });

    test('a covered RAG result keeps the notes of its fault type', () {
      expect(
        safetyNotesForChecklist(
          detectedSubcategory: 'fiber_loss',
          isRag: true,
          ragCovered: true,
        ),
        fiber,
      );
    });

    test(
      'only an exact false counts: missing, null or other values keep them',
      () {
        for (final covered in [null, 'false', 0, 'no']) {
          expect(
            safetyNotesForChecklist(
              detectedSubcategory: 'fiber_loss',
              isRag: true,
              ragCovered: covered,
            ),
            fiber,
            reason: 'ragCovered = $covered',
          );
        }
      },
    );

    test('the backup and the earlier checklists keep their notes', () {
      // Not RAG (a knowledge-base backup or an AI checklist), even with a
      // leftover false.
      for (final covered in [false, true, null]) {
        expect(
          safetyNotesForChecklist(
            detectedSubcategory: 'fiber_loss',
            isRag: false,
            ragCovered: covered,
          ),
          fiber,
        );
      }
      expect(
        safetyNotesForChecklist(
          detectedSubcategory: '',
          isRag: false,
          ragCovered: null,
        ),
        isEmpty,
      );
    });
  });
}
