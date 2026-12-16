import 'package:flutter_test/flutter_test.dart';
import 'package:tmassist/core/services/ai_classification_service.dart';
import 'package:tmassist/utils/classification_parse.dart';
import 'package:tmassist/utils/subcategory_labels.dart';

void main() {
  group('parseClassificationResponse', () {
    test('reads a valid answer', () {
      final r = parseClassificationResponse(
        '{"subcategory":"fiber_loss","confidence":"high",'
        '"reason":"The customer reports a red light and no internet."}',
      );
      expect(r, isNotNull);
      expect(r!.subcategory, 'fiber_loss');
      expect(r.confidence, 'high');
      expect(r.reason, 'The customer reports a red light and no internet.');
    });

    test('accepts every one of the 13 allowed values', () {
      expect(classifiableSubcategories.length, 13);
      for (final id in classifiableSubcategories) {
        final r = parseClassificationResponse(
          '{"subcategory":"$id","confidence":"low","reason":"x"}',
        );
        expect(r?.subcategory, id);
      }
    });

    test('trims and ignores the case of values', () {
      final r = parseClassificationResponse(
        '{"subcategory":" WiFi_Issue ","confidence":"Medium","reason":" ok "}',
      );
      expect(r?.subcategory, 'wifi_issue');
      expect(r?.confidence, 'medium');
      expect(r?.reason, 'ok');
    });

    test('an unknown subcategory is rejected', () {
      expect(
        parseClassificationResponse(
          '{"subcategory":"power_outage","confidence":"high","reason":"x"}',
        ),
        isNull,
      );
    });

    test('an unknown confidence is rejected', () {
      expect(
        parseClassificationResponse(
          '{"subcategory":"lan_connection","confidence":"certain","reason":"x"}',
        ),
        isNull,
      );
    });

    test('a missing subcategory or confidence is rejected', () {
      expect(
        parseClassificationResponse('{"confidence":"high","reason":"x"}'),
        isNull,
      );
      expect(
        parseClassificationResponse('{"subcategory":"lan_connection"}'),
        isNull,
      );
      expect(
        parseClassificationResponse(
          '{"subcategory":null,"confidence":"high","reason":"x"}',
        ),
        isNull,
      );
      expect(
        parseClassificationResponse(
          '{"subcategory":"","confidence":"high","reason":"x"}',
        ),
        isNull,
      );
      expect(
        parseClassificationResponse(
          '{"subcategory":5,"confidence":"high","reason":"x"}',
        ),
        isNull,
      );
    });

    test('a missing reason is allowed and becomes null', () {
      final r = parseClassificationResponse(
        '{"subcategory":"lan_connection","confidence":"high"}',
      );
      expect(r?.subcategory, 'lan_connection');
      expect(r?.reason, isNull);
    });

    test('a very long reason is shortened', () {
      final r = parseClassificationResponse(
        '{"subcategory":"lan_connection","confidence":"high",'
        '"reason":"${'word ' * 200}"}',
      );
      expect(r!.reason!.length, lessThanOrEqualTo(241));
    });

    test('malformed or non-JSON text gives null', () {
      expect(parseClassificationResponse(''), isNull);
      expect(parseClassificationResponse('   '), isNull);
      expect(parseClassificationResponse('fiber_loss'), isNull);
      expect(
        parseClassificationResponse('{"subcategory": "fiber_loss"'),
        isNull,
      );
      expect(parseClassificationResponse('[1, 2, 3]'), isNull);
      expect(parseClassificationResponse('"fiber_loss"'), isNull);
      expect(parseClassificationResponse('null'), isNull);
    });

    test('code fences are stripped', () {
      final r = parseClassificationResponse(
        '```json\n{"subcategory":"voip_issue","confidence":"medium",'
        '"reason":"No dial tone."}\n```',
      );
      expect(r?.subcategory, 'voip_issue');
      expect(r?.confidence, 'medium');
    });

    test('JSON surrounded by other text is found', () {
      final r = parseClassificationResponse(
        'Here is the answer: {"subcategory":"general","confidence":"low",'
        '"reason":"Billing."} Thanks!',
      );
      expect(r?.subcategory, 'general');
    });
  });

  group('decideClassification', () {
    test('uses Gemini when it is valid', () {
      final d = decideClassification(
        ai: const AiClassification(
          subcategory: 'wifi_issue',
          confidence: 'high',
        ),
        ruleSubcategory: 'speed_degradation',
        ruleConfidence: 'medium',
      );
      expect(d.subcategory, 'wifi_issue');
      expect(d.confidence, 'high');
      expect(d.source, 'ai');
    });

    test('uses the keyword rules when Gemini failed', () {
      final d = decideClassification(
        ai: null,
        ruleSubcategory: 'speed_degradation',
        ruleConfidence: 'medium',
      );
      expect(d.subcategory, 'speed_degradation');
      expect(d.confidence, 'medium');
      expect(d.source, 'rule');
    });

    test('rules can be general / low', () {
      final d = decideClassification(
        ai: null,
        ruleSubcategory: 'general',
        ruleConfidence: 'low',
      );
      expect(d.subcategory, 'general');
      expect(d.source, 'rule');
    });
  });

  group('buildClassificationPrompt', () {
    test('contains the ticket, all 13 values and the key rules', () {
      final p = buildClassificationPrompt(
        category: 'Network',
        title: 'No red light',
        description: 'The light is not red but there is no internet',
      );
      expect(p, contains('Category (hint only): Network'));
      expect(p, contains('Title: No red light'));
      expect(p, contains('Description: The light is not red'));
      for (final id in classifiableSubcategories) {
        expect(p, contains('- $id:'));
      }
      expect(p, contains('negation'));
      expect(p, contains('wifi_issue, not pppoe_auth'));
      expect(p, contains('hint, not a constraint'));
    });
  });

  group('matchExplanation', () {
    test('ai: the reason', () {
      expect(
        matchExplanation(source: 'ai', reason: ' TV box has no channels. '),
        'TV box has no channels.',
      );
    });

    test('ai without a reason hides the section', () {
      expect(matchExplanation(source: 'ai', reason: ''), isNull);
      expect(matchExplanation(source: 'ai', reason: null), isNull);
      expect(matchExplanation(source: 'ai', reason: '   '), isNull);
    });

    test('rule: fixed sentence', () {
      expect(
        matchExplanation(source: 'rule', reason: null),
        'AI classification was unavailable, so keyword rules matched this '
        'issue type from the ticket text.',
      );
    });

    test('older tickets or odd sources show nothing', () {
      expect(matchExplanation(source: '', reason: 'x'), isNull);
      expect(matchExplanation(source: null, reason: 'x'), isNull);
      expect(matchExplanation(source: 'other', reason: 'x'), isNull);
    });
  });
}
