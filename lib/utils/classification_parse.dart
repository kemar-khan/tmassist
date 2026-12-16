import 'dart:convert';

import 'package:google_generative_ai/google_generative_ai.dart';

/// The 13 values Gemini may answer with: the 12 knowledge-base entries and
/// `general`.
const classifiableSubcategories = <String>[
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
  'lan_connection',
  'general',
];

const classificationConfidences = <String>['high', 'medium', 'low'];

/// Longest `reason` that is kept (the prompt asks for 25 words at most).
const _maxReasonLength = 240;

/// The response schema sent with the classification request: the subcategory
/// and confidence are enums, the reason is free text.
final Schema classificationSchema = Schema.object(
  properties: {
    'subcategory': Schema.enumString(enumValues: classifiableSubcategories),
    'confidence': Schema.enumString(enumValues: classificationConfidences),
    'reason': Schema.string(),
  },
  requiredProperties: const ['subcategory', 'confidence', 'reason'],
);

/// A validated answer from Gemini.
class AiClassification {
  const AiClassification({
    required this.subcategory,
    required this.confidence,
    this.reason,
  });

  final String subcategory;

  /// `high`, `medium` or `low`.
  final String confidence;

  /// One short sentence, or null when Gemini gave none.
  final String? reason;
}

/// Gemini's classification, validated, or null when the text is not usable:
/// not JSON, not an object, or a missing or unknown `subcategory` or
/// `confidence`. Code fences are stripped, and JSON surrounded by other text
/// is found between the first `{` and the last `}`. Values are trimmed and
/// compared in lower case. A missing `reason` is allowed (it becomes null).
AiClassification? parseClassificationResponse(String raw) {
  final cleaned = raw
      .replaceAll(RegExp(r'```[a-zA-Z]*'), '')
      .replaceAll('```', '')
      .trim();
  if (cleaned.isEmpty) return null;

  var decoded = _tryDecode(cleaned);
  if (decoded == null) {
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start != -1 && end > start) {
      decoded = _tryDecode(cleaned.substring(start, end + 1));
    }
  }
  if (decoded is! Map) return null;

  final subcategory = _text(decoded['subcategory'])?.toLowerCase();
  final confidence = _text(decoded['confidence'])?.toLowerCase();
  if (subcategory == null || !classifiableSubcategories.contains(subcategory)) {
    return null;
  }
  if (confidence == null || !classificationConfidences.contains(confidence)) {
    return null;
  }

  var reason = _text(decoded['reason']);
  if (reason != null && reason.length > _maxReasonLength) {
    reason = '${reason.substring(0, _maxReasonLength).trimRight()}…';
  }
  return AiClassification(
    subcategory: subcategory,
    confidence: confidence,
    reason: reason,
  );
}

Object? _tryDecode(String text) {
  try {
    return jsonDecode(text);
  } catch (_) {
    return null;
  }
}

String? _text(Object? value) {
  if (value is! String) return null;
  final t = value.trim();
  return t.isEmpty ? null : t;
}

/// The subcategory the checklist is built for, and where it came from.
class ClassificationDecision {
  const ClassificationDecision({
    required this.subcategory,
    required this.confidence,
    required this.source,
  });

  final String subcategory;
  final String confidence;

  /// `'ai'` or `'rule'`.
  final String source;
}

/// Gemini's result when it is valid, otherwise the keyword detector's.
ClassificationDecision decideClassification({
  required AiClassification? ai,
  required String ruleSubcategory,
  required String ruleConfidence,
}) {
  if (ai != null) {
    return ClassificationDecision(
      subcategory: ai.subcategory,
      confidence: ai.confidence,
      source: 'ai',
    );
  }
  return ClassificationDecision(
    subcategory: ruleSubcategory,
    confidence: ruleConfidence,
    source: 'rule',
  );
}
