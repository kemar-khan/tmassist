import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signature/signature.dart';
import 'package:tmassist/features/supervisor/ticket_detail_screen.dart';
import 'package:tmassist/features/technician/ticket_detail_screen.dart';
import 'package:tmassist/widgets/info_row.dart';

/// [contactNumber] null leaves the parameter out, so the default is used.
Widget _technician(String? contactNumber) {
  final view = contactNumber == null
      ? TechJobDetailView(
          ticketId: 'abc123',
          status: 'ASSIGNED',
          title: 'No internet',
          description: 'Down since morning.',
          category: 'Network',
          address: '1 Jalan Satu',
          customerName: 'Aina',
          attachmentUrl: '',
          createdAt: DateTime(2026, 11, 30),
          updatedAt: null,
          assignedAt: null,
          checklistDone: const [],
          isUpdating: false,
          onStartJob: () {},
          onOpenChecklist: () {},
          onOpenReport: () {},
        )
      : TechJobDetailView(
          ticketId: 'abc123',
          status: 'ASSIGNED',
          title: 'No internet',
          description: 'Down since morning.',
          category: 'Network',
          address: '1 Jalan Satu',
          customerName: 'Aina',
          contactNumber: contactNumber,
          attachmentUrl: '',
          createdAt: DateTime(2026, 11, 30),
          updatedAt: null,
          assignedAt: null,
          checklistDone: const [],
          isUpdating: false,
          onStartJob: () {},
          onOpenChecklist: () {},
          onOpenReport: () {},
        );
  return MaterialApp(home: view);
}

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

  Widget supervisor(String? contactNumber) {
    SupervisorTicketDetailView build({String number = '-'}) =>
        SupervisorTicketDetailView(
          ticketId: 'abc123',
          status: 'NEW',
          title: 'No internet',
          description: 'Down since morning.',
          category: 'Network',
          address: '1 Jalan Satu',
          customerName: 'Aina',
          contactNumber: number,
          technicianName: '',
          technicianId: '',
          assignmentType: '',
          assignmentNote: '',
          createdAt: DateTime(2026, 11, 30),
          updatedAt: null,
          report: null,
          reportLoading: false,
          commentController: comment,
          signatureController: signature,
          isSigning: false,
          isSavingComment: false,
          onAssign: () {},
          onSaveComment: () {},
          onSignOff: () {},
          onExport: () {},
        );

    return MaterialApp(
      home: contactNumber == null
          ? SupervisorTicketDetailView(
              ticketId: 'abc123',
              status: 'NEW',
              title: 'No internet',
              description: 'Down since morning.',
              category: 'Network',
              address: '1 Jalan Satu',
              customerName: 'Aina',
              technicianName: '',
              technicianId: '',
              assignmentType: '',
              assignmentNote: '',
              createdAt: DateTime(2026, 11, 30),
              updatedAt: null,
              report: null,
              reportLoading: false,
              commentController: comment,
              signatureController: signature,
              isSigning: false,
              isSavingComment: false,
              onAssign: () {},
              onSaveComment: () {},
              onSignOff: () {},
              onExport: () {},
            )
          : build(number: contactNumber),
    );
  }

  Future<InfoRow> contactRow(WidgetTester tester, Widget app) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app);

    final row = find.ancestor(
      of: find.text('Contact Number'),
      matching: find.byType(InfoRow),
    );
    expect(row, findsOneWidget);

    // It sits directly between Customer Name and Ticket ID.
    final y = tester.getTopLeft(find.text('Contact Number')).dy;
    expect(y, greaterThan(tester.getTopLeft(find.text('Customer Name')).dy));
    expect(y, lessThan(tester.getTopLeft(find.text('Ticket ID')).dy));
    return tester.widget<InfoRow>(row);
  }

  final screens = <String, Widget Function(String?)>{
    'technician': _technician,
    'supervisor': supervisor,
  };

  for (final entry in screens.entries) {
    group('${entry.key} ticket details', () {
      testWidgets('shows the number', (tester) async {
        final row = await contactRow(tester, entry.value('0123456789'));
        expect(row.value, '0123456789');
        expect(row.showDivider, isTrue);
        expect(find.text('0123456789'), findsOneWidget);
      });

      testWidgets('trims surrounding spaces', (tester) async {
        final row = await contactRow(tester, entry.value('  0123456789  '));
        expect(row.value, '0123456789');
      });

      for (final (name, value) in [
        ('missing', null),
        ('empty', ''),
        ('only spaces', '   '),
      ]) {
        testWidgets('shows "-" when the number is $name', (tester) async {
          final row = await contactRow(tester, entry.value(value));
          expect(row.value, '-');
        });
      }
    });
  }
}
