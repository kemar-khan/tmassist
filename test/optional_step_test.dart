import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signature/signature.dart';
import 'package:tmassist/features/technician/checklist_screen.dart';
import 'package:tmassist/features/technician/report_screen.dart';
import 'package:tmassist/features/technician/ticket_detail_screen.dart';
import 'package:tmassist/utils/checklist_summary.dart';
import 'package:tmassist/utils/checklist_toggle.dart';
import 'package:tmassist/utils/optional_step.dart';
import 'package:tmassist/utils/rag_logic.dart';
import 'package:tmassist/utils/report_draft.dart';

const _supervisor = 'If not solved, inform your supervisor';
const _message = 'Complete all required steps to generate the report.';

/// The fixed steps exactly as the app saves them.
final _noMatch = noMatchChecklist(const []).items;
final _diagnose = _noMatch.first;
final _escalate = _noMatch.last;

List<Map<String, dynamic>> _items() => [
  for (var i = 1; i <= 3; i++)
    {'title': 'Step $i', 'detail': 'Detail $i', 'source': 'Page $i'},
  Map<String, dynamic>.from(_escalate),
];

Map<String, dynamic> _data(List<Object?> items, List<Object?> done) => {
  'checklistItems': items,
  'checklistDone': done,
};

void main() {
  group('the rule', () {
    test('only the supervisor step is optional', () {
      expect(isOptionalStep(_escalate), isTrue);
      expect(isOptionalStep(_diagnose), isFalse);
      expect(_diagnose['source'], _escalate['source']);
      expect(isOptionalStep({'title': _supervisor}), isFalse);
      expect(isOptionalStep(null), isFalse);
      expect(isOptionalStep('text'), isFalse);
    });

    test('the backup checklist has no optional step', () {
      expect(
        isOptionalStep({'title': _supervisor, 'detail': 'x', 'kbStep': 1}),
        isFalse,
      );
    });
  });

  group('gate and counts', () {
    test('the report opens once the required steps are ticked', () {
      final items = _items();
      expect(checklistComplete(_data(items, [true, true, true])), isTrue);
      expect(
        checklistComplete(_data(items, [true, true, true, false])),
        isTrue,
      );
      expect(
        checklistComplete(_data(items, [true, true, false, true])),
        isFalse,
      );
    });

    test('no match: Diagnose on site is still required', () {
      expect(checklistComplete(_data(_noMatch, [false, true])), isFalse);
      expect(checklistComplete(_data(_noMatch, [true, false])), isTrue);
      expect(checklistCounts(_data(_noMatch, [true, true])), (
        done: 1,
        total: 1,
      ));
    });

    test('only the optional step: nothing to tick or count', () {
      final data = _data([_escalate], [false]);
      expect(checklistComplete(data), isTrue);
      expect(checklistCounts(data), (done: 0, total: 0));
    });

    test('the optional step is in neither number', () {
      final items = _items();
      expect(checklistCounts(_data(items, [true, true, true, true])), (
        done: 3,
        total: 3,
      ));
      expect(checklistCounts(_data(items, [true, false, false, true])), (
        done: 1,
        total: 3,
      ));
      expect(requiredStepFlags(items, [true, false, true, true]), [
        true,
        false,
        true,
      ]);
      expect(requiredStepFlags(null, [true, false]), [true, false]);
      expect(requiredStepFlags(items, null), isEmpty);
    });

    test('saved reports keep their counts; 0 of 0 is not shown', () {
      expect(
        savedChecklistCounts({
          'checklistCompletedCount': 7,
          'checklistTotalCount': 7,
        }),
        (done: 7, total: 7),
      );
      expect(
        savedChecklistCounts({
          'checklistCompletedCount': 0,
          'checklistTotalCount': 0,
        }),
        isNull,
      );
    });
  });

  group('report lines', () {
    test('the optional step is listed only when ticked', () {
      final items = _items();
      expect(
        reportStepLines(items, [true, true, true, false]),
        '✓ Step 1\n✓ Step 2\n✓ Step 3',
      );
      expect(
        reportStepLines(items, [true, true, true, true]),
        '✓ Step 1\n✓ Step 2\n✓ Step 3\n✓ $_supervisor',
      );
      expect(reportStepLines([_escalate], [false]), '');
    });
  });

  group('draft', () {
    final items = _items();
    final unticked = [true, true, true, false];
    final ticked = [true, true, true, true];
    Map<String, dynamic> draft(List<bool> done) => {
      'stepsTaken': reportStepLines(items, done),
      'technicianNotes': 'note',
      'proofUrl': 'url',
      'checklistSignature': checklistSignature(items, done),
    };

    test('ticking or unticking the optional step makes it stale', () {
      expect(restoreDraft(draft(unticked), items, unticked).generated, isTrue);
      expect(restoreDraft(draft(ticked), items, ticked).generated, isTrue);

      final stale = restoreDraft(draft(unticked), items, ticked);
      expect(stale.generated, isFalse);
      expect(stale.notes, 'note');
      expect(stale.proofUrl, 'url');
      expect(restoreDraft(draft(ticked), items, unticked).generated, isFalse);
    });

    test('a draft with no step to list is still restored', () {
      final only = [_escalate];
      final restored = restoreDraft(
        {'stepsTaken': '', 'checklistSignature': checklistSignature(only, [])},
        only,
        [false],
      );
      expect(restored.generated, isTrue);
    });
  });

  group('checklist screen', () {
    Future<void> pump(
      WidgetTester tester,
      List<Map<String, dynamic>> items,
      List<bool> done,
    ) async {
      tester.view.physicalSize = const Size(420, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: ChecklistView(
            ticketTitle: 'No signal',
            category: 'Network',
            items: items,
            done: done,
            isGenerating: false,
            isRag: true,
            loadPageText: (_) async => null,
            loadPageTitle: (_) async => null,
            onToggle: (_, _) {},
            onGenerate: () {},
            onReady: () {},
          ),
        ),
      );
    }

    testWidgets('required steps ticked: 3 of 3 and ready', (tester) async {
      await pump(tester, _items(), [true, true, true, false]);
      expect(find.text('3 of 3 (100%)'), findsOneWidget);
      expect(find.text(_supervisor), findsOneWidget);
      expect(find.text('Ticket Ready for Report'), findsOneWidget);
    });

    testWidgets('ticking the optional step does not count', (tester) async {
      await pump(tester, _items(), [true, false, false, true]);
      expect(find.text('1 of 3 (33%)'), findsOneWidget);
      expect(find.text('Ticket Ready for Report'), findsNothing);
    });

    testWidgets('only the optional step: no count, ready', (tester) async {
      await pump(tester, [Map<String, dynamic>.from(_escalate)], [false]);
      expect(find.text('Required steps'), findsNothing);
      expect(find.textContaining('0 of 0'), findsNothing);
      expect(find.text('Ticket Ready for Report'), findsOneWidget);
    });
  });

  group('job details', () {
    Future<void> pump(WidgetTester tester, List<bool> done) async {
      tester.view.physicalSize = const Size(420, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: TechJobDetailView(
            ticketId: 'abc123',
            status: 'IN_PROGRESS',
            title: 'No internet',
            description: 'Down since morning.',
            category: 'Network',
            address: '1 Jalan Satu',
            customerName: 'Aina',
            attachmentUrl: '',
            createdAt: DateTime(2026, 11, 30),
            updatedAt: null,
            assignedAt: null,
            checklistItems: _items(),
            checklistDone: done,
            isUpdating: false,
            onStartJob: () {},
            onOpenChecklist: () {},
            onOpenReport: () {},
          ),
        ),
      );
    }

    const helper = 'Complete the checklist to unlock the report.';

    testWidgets('the report unlocks without the optional step', (tester) async {
      await pump(tester, [true, true, true, false]);
      expect(find.text(helper), findsNothing);
    });

    testWidgets('a required step left keeps it locked', (tester) async {
      await pump(tester, [true, true, false, true]);
      expect(find.text(helper), findsOneWidget);
    });
  });

  group('report screen', () {
    Future<void> pump(
      WidgetTester tester, {
      required ReportStage stage,
      required bool canGenerate,
    }) async {
      tester.view.physicalSize = const Size(420, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final notes = TextEditingController();
      final signature = SignatureController();
      addTearDown(notes.dispose);
      addTearDown(signature.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ServiceReportView(
            stage: stage,
            issueSummary: 'No signal',
            stepsTaken: '',
            notesController: notes,
            savedNotes: '',
            proofUrl: '',
            canGenerate: canGenerate,
            isGenerating: false,
            isSubmitting: false,
            isExporting: false,
            isUploadingProof: false,
            signatureController: signature,
            technicianSignature: null,
            technicianName: '',
            technicianSignedAt: null,
            supervisorComments: '',
            supervisorSignature: null,
            supervisorName: '',
            supervisorSignedAt: null,
            onGenerate: () {},
            onUploadProof: () {},
            onRemoveProof: () {},
            onSubmit: () {},
            onExport: () {},
          ),
        ),
      );
    }

    testWidgets('the message asks for the required steps', (tester) async {
      await pump(tester, stage: ReportStage.before, canGenerate: false);
      expect(find.text(_message), findsOneWidget);
      expect(find.text('No steps recorded.'), findsNothing);
    });

    testWidgets('generated with no step to list', (tester) async {
      await pump(tester, stage: ReportStage.generated, canGenerate: true);
      expect(find.text('No steps recorded.'), findsOneWidget);
    });
  });
}
