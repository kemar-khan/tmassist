import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show ClientException;
import 'package:tmassist/core/services/rag_checklist_service.dart';
import 'package:tmassist/features/technician/checklist_screen.dart';
import 'package:tmassist/utils/checklist_toggle.dart';
import 'package:tmassist/utils/failed_checklist.dart';
import 'package:tmassist/utils/optional_step.dart';

const _busy = 'The AI service is busy. Please try again.';
const _offline =
    'No internet connection. Please check your connection and try again.';
const _title = 'Checklist could not be generated';

const _ragItems = <Map<String, Object>>[
  {'title': 'Replace the cable', 'detail': 'Replace it.', 'source': 'Page 1'},
];

void main() {
  group('the reason', () {
    test('no internet', () {
      for (final error in [
        const SocketException('Failed host lookup'),
        ClientException('Connection failed'),
      ]) {
        expect(failureSource(error), checklistOffline);
      }
      expect(failedChecklistText(checklistOffline), _offline);
    });

    test('busy, timeout, daily limit or anything else', () {
      for (final error in [
        const RagHttpException(503),
        const RagHttpException(429),
        TimeoutException('slow'),
        const FormatException('bad answer'),
        StateError('x'),
      ]) {
        expect(failureSource(error), checklistUnavailable);
      }
      expect(failedChecklistText(checklistUnavailable), _busy);
    });
  });

  group('the two system steps', () {
    final items = failedChecklistItems();

    test('titles and source, with no claim about the TM documents', () {
      expect(
        [for (final i in items) i['title']],
        ['Diagnose on site', 'If not solved, inform your supervisor'],
      );
      expect({for (final i in items) i['source']}, {'TMAssist system rule'});
      expect(
        items.first['detail'],
        'Diagnose the problem on site and write what you find in the report '
        'notes.',
      );
      expect(items.toString(), isNot(contains('TM documents')));
      expect(items.any((i) => i.containsKey('kbStep')), isFalse);
    });

    test('the report opens once "Diagnose on site" is ticked', () {
      expect(isOptionalStep(items.first), isFalse);
      expect(isOptionalStep(items.last), isTrue);
      expect(
        checklistComplete({
          'checklistItems': items,
          'checklistDone': [true, false],
        }),
        isTrue,
      );
    });
  });

  group('generating', () {
    List<Map<String, Object>>? saved;
    String? savedReason;

    setUp(() {
      saved = null;
      savedReason = null;
    });

    /// [reason] is what the service reports when its RAG call failed: it then
    /// returns the two steps instead of throwing.
    Future<ChecklistMessage> run({
      bool hasExisting = false,
      bool retrying = false,
      String? reason,
      Object? error,
    }) => runChecklistGeneration(
      hasExisting: hasExisting,
      retrying: retrying,
      generate: () async {
        if (error != null) throw error;
        return reason == null ? _ragItems : failedChecklistItems();
      },
      usedFallback: () => reason != null,
      failure: () => reason,
      save: (items, failure) async {
        saved = items;
        savedReason = failure;
      },
    );

    test('a first failure saves the steps and the reason', () async {
      for (final (reason, text) in [
        (checklistOffline, _offline),
        (checklistUnavailable, _busy),
      ]) {
        final message = await run(reason: reason);
        expect(message.text, text);
        expect(savedReason, reason);
        expect(saved, failedChecklistItems());
      }
    });

    test('the screen time limit counts as a failure', () async {
      final message = await run(error: TimeoutException('60 s'));
      expect(message.text, _busy);
      expect(savedReason, checklistUnavailable);
      expect(saved, failedChecklistItems());
    });

    test('Try Again that works replaces the steps', () async {
      final message = await run(hasExisting: true, retrying: true);
      expect(message, checklistGenerated);
      expect(saved, _ragItems);
      expect(savedReason, isNull);
    });

    test('Try Again that fails writes nothing and says why', () async {
      final a = await run(
        hasExisting: true,
        retrying: true,
        reason: checklistOffline,
      );
      expect(a.text, _offline);
      final b = await run(
        hasExisting: true,
        retrying: true,
        error: TimeoutException('60 s'),
      );
      expect(b.text, _busy);
      expect(saved, isNull);
    });

    test('regenerating a checklist that fails keeps it', () async {
      final message = await run(
        hasExisting: true,
        reason: checklistUnavailable,
      );
      expect(message, checklistKeptAiUnavailable);
      expect(saved, isNull);
    });
  });

  group('the screen', () {
    Future<void> pump(
      WidgetTester tester, {
      required String failure,
      List<bool> done = const [false, false],
      bool isGenerating = false,
      VoidCallback? onGenerate,
      double textScale = 1,
      Size size = const Size(420, 1600),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: ChecklistView(
            ticketTitle: 'No signal',
            category: 'Network',
            items: failedChecklistItems(),
            done: done,
            isGenerating: isGenerating,
            failure: failure,
            loadPageText: (_) async => null,
            loadPageTitle: (_) async => null,
            onToggle: (_, _) {},
            onGenerate: onGenerate ?? () {},
            onReady: () {},
          ),
        ),
      );
    }

    testWidgets('busy: the message, the steps, the notes and Try Again', (
      tester,
    ) async {
      var taps = 0;
      await pump(
        tester,
        failure: checklistUnavailable,
        onGenerate: () => taps++,
      );

      expect(find.text(_title), findsOneWidget);
      expect(find.text(_busy), findsOneWidget);
      expect(find.text(_offline), findsNothing);
      expect(find.text('Diagnose on site'), findsOneWidget);
      expect(
        find.text('If not solved, inform your supervisor'),
        findsOneWidget,
      );
      expect(find.text(checklistSafetyNotes.first), findsOneWidget);
      expect(find.textContaining('No matching TM procedure'), findsNothing);
      expect(find.textContaining('backup checklist'), findsNothing);
      expect(find.text('Regenerate Checklist'), findsNothing);
      expect(find.text('Ticket Ready for Report'), findsNothing);
      expect(find.text('0 of 1 (0%)'), findsOneWidget);

      await tester.tap(find.text('Try Again'));
      expect(taps, 1);
    });

    testWidgets('no internet says so instead', (tester) async {
      await pump(tester, failure: checklistOffline);
      expect(find.text(_offline), findsOneWidget);
      expect(find.text(_busy), findsNothing);
    });

    testWidgets('"Diagnose on site" ticked: the report button', (tester) async {
      await pump(
        tester,
        failure: checklistUnavailable,
        done: const [true, false],
      );
      expect(find.text('Ticket Ready for Report'), findsOneWidget);
      expect(find.text('Regenerate Checklist'), findsNothing);
    });

    testWidgets('trying again: the button is busy and ignores taps', (
      tester,
    ) async {
      var taps = 0;
      await pump(
        tester,
        failure: checklistUnavailable,
        isGenerating: true,
        onGenerate: () => taps++,
      );
      await tester.tap(find.text('Generating...'));
      expect(taps, 0);
    });

    testWidgets('small screen with large text: no overflow', (tester) async {
      await pump(
        tester,
        failure: checklistOffline,
        done: const [true, false],
        textScale: 1.5,
        size: const Size(360, 640),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
