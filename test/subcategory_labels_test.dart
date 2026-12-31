import 'package:flutter_test/flutter_test.dart';
import 'package:tmassist/utils/subcategory_labels.dart';

void main() {
  group('basedOnLine', () {
    test('high and medium show the name and confidence', () {
      expect(
        basedOnLine('fiber_loss', 'high'),
        'Based on: Fiber loss / no connection | Confidence: High',
      );
      expect(
        basedOnLine('wifi_issue', 'medium'),
        'Based on: Wi-Fi issue | Confidence: Medium',
      );
    });

    test('low or general show the general line', () {
      const general = 'General procedure: the issue was not clearly identified';
      expect(basedOnLine('general', 'low'), general);
      expect(basedOnLine('general', 'high'), general);
      expect(basedOnLine('fiber_loss', 'low'), general);
      expect(basedOnLine('mystery', 'high'), general);
    });

    test('old tickets without the fields show nothing', () {
      expect(basedOnLine(null, null), isNull);
      expect(basedOnLine('', ''), isNull);
      expect(basedOnLine('fiber_loss', null), isNull);
      expect(basedOnLine(null, 'high'), isNull);
    });

    test('every subcategory id has a readable name', () {
      expect(subcategoryNames.length, 13);
      expect(subcategoryNames.values.toSet().length, 13);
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
