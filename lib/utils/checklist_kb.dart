// Helpers that read a knowledge-base entry (the plain text of one subcategory)
// without any AI: its safety notes and its numbered field procedures.

/// The lines under "Safety Notes:" in [kb], without the leading "- ". The
/// section ends at the next blank line, at a "Source:" line or at any line that
/// is not a "- " bullet. An entry without a Safety Notes section gives [].
List<String> safetyNotesFromKb(String kb) {
  final lines = kb.split('\n');
  final start = lines.indexWhere((l) => l.trim() == 'Safety Notes:');
  if (start == -1) return const [];

  final notes = <String>[];
  for (var i = start + 1; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty || line.startsWith('Source:')) break;
    if (!line.startsWith('- ')) break;
    notes.add(line.substring(2).trim());
  }
  return notes;
}

final _numbered = RegExp(r'^\s*\d+\.\s+(.+)$');

/// The text of each numbered line under "Field Procedures:" in [kb], in order,
/// without the number. Stops at the first blank line or at "Safety Notes:" or
/// "Source:". When there is no such heading, every numbered line counts.
List<String> fieldProceduresFromKb(String kb) {
  final lines = kb.split('\n');
  final start = lines.indexWhere((l) => l.trim() == 'Field Procedures:');
  final steps = <String>[];

  if (start == -1) {
    for (final l in lines) {
      final m = _numbered.firstMatch(l);
      if (m != null) steps.add(m.group(1)!.trim());
    }
    return steps;
  }

  for (var i = start + 1; i < lines.length; i++) {
    final line = lines[i];
    final t = line.trim();
    if (t.isEmpty || t == 'Safety Notes:' || t.startsWith('Source:')) break;
    final m = _numbered.firstMatch(line);
    if (m != null) steps.add(m.group(1)!.trim());
  }
  return steps;
}

// Punctuation after which a procedure line explains the action (a dash, colon,
// semicolon, comma or bracket) ...
final _punctuationBreak = RegExp(r'\s+[—–-]\s+|[:;]\s|,\s|\s\(');

// ... and linking words that start a second clause.
final _linkBreak = RegExp(r'\s+(?:and|because|so that|then|until|when|if)\s');

// Lines that start with a condition ("If it is a fault, inspect ...").
final _conditionOpener = RegExp(r'^(?:if|for|when)\s', caseSensitive: false);

// Words a title must not end on.
const _dangling = {
  'the',
  'a',
  'an',
  'to',
  'of',
  'in',
  'on',
  'at',
  'for',
  'with',
  'from',
  'by',
  'and',
  'or',
  'is',
  'are',
  'that',
  'it',
  'its',
  'as',
  'be',
  'if',
  'when',
  'but',
  'there',
};

int _wordCount(String s) => s.trim().split(RegExp(r'\s+')).length;

/// A short action phrase (at most 8 words) from a procedure line: the part
/// before the first dash, colon, semicolon, comma or bracket (when that part
/// has at least 3 words), else before the first linking word (at least 5
/// words), else the first 8 words. A line that starts with "If" or "After"
/// and has a comma becomes the action after the comma; other lines that start
/// with a condition are not cut at a comma. The title never ends on a small word such as "the" or "to".
String shortActionTitle(String line) {
  var text = line.trim();

  // "If X, do Y" / "After X, do Y": the title is the action Y.
  if (RegExp(r'^(?:if|after)\s', caseSensitive: false).hasMatch(text)) {
    final comma = text.indexOf(',');
    if (comma != -1 && text.substring(comma + 1).trim().isNotEmpty) {
      text = text.substring(comma + 1).trim();
    }
  }

  var cut = -1;
  if (!_conditionOpener.hasMatch(text)) {
    for (final m in _punctuationBreak.allMatches(text)) {
      if (m.start > 0 && _wordCount(text.substring(0, m.start)) >= 3) {
        cut = m.start;
        break;
      }
    }
  }
  if (cut == -1) {
    for (final m in _linkBreak.allMatches(text)) {
      if (m.start > 0 && _wordCount(text.substring(0, m.start)) >= 5) {
        cut = m.start;
        break;
      }
    }
  }
  if (cut != -1) text = text.substring(0, cut);

  var words = text.replaceAll(RegExp(r'[\s.:;,]+$'), '').split(RegExp(r'\s+'));
  if (words.length > 8) {
    // Drop small articles (after the first two words) before cutting.
    words = [
      for (var i = 0; i < words.length; i++)
        if (i < 2 || !{'the', 'a', 'an'}.contains(words[i].toLowerCase()))
          words[i],
    ];
    if (words.length > 8) words = words.take(8).toList();
  }
  while (words.length > 2 &&
      _dangling.contains(words.last.toLowerCase().replaceAll(',', ''))) {
    words.removeLast();
  }
  var title = words.join(' ').replaceAll(RegExp(r'[\s.:;,]+$'), '');
  if (title.isEmpty) return title;
  return title[0].toUpperCase() + title.substring(1);
}

/// A checklist built straight from the numbered Field Procedures of [kb], with
/// no AI: one item per numbered line (at most [max]). The title is a short
/// action phrase, the detail is the line exactly as written, the priority
/// follows the position (first 3 High, next 3 Medium, the rest Low) and the
/// time is "5 mins". `kbStep` is the step's number in the entry. It does not
/// decide which steps apply to a ticket.
List<Map<String, Object>> fallbackChecklistFromKb(String kb, {int max = 9}) {
  final steps = fieldProceduresFromKb(kb).take(max).toList();
  return [
    for (var i = 0; i < steps.length; i++)
      {
        'title': shortActionTitle(steps[i]),
        'detail': steps[i],
        'priority': i < 3 ? 'High' : (i < 6 ? 'Medium' : 'Low'),
        'estimatedTime': '5 mins',
        'kbStep': i + 1,
      },
  ];
}

/// A knowledge-base step: its number in the entry (1 is the first) and text.
typedef KbStepRef = ({int number, String text});

/// The steps of [kbSteps] whose number is not in [usedSteps], in step order.
/// Numbers outside 1..N in [usedSteps] are ignored.
List<KbStepRef> kbStepsNotIn(List<String> kbSteps, Iterable<int> usedSteps) {
  final used = usedSteps.toSet();
  return [
    for (var i = 0; i < kbSteps.length; i++)
      if (!used.contains(i + 1)) (number: i + 1, text: kbSteps[i]),
  ];
}

/// The knowledge-base steps to list as "other steps" under a checklist, or []
/// when the list would not be reliable:
/// - [kbSteps] is empty (no detected subcategory, or an entry without steps);
/// - the checklist came from the knowledge base ([fromKnowledgeBase]);
/// - there are no items, or any item has no `kbStep` (an older checklist).
///
/// Display only: nothing here is saved or counted.
List<KbStepRef> otherStepsForChecklist({
  required List<String> kbSteps,
  required bool fromKnowledgeBase,
  required List<Map<String, dynamic>> items,
}) {
  if (kbSteps.isEmpty || fromKnowledgeBase || items.isEmpty) return const [];

  final used = <int>[];
  for (final item in items) {
    final raw = item['kbStep'];
    final step = raw is num
        ? raw.toInt()
        : (raw is String ? int.tryParse(raw) : null);
    if (step == null) return const [];
    used.add(step);
  }
  return kbStepsNotIn(kbSteps, used);
}
