import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmassist/utils/checklist_kb.dart';
import 'package:tmassist/utils/checklist_parse.dart';

void main() {
  stepEvaluationTests();
  const clean = '''
[
  {"title": "Check the LED", "detail": "Look at the ONU LEDs.", "priority": "High", "estimatedTime": "5 mins"},
  {"title": "Test the line", "detail": "Run the check.", "priority": "Medium", "estimatedTime": "10 mins"}
]''';

  test('clean JSON', () {
    final items = parseChecklistResponse(clean);
    expect(items.length, 2);
    expect(items.first, {
      'title': 'Check the LED',
      'detail': 'Look at the ONU LEDs.',
      'priority': 'High',
      'estimatedTime': '5 mins',
    });
    expect(items.last['priority'], 'Medium');
  });

  test('fenced JSON, with and without the language tag', () {
    expect(parseChecklistResponse('```json\n$clean\n```').length, 2);
    expect(parseChecklistResponse('```\n$clean\n```').length, 2);
    expect(
      parseChecklistResponse('Here you go:\n```json\n$clean\n```').length,
      2,
    );
  });

  test('escaped quotes and braces inside a value', () {
    const raw = r'''[
  {"title": "Read the \"AUTH\" LED", "detail": "Note the {state} and the JSON-like {\"a\": 1} text.", "priority": "High", "estimatedTime": "5 mins"}
]''';
    final items = parseChecklistResponse(raw);
    expect(items.length, 1);
    expect(items.first['title'], 'Read the "AUTH" LED');
    expect(
      items.first['detail'],
      'Note the {state} and the JSON-like {"a": 1} text.',
    );
  });

  test('items are validated: bad priority and missing time get defaults', () {
    final items = parseChecklistResponse(
      '[{"title":"A","detail":"B","priority":"urgent"},'
      '{"title":"C","detail":"D","priority":"low","estimatedTime":""}]',
    );
    expect(items[0]['priority'], 'Medium');
    expect(items[0]['estimatedTime'], '10 mins');
    expect(items[1]['priority'], 'Low');
    expect(items[1]['estimatedTime'], '10 mins');
  });

  test('items without a title or detail are skipped', () {
    final items = parseChecklistResponse(
      '[{"title":"","detail":"x"},{"detail":"y"},'
      '{"title":"ok","detail":"fine","priority":"High","estimatedTime":"5 mins"},'
      '"just a string", 7]',
    );
    expect(items.length, 1);
    expect(items.single['title'], 'ok');
  });

  test('a wrapped object with items is accepted', () {
    final items = parseChecklistResponse(
      '{"items": [{"title":"A","detail":"B","priority":"High","estimatedTime":"5 mins"}]}',
    );
    expect(items.length, 1);
  });

  test('broken JSON falls back to the regex reader', () {
    // A trailing comma and a missing bracket make jsonDecode fail.
    const raw = '''[
  {"title": "One", "detail": "First step", "priority": "High", "estimatedTime": "5 mins"},
  {"title": "Two", "detail": "Second step", "priority": "Low", "estimatedTime": "10 mins"},
''';
    final items = parseChecklistResponse(raw);
    expect(items.length, 2);
    expect(items.first['title'], 'One');
    expect(items.last['priority'], 'Low');
  });

  test('garbage and empty input give an empty list', () {
    expect(parseChecklistResponse('I am sorry, I cannot do that.'), isEmpty);
    expect(parseChecklistResponse(''), isEmpty);
    expect(parseChecklistResponse('[[[ not json ]]]'), isEmpty);
    expect(parseChecklistResponse('{"a": 1}'), isEmpty);
    expect(parseChecklistResponse('[]'), isEmpty);
  });
}

void stepEvaluationTests() {
  const kb = [
    'Check the ONU front panel: Power LED white',
    'If LINK is off, inspect the fibre from the FWS to the ONU',
    'Replace the patch cord and re-test',
    'After any ONU replacement, configure the authentication password',
  ];

  Map<String, Object> step(
    int n, {
    bool applies = true,
    Object? title,
    Object? detail = 'D',
    Object? priority = 'High',
    Object? time = '5 mins',
  }) => {
    'step': n,
    'applies': applies,
    if (applies) ...{
      // Gemini no longer sends a title; tests may still add one to check it is ignored.
      if (title != null) 'title': title,
      if (detail != null) 'detail': detail,
      if (priority != null) 'priority': priority,
      if (time != null) 'estimatedTime': time,
    },
  };

  String json(List<Map<String, Object>> l) => jsonEncode(l);

  group('buildChecklistFromStepEvaluations', () {
    test('normal case: one item per applying step, with kbStep', () {
      final items = buildChecklistFromStepEvaluations(
        json([step(1), step(2, priority: 'Medium'), step(3, priority: 'Low')]),
        kb,
      );
      expect(items.length, 3);
      expect([for (final i in items) i['kbStep']], [1, 2, 3]);
      expect(items[1]['priority'], 'Medium');
      expect(items.first, {
        'title': 'Check the ONU front panel',
        'detail': 'D',
        'priority': 'High',
        'estimatedTime': '5 mins',
        'kbStep': 1,
      });
    });

    test('applies=false steps are dropped', () {
      final items = buildChecklistFromStepEvaluations(
        json([
          step(1),
          step(2, applies: false),
          step(3),
          step(4, applies: false),
        ]),
        kb,
      );
      expect([for (final i in items) i['kbStep']], [1, 3]);
    });

    test('out-of-range steps are ignored', () {
      final items = buildChecklistFromStepEvaluations(
        json([step(0), step(1), step(5), step(-2), step(99)]),
        kb,
      );
      expect([for (final i in items) i['kbStep']], [1]);
    });

    test('duplicates: the first one wins', () {
      final items = buildChecklistFromStepEvaluations(
        json([step(2, detail: 'First'), step(2, detail: 'Second'), step(1)]),
        kb,
      );
      expect(items.length, 2);
      expect(items.last['detail'], 'First');
    });
    test('a first duplicate with applies=false drops the step', () {
      final items = buildChecklistFromStepEvaluations(
        json([step(2, applies: false), step(2, title: 'Late')]),
        kb,
      );
      expect(items, isEmpty);
    });

    test('unsorted input is sorted by step number', () {
      final items = buildChecklistFromStepEvaluations(
        json([step(4), step(2), step(1), step(3)]),
        kb,
      );
      expect([for (final i in items) i['kbStep']], [1, 2, 3, 4]);
    });

    test(
      'the title always comes from the KB step, a sent title is ignored',
      () {
        final items = buildChecklistFromStepEvaluations(
          json([step(1, title: 'Gemini title'), step(3), step(4, title: '')]),
          kb,
        );
        expect(items[0]['title'], 'Check the ONU front panel');
        expect(items[1]['title'], 'Replace the patch cord and re-test');
        expect(items[2]['title'], shortActionTitle(kb[3]));
      },
    );

    test('a missing or empty detail comes from the KB step', () {
      final items = buildChecklistFromStepEvaluations(
        json([step(3, detail: null), step(1, detail: '')]),
        kb,
      );
      expect(items[0]['detail'], kb[0]);
      expect(items[1]['detail'], kb[2]);
    });
    test('invalid priority is Medium, missing time is 10 mins', () {
      final items = buildChecklistFromStepEvaluations(
        json([
          step(1, priority: 'urgent', time: null),
          step(2, priority: null),
          step(3, priority: 'low'),
        ]),
        kb,
      );
      expect(items[0]['priority'], 'Medium');
      expect(items[0]['estimatedTime'], '10 mins');
      expect(items[1]['priority'], 'Medium');
      expect(items[2]['priority'], 'Low');
    });

    test('step and applies given as strings or whole numbers still work', () {
      final items = buildChecklistFromStepEvaluations(
        '[{"step":"2","applies":"true","title":"A"},'
        '{"step":3.0,"applies":true,"title":"B"}]',
        kb,
      );
      expect([for (final i in items) i['kbStep']], [2, 3]);
    });

    test('all steps false gives an empty list', () {
      expect(
        buildChecklistFromStepEvaluations(
          json([for (var i = 1; i <= 4; i++) step(i, applies: false)]),
          kb,
        ),
        isEmpty,
      );
    });

    test('malformed or non-array JSON gives an empty list', () {
      for (final raw in [
        '',
        'not json',
        '{"step": 1',
        '[{"step": 1, "applies": true',
        '"text"',
        '42',
        '[1, "a", null]',
        '[{"applies": true}]',
        '[{"step": "x", "applies": true}]',
      ]) {
        expect(
          buildChecklistFromStepEvaluations(raw, kb),
          isEmpty,
          reason: raw,
        );
      }
    });

    test('code fences, surrounding text and an items wrapper are accepted', () {
      final body = json([step(1), step(2)]);
      expect(
        buildChecklistFromStepEvaluations('```json\n$body\n```', kb).length,
        2,
      );
      expect(
        buildChecklistFromStepEvaluations('Here:\n$body\nDone.', kb).length,
        2,
      );
      expect(
        buildChecklistFromStepEvaluations('{"items": $body}', kb).length,
        2,
      );
    });

    test('a detail of more than 60 words is replaced by the KB step', () {
      final sixty = List.filled(60, 'word').join(' ');
      final looping = List.filled(61, 'word').join(' ');
      final items = buildChecklistFromStepEvaluations(
        json([step(1, detail: sixty), step(2, detail: looping)]),
        kb,
      );
      expect(items[0]['detail'], sixty);
      expect(items[1]['detail'], kb[1]);
    });

    test('a truncated response gives no items, so the KB fallback applies', () {
      const kbText = '''
Field Procedures:
1. Check the ONU front panel: Power LED white
2. If LINK is off, inspect the fibre from the FWS to the ONU
3. Replace the patch cord and re-test

Safety Notes:
- Never look into a fibre end-face
''';
      final steps = fieldProceduresFromKb(kbText);
      const truncated =
          '[{"step":1,"applies":true,"title":"Check ONU","detail":"Look at the '
          'LEDs","priority":"High","estimatedTime":"5 mins"},{"step":2,'
          '"applies":true,"title":"Inspect fibre","detail":"Inspect inspect '
          'inspect inspect inspect inspect inspect insp';
      final items = buildChecklistFromStepEvaluations(truncated, steps);
      expect(items, isEmpty);

      // What the service does next when the list is empty.
      final fallback = fallbackChecklistFromKb(kbText);
      expect(fallback.length, 3);
      expect([for (final i in fallback) i['kbStep']], [1, 2, 3]);
    });

    test('an empty knowledge base gives an empty list', () {
      expect(
        buildChecklistFromStepEvaluations(json([step(1)]), const []),
        isEmpty,
      );
    });
  });
}
