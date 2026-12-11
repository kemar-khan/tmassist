import 'dart:convert';

import 'package:google_generative_ai/google_generative_ai.dart';

import 'checklist_kb.dart';

const _priorities = {'high': 'High', 'medium': 'Medium', 'low': 'Low'};

/// The checklist items in Gemini's answer, validated. Code fences are
/// stripped and the text is read with `jsonDecode`; when that fails the old
/// regex reader is the backup. Garbage gives an empty list.
///
/// Each item needs a title and a detail (anything else is skipped). A priority
/// that is not High, Medium or Low (any case) becomes Medium, and a missing
/// estimatedTime becomes "10 mins".
List<Map<String, String>> parseChecklistResponse(String raw) {
  final cleaned = raw
      .replaceAll(RegExp(r'```[a-zA-Z]*'), '')
      .replaceAll('```', '')
      .trim();

  final decoded = _tryDecode(cleaned);
  if (decoded != null) return _validate(decoded);

  final start = cleaned.indexOf('[');
  final end = cleaned.lastIndexOf(']');
  if (start != -1 && end > start) {
    final sliceDecoded = _tryDecode(cleaned.substring(start, end + 1));
    if (sliceDecoded != null) return _validate(sliceDecoded);
  }

  // The backup does not need the brackets: it looks for the objects.
  return _validate(_regexItems(cleaned));
}

Object? _tryDecode(String text) {
  try {
    return jsonDecode(text);
  } catch (_) {
    return null;
  }
}

List<Map<String, String>> _validate(Object decoded) {
  // A model sometimes wraps the list: {"items": [...]}.
  final list = decoded is List
      ? decoded
      : (decoded is Map && decoded['items'] is List
            ? decoded['items'] as List
            : const []);

  final items = <Map<String, String>>[];
  for (final entry in list) {
    if (entry is! Map) continue;
    String text(String key) => (entry[key] ?? '').toString().trim();

    final title = text('title');
    final detail = text('detail');
    if (title.isEmpty || detail.isEmpty) continue;

    final time = text('estimatedTime');
    items.add({
      'title': title,
      'detail': detail,
      'priority': _priorities[text('priority').toLowerCase()] ?? 'Medium',
      'estimatedTime': time.isEmpty ? '10 mins' : time,
    });
  }
  return items;
}

/// The backup reader: finds `{ "title" ... "estimatedTime" ... }` objects with
/// a pattern. It cannot handle braces inside a value.
List<Map<String, String>> _regexItems(String json) {
  final items = <Map<String, String>>[];
  final pattern = RegExp(
    r'\{[^{}]*"title"[^{}]*"detail"[^{}]*"priority"[^{}]*"estimatedTime"[^{}]*\}',
    dotAll: true,
  );
  String field(String obj, String name) {
    final m = RegExp('"$name"\\s*:\\s*"(.*?)"', dotAll: true).firstMatch(obj);
    return m?.group(1)?.trim() ?? '';
  }

  for (final match in pattern.allMatches(json)) {
    final obj = match.group(0) ?? '';
    items.add({
      'title': field(obj, 'title'),
      'detail': field(obj, 'detail'),
      'priority': field(obj, 'priority'),
      'estimatedTime': field(obj, 'estimatedTime'),
    });
  }
  return items;
}

/// The response schema of the checklist request: an array with one object per
/// knowledge-base step. Only `step` and `applies` are required.
final Schema checklistSchema = Schema.array(
  items: Schema.object(
    properties: {
      'step': Schema.integer(),
      'applies': Schema.boolean(),
      'detail': Schema.string(nullable: true),
      'priority': Schema.enumString(
        enumValues: const ['High', 'Medium', 'Low'],
        nullable: true,
      ),
      'estimatedTime': Schema.string(nullable: true),
    },
    requiredProperties: const ['step', 'applies'],
  ),
);

/// The checklist from Gemini's per-step answer, built by the code.
///
/// [kbSteps] are the entry's Field Procedures (step 1 is `kbSteps[0]`). Gemini
/// answers one object per step: `{"step", "applies", "detail", "priority",
/// "estimatedTime"}`. Only objects with `applies == true` and a
/// step number from 1 to `kbSteps.length` are kept; for a repeated step number
/// the first object wins. The items are sorted by step number, one per step.
///
/// - title: always made from the knowledge-base step, like the fallback does
///   (any title Gemini sends is ignored);
/// - missing detail, or more than 60 words: the knowledge-base step text;
/// - priority other than High, Medium or Low (any case): Medium;
/// - missing estimatedTime: "10 mins".
///
/// Every item has `kbStep` (the step number). Garbage, or no valid item,
/// gives an empty list (the caller then uses the knowledge-base fallback).
List<Map<String, Object>> buildChecklistFromStepEvaluations(
  String raw,
  List<String> kbSteps,
) {
  final cleaned = raw
      .replaceAll(RegExp(r'```[a-zA-Z]*'), '')
      .replaceAll('```', '')
      .trim();

  var decoded = _tryDecode(cleaned);
  if (decoded == null) {
    final start = cleaned.indexOf('[');
    final end = cleaned.lastIndexOf(']');
    if (start != -1 && end > start) {
      decoded = _tryDecode(cleaned.substring(start, end + 1));
    }
  }
  final list = decoded is List
      ? decoded
      : (decoded is Map && decoded['items'] is List
            ? decoded['items'] as List
            : const []);

  final seen = <int>{};
  final kept = <int, Map<String, Object>>{};
  for (final entry in list) {
    if (entry is! Map) continue;
    final step = _stepNumber(entry['step']);
    if (step == null || step < 1 || step > kbSteps.length) continue;
    if (!seen.add(step)) continue; // a repeated step: the first one wins
    if (!_isTrue(entry['applies'])) continue;

    String text(String key) {
      final v = entry[key];
      return v is String ? v.trim() : '';
    }

    final kbText = kbSteps[step - 1];
    final detail = text('detail');
    final time = text('estimatedTime');
    kept[step] = {
      // The title always comes from the knowledge-base step. A detail that is
      // missing or runs on (a repetition loop) is replaced by the step text.
      'title': shortActionTitle(kbText),
      'detail': detail.isEmpty || _words(detail) > _maxDetailWords
          ? kbText
          : detail,
      'priority': _priorities[text('priority').toLowerCase()] ?? 'Medium',
      'estimatedTime': time.isEmpty ? '10 mins' : time,
      'kbStep': step,
    };
  }

  final steps = kept.keys.toList()..sort();
  return [for (final s in steps) kept[s]!];
}

/// Longest detail (in words) that is kept as Gemini wrote it.
const _maxDetailWords = 60;

int _words(String s) => s.trim().split(RegExp(r'\s+')).length;

int? _stepNumber(Object? value) {
  if (value is int) return value;
  if (value is double && value == value.roundToDouble()) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

bool _isTrue(Object? value) =>
    value == true || (value is String && value.trim().toLowerCase() == 'true');
