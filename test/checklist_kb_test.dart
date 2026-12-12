import 'package:flutter_test/flutter_test.dart';
import 'package:tmassist/core/services/checklist_service.dart';
import 'package:tmassist/utils/checklist_kb.dart';

const sample = '''
TM Example — Field Procedures:

Common Causes:
- Something broke

Field Procedures:
1. Check the ONU LAN1 LED is white and that LAN1 connects to the PG WAN port
2. Verify the VLAN for the affected service: internet 500, IPTV 600, voice 400
3. Reboot in order: ONU, then PG, then STB (general practice)

Safety Notes:
- Changing VLAN settings causes a brief outage, so inform the customer first
- Record the original settings before changing them

Source: TM Training Centre
''';

const noSafety = '''
Title:

Field Procedures:
1. Do the first thing
2. Do the second thing
''';

void main() {
  group('safetyNotesFromKb', () {
    test('normal entry: the bullet lines, stopping at the blank line', () {
      expect(safetyNotesFromKb(sample), [
        'Changing VLAN settings causes a brief outage, so inform the customer first',
        'Record the original settings before changing them',
      ]);
    });

    test('stops at a Source line with no blank line before it', () {
      const kb = 'Safety Notes:\n- One\n- Two\nSource: x\n- Three';
      expect(safetyNotesFromKb(kb), ['One', 'Two']);
    });

    test('an entry without a safety section gives nothing', () {
      expect(safetyNotesFromKb(noSafety), isEmpty);
      expect(safetyNotesFromKb(''), isEmpty);
    });
  });

  group('field procedures and the fallback', () {
    test('numbered lines under Field Procedures, in order', () {
      expect(fieldProceduresFromKb(sample), [
        'Check the ONU LAN1 LED is white and that LAN1 connects to the PG WAN port',
        'Verify the VLAN for the affected service: internet 500, IPTV 600, voice 400',
        'Reboot in order: ONU, then PG, then STB (general practice)',
      ]);
    });

    test('short titles are action phrases of at most 8 words', () {
      expect(
        shortActionTitle(
          'Check the ONU LAN1 LED is white and that LAN1 connects to the PG WAN port',
        ),
        'Check the ONU LAN1 LED is white',
      );
      expect(
        shortActionTitle(
          'Verify the VLAN for the affected service: internet 500',
        ),
        'Verify the VLAN for the affected service',
      );
      expect(
        shortActionTitle('Reboot in order: ONU, then PG, then STB'),
        'Reboot in order',
      );
      expect(
        shortActionTitle('One two three four five six seven eight nine ten'),
        'One two three four five six seven eight',
      );
    });

    test('If/After lines become the action after the first comma', () {
      expect(
        shortActionTitle(
          'If the Power LED is off, check the ON/OFF switch and the power adapter input on the back panel',
        ),
        'Check the ON/OFF switch and power adapter input',
      );
      expect(
        shortActionTitle(
          'If LINK and AUTH are on but there is no service, call the FTC to check the service VLAN',
        ),
        'Call the FTC to check the service VLAN',
      );
      expect(
        shortActionTitle(
          'If LINK is on and AUTH is off, reconfigure the ONU authentication password and check that the ONU brand matches the OLT',
        ),
        'Reconfigure the ONU authentication password',
      );
      expect(
        shortActionTitle('After the reboot, test the connection again'),
        'Test the connection again',
      );
    });

    test('never ends on a connecting word', () {
      for (final line in [
        'Check the ONU LAN1 LED is white and that LAN1 connects to the PG WAN port',
        'If LINK is off, inspect the fibre from the fibre wall socket to the ONU for bends',
        'Confirm the light stays on but there is a fault on the line',
      ]) {
        final last = shortActionTitle(line).split(' ').last.toLowerCase();
        expect(
          const {
            'and',
            'or',
            'but',
            'the',
            'a',
            'an',
            'to',
            'on',
            'at',
            'of',
            'if',
            'there',
            'is',
            'are',
          },
          isNot(contains(last)),
          reason: line,
        );
      }
    });

    test('a normal step keeps its title', () {
      expect(
        shortActionTitle(
          'Verify the VLAN for the affected service: internet 500',
        ),
        'Verify the VLAN for the affected service',
      );
    });

    test('priority by position, detail exact, time 5 mins, max 9', () {
      final kb = [
        'Field Procedures:',
        for (var i = 1; i <= 10; i++) '$i. Step number $i here',
      ].join('\n');
      final items = fallbackChecklistFromKb(kb);
      expect(items.length, 9);
      expect(
        [for (final i in items) i['priority']],
        [
          'High',
          'High',
          'High',
          'Medium',
          'Medium',
          'Medium',
          'Low',
          'Low',
          'Low',
        ],
      );
      expect(items.first['detail'], 'Step number 1 here');
      expect(items.every((i) => i['estimatedTime'] == '5 mins'), isTrue);
    });

    void checkEntry(String subcategory) {
      final items = ChecklistService.fallbackChecklistFor(subcategory);
      expect(items, isNotEmpty, reason: subcategory);
      expect(items.length, lessThanOrEqualTo(9));
      for (final i in items) {
        expect(i['title'], isNotEmpty);
        expect((i['title']! as String).split(' ').length, lessThanOrEqualTo(8));
        expect(i['detail'], isNotEmpty);
        expect(['High', 'Medium', 'Low'], contains(i['priority']));
        expect(i['estimatedTime'], '5 mins');
      }
    }

    test('every fallback item has its kbStep (1, 2, 3, ...)', () {
      final items = ChecklistService.fallbackChecklistFor('cable_damage');
      expect([for (final i in items) i['kbStep']], [1, 2, 3, 4, 5, 6, 7, 8, 9]);
    });

    test('cable_damage fallback keeps all 9 steps', () {
      checkEntry('cable_damage');
      expect(ChecklistService.fallbackChecklistFor('cable_damage').length, 9);
    });

    test('vlan_config fallback', () {
      checkEntry('vlan_config');
      final items = ChecklistService.fallbackChecklistFor('vlan_config');
      expect(items.length, 8);
      expect(
        items.first['detail'],
        'Confirm which service is affected: internet, IPTV or voice',
      );
      expect(items.first['priority'], 'High');
      expect(items.last['priority'], 'Low');
    });

    test('fiber_loss fallback', () {
      checkEntry('fiber_loss');
    });

    test('general fallback (the default entry)', () {
      checkEntry('general');
      expect(
        ChecklistService.fallbackChecklistFor('no_such_entry'),
        isNotEmpty,
      );
    });

    test('safety notes of the real entries', () {
      expect(ChecklistService.safetyNotesFor('vlan_config'), [
        'Changing VLAN settings causes a brief outage, so inform the customer first',
        'Record the original settings before changing them',
      ]);
      // Every entry can be read without error; none keeps a bullet marker.
      for (final id in [
        'fiber_loss',
        'onu_auth_failure',
        'wifi_issue',
        'speed_degradation',
        'intermittent',
        'ont_failure',
        'router_failure',
        'cable_damage',
        'pppoe_auth',
        'vlan_config',
        'voip_issue',
        'dns_issue',
        'general',
      ]) {
        for (final note in ChecklistService.safetyNotesFor(id)) {
          expect(note.startsWith('- '), isFalse, reason: id);
          expect(note, isNotEmpty);
        }
      }
    });
  });

  group('knowledge-base sourcing (Step C)', () {
    const twelve = [
      'fiber_loss',
      'onu_auth_failure',
      'wifi_issue',
      'speed_degradation',
      'intermittent',
      'ont_failure',
      'router_failure',
      'cable_damage',
      'pppoe_auth',
      'vlan_config',
      'voip_issue',
      'dns_issue',
    ];
    // The default entry is what any other id returns.
    const all = [...twelve, 'general'];

    String kb(String id) => ChecklistService.knowledgeBaseFor(id);

    test('every entry has a Source line', () {
      for (final id in all) {
        final lines = kb(id).split('\n');
        expect(
          lines.where((l) => l.startsWith('Source:')).length,
          1,
          reason: '$id needs exactly one Source: line',
        );
      }
      expect(kb('no_such_entry'), kb('general'));
    });

    test('no entry contains streamyx.com or unifi.my', () {
      for (final id in all) {
        expect(kb(id).contains('streamyx.com'), isFalse, reason: id);
        expect(kb(id).contains('unifi.my'), isFalse, reason: id);
      }
    });

    test('dns_issue: DNS is only changed temporarily, and restored', () {
      final entry = kb('dns_issue');
      final steps = fieldProceduresFromKb(entry);
      expect(steps.length, 8);

      // Step 5 is temporary and says not to leave it changed.
      expect(steps[4], contains('Temporarily'));
      expect(steps[4], contains('do not leave it changed'));
      expect(steps.any((s) => s.startsWith('Change primary DNS')), isFalse);

      // 8.8.8.8 appears only in steps 1 and 5.
      final withIp = [
        for (var i = 0; i < steps.length; i++)
          if (steps[i].contains('8.8.8.8')) i + 1,
      ];
      expect(withIp, [1, 5]);
      expect('8.8.8.8'.allMatches(entry).length, 2);

      // Step 7 restores the original setting.
      expect(steps[6], contains('restore the original DNS setting'));

      // The safety note is the restore line.
      expect(ChecklistService.safetyNotesFor('dns_issue'), [
        'Note the original DNS addresses before any test and restore them afterwards',
      ]);
    });

    test('pppoe_auth: step 3 uses the username@unifi format', () {
      final steps = fieldProceduresFromKb(kb('pppoe_auth'));
      expect(
        steps[2],
        'Verify PPPoE username format — TM format: username@unifi or username@streamyx',
      );
      expect(steps[2], contains('username@unifi'));
      // The portal, NOC and RADIUS steps are still there.
      expect(steps.any((s) => s.contains('technician portal')), isTrue);
      expect(
        steps.any((s) => s.contains('RADIUS') && s.contains('NOC')),
        isTrue,
      );
    });

    test('safety notes and the fallback work for every entry; Source is not '
        'a checklist item or a safety note', () {
      for (final id in all) {
        final notes = ChecklistService.safetyNotesFor(id);
        expect(notes.any((n) => n.startsWith('Source')), isFalse, reason: id);

        final steps = fieldProceduresFromKb(kb(id));
        expect(steps, isNotEmpty, reason: id);
        expect(steps.any((s) => s.startsWith('Source')), isFalse, reason: id);

        final items = ChecklistService.fallbackChecklistFor(id);
        expect(items, isNotEmpty, reason: id);
        expect(items.length, lessThanOrEqualTo(9), reason: id);
        for (final item in items) {
          expect(
            (item['detail']! as String).startsWith('Source'),
            isFalse,
            reason: id,
          );
          expect(item['title'], isNotEmpty, reason: id);
        }
      }
    });
  });

  group('kbStepsNotIn / otherStepsForChecklist', () {
    const steps = ['Step A', 'Step B', 'Step C', 'Step D'];
    Map<String, dynamic> item(Object? kbStep) => {
      'title': 't',
      if (kbStep != null) 'kbStep': kbStep,
    };

    test('normal: the steps whose number is not used, in order', () {
      final r = kbStepsNotIn(steps, [3, 1]);
      expect([for (final s in r) s.number], [2, 4]);
      expect([for (final s in r) s.text], ['Step B', 'Step D']);
    });

    test('all steps covered gives an empty list', () {
      expect(kbStepsNotIn(steps, [1, 2, 3, 4]), isEmpty);
      expect(kbStepsNotIn(steps, [4, 3, 2, 1, 1]), isEmpty);
    });

    test('empty input', () {
      expect(kbStepsNotIn(const [], [1, 2]), isEmpty);
      expect(kbStepsNotIn(steps, const []).length, 4);
      expect(kbStepsNotIn(steps, [0, 9, -1]).length, 4);
    });

    test('otherStepsForChecklist: normal case', () {
      final r = otherStepsForChecklist(
        kbSteps: steps,
        fromKnowledgeBase: false,
        items: [item(1), item(3)],
      );
      expect([for (final s in r) s.number], [2, 4]);
    });

    test('kbStep given as a double or string still counts', () {
      final r = otherStepsForChecklist(
        kbSteps: steps,
        fromKnowledgeBase: false,
        items: [item(1.0), item('2')],
      );
      expect([for (final s in r) s.number], [3, 4]);
    });

    test('empty when any item has no kbStep (older checklist)', () {
      expect(
        otherStepsForChecklist(
          kbSteps: steps,
          fromKnowledgeBase: false,
          items: [item(1), item(null)],
        ),
        isEmpty,
      );
      expect(
        otherStepsForChecklist(
          kbSteps: steps,
          fromKnowledgeBase: false,
          items: [item('x')],
        ),
        isEmpty,
      );
    });

    test('empty for the knowledge-base fallback, no items or no steps', () {
      expect(
        otherStepsForChecklist(
          kbSteps: steps,
          fromKnowledgeBase: true,
          items: [item(1)],
        ),
        isEmpty,
      );
      expect(
        otherStepsForChecklist(
          kbSteps: steps,
          fromKnowledgeBase: false,
          items: const [],
        ),
        isEmpty,
      );
      expect(
        otherStepsForChecklist(
          kbSteps: const [],
          fromKnowledgeBase: false,
          items: [item(1)],
        ),
        isEmpty,
      );
    });

    test('empty when every step is in the checklist', () {
      expect(
        otherStepsForChecklist(
          kbSteps: steps,
          fromKnowledgeBase: false,
          items: [item(1), item(2), item(3), item(4)],
        ),
        isEmpty,
      );
    });
  });
}
