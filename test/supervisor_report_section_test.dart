import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signature/signature.dart';
import 'package:tmassist/core/config/timeouts.dart';
import 'package:tmassist/core/theme/app_theme.dart';
import 'package:tmassist/features/supervisor/ticket_detail_screen.dart';

/// A 1x1 PNG.
const _signature =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
    '60e6kgAAAABJRU5ErkJggg==';

const _unsigned = <String, dynamic>{'issueSummary': 'No internet'};

void main() {
  late TextEditingController comment;
  late SignatureController signature;

  setUp(() {
    comment = TextEditingController();
    signature = SignatureController();
  });

  tearDown(() {
    comment.dispose();
    signature.dispose();
  });

  SupervisorTicketDetailView view({
    Map<String, dynamic>? report,
    bool loading = false,
    bool refreshing = false,
    Object? error,
    VoidCallback? onRetry,
  }) => SupervisorTicketDetailView(
    ticketId: 'abc123',
    status: 'CLOSED',
    title: 'No internet',
    description: 'Down since morning.',
    category: 'Network',
    address: '1 Jalan Satu',
    customerName: 'Aina',
    technicianName: 'Ali',
    technicianId: 't1',
    assignmentType: 'AUTO',
    assignmentNote: '',
    createdAt: DateTime(2026, 11, 30),
    updatedAt: null,
    report: report,
    reportLoading: loading,
    reportRefreshing: refreshing,
    reportError: error,
    onRetryReport: onRetry,
    commentController: comment,
    signatureController: signature,
    isSigning: false,
    isSavingComment: false,
    onAssign: () {},
    onSaveComment: () {},
    onSignOff: () {},
    onExport: () {},
  );

  Future<void> pump(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(420, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: child));
  }

  testWidgets('a reload of a closed ticket shows a spinner', (tester) async {
    await pump(tester, view(report: _unsigned, refreshing: true));

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Closed without sign-off'), findsNothing);
    expect(find.text('Supervisor Comments'), findsNothing);
    expect(find.text('Export Report as PDF'), findsNothing);
  });

  testWidgets('a signed report shows the sign-off', (tester) async {
    await pump(
      tester,
      view(report: {..._unsigned, 'supervisorSignature': _signature}),
    );

    expect(find.text('Supervisor Sign-off'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Closed without sign-off'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('an old unsigned closed ticket says so', (tester) async {
    await pump(tester, view(report: _unsigned));

    expect(find.text('Closed without sign-off'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  /// The loader feeding the view, as the screen does it.
  Widget loaded(Future<Map<String, dynamic>?> Function() load) => ReportLoader(
    load: load,
    builder: (context, report, refreshing, error, retry) => view(
      report: report,
      loading: refreshing && report == null,
      refreshing: refreshing,
      error: error,
      onRetry: retry,
    ),
  );

  const message = 'Could not load the report. Please try again.';

  testWidgets('a failed load shows an error and can be retried', (
    tester,
  ) async {
    var calls = 0;
    await pump(
      tester,
      loaded(() async {
        if (++calls == 1) throw Exception('no network');
        return {..._unsigned, 'supervisorSignature': _signature};
      }),
    );
    await tester.pumpAndSettle();

    expect(find.text(message), findsOneWidget);
    expect(find.text('Closed without sign-off'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.tap(find.text('Try Again'));
    await tester.pumpAndSettle();

    expect(calls, 2);
    expect(find.text(message), findsNothing);
    expect(find.text('Supervisor Sign-off'), findsOneWidget);
  });

  testWidgets('a load that never ends stops spinning', (tester) async {
    await pump(tester, loaded(() => Completer<Map<String, dynamic>?>().future));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pump(Timeouts.reportLoad);
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text(message), findsOneWidget);
    expect(find.text('Try Again'), findsOneWidget);
  });
}
