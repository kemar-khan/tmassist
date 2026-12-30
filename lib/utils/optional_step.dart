/// The one checklist step a technician may leave unticked: the system's own
/// "inform your supervisor" step, which is only true when the problem was not
/// solved. It is not counted in any progress, and a report lists it only when
/// it was ticked.
///
/// Both values are the ones saved with the checklist (see rag_logic.dart).
const _optionalSource = 'TMAssist system rule';
const _optionalTitle = 'If not solved, inform your supervisor';

/// Whether [item] (one of `checklistItems`) is the optional step. The system's
/// "Diagnose on site" step has the same source and is still required.
bool isOptionalStep(Object? item) =>
    item is Map &&
    item['source']?.toString() == _optionalSource &&
    item['title']?.toString() == _optionalTitle;

/// The flags of [done] that belong to required steps. Flags with no matching
/// item are kept, as `checklistItems` may be missing.
List<bool> requiredStepFlags(Object? items, Object? done) {
  if (done is! List) return const [];
  return [
    for (var i = 0; i < done.length; i++)
      if (!(items is List && i < items.length && isOptionalStep(items[i])))
        done[i] == true,
  ];
}

/// The "Steps Taken" lines of a report, one per step, starting with a tick or
/// a cross. The optional step is listed only when it was ticked.
String reportStepLines(Object? items, Object? done) {
  if (items is! List) return '';
  final lines = <String>[];
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final isDone = done is List && i < done.length && done[i] == true;
    if (!isDone && isOptionalStep(item)) continue;
    final title = item is Map ? item['title']?.toString() ?? '' : '$item';
    lines.add('${isDone ? '✓' : '✗'} $title');
  }
  return lines.join('\n');
}
