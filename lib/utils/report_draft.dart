import 'optional_step.dart';

/// A text that identifies a checklist: the item titles, in order, and whether
/// the optional step is ticked (it decides if the report lists that step). A
/// report draft stores it, so a draft built from an older state can be told
/// apart from one that matches the ticket today.
String checklistSignature(Object? items, [Object? done]) {
  if (items is! List) return '';
  final titles = items
      .map((e) => e is Map ? (e['title'] ?? '').toString().trim() : '')
      .join('\n');
  var informed = false;
  for (var i = 0; i < items.length; i++) {
    if (isOptionalStep(items[i]) &&
        done is List &&
        i < done.length &&
        done[i] == true) {
      informed = true;
    }
  }
  return informed ? '$titles\n✓' : titles;
}

/// What a report draft contributes to the screen when it opens.
class RestoredDraft {
  const RestoredDraft({
    required this.generated,
    this.issueSummary = '',
    this.stepsTaken = '',
    this.notes = '',
    this.proofUrl = '',
  });

  /// True only when the generated sections belong to the current checklist.
  final bool generated;
  final String issueSummary;
  final String stepsTaken;

  /// The technician's own input; kept even when the generated part is not.
  final String notes;
  final String proofUrl;
}

/// Reads [draft] against the ticket's current [checklistItems]. The generated
/// sections (issue summary, steps, resolution) are used only when the draft
/// has steps (or the checklist has no required step to list) and its stored
/// `checklistSignature` equals the current checklist's.
/// Otherwise the screen opens in the "before Generate" state, still with the
/// notes and the photo.
RestoredDraft restoreDraft(
  Map<String, dynamic>? draft,
  Object? checklistItems, [
  Object? checklistDone,
]) {
  if (draft == null) return const RestoredDraft(generated: false);

  String text(String key) => (draft[key] ?? '').toString();

  final notes = text('technicianNotes');
  final proof = text('proofUrl');
  final steps = text('stepsTaken');
  final onlyOptional =
      checklistItems is List &&
      checklistItems.isNotEmpty &&
      checklistItems.every(isOptionalStep);
  final matches =
      (steps.trim().isNotEmpty || onlyOptional) &&
      draft['checklistSignature'] is String &&
      draft['checklistSignature'] ==
          checklistSignature(checklistItems, checklistDone);

  if (!matches) {
    return RestoredDraft(generated: false, notes: notes, proofUrl: proof);
  }
  return RestoredDraft(
    generated: true,
    issueSummary: text('issueSummary'),
    stepsTaken: steps,
    notes: notes,
    proofUrl: proof,
  );
}

/// The draft fields cleared when the checklist changes. `technicianNotes` and
/// `proofUrl` are deliberately not in this list, and `checklistSignature` is
/// removed by the caller (with a delete marker). `resolutionSummary` is a
/// legacy field (no longer written); it is still cleared so old drafts are
/// cleaned.
const staleDraftFields = <String, Object?>{
  'issueSummary': '',
  'stepsTaken': '',
  'resolutionSummary': '',
};
