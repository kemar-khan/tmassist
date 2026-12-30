import 'optional_step.dart';

/// How many required checklist items are done, and how many there are, from a
/// ticket map (`checklistItems` and `checklistDone`). The optional step is not
/// counted. Missing data counts as zero.
({int done, int total}) checklistCounts(Map<String, dynamic>? data) {
  final items = data?['checklistItems'];
  final flags = data?['checklistDone'];
  var total = 0;
  var done = 0;
  if (items is List) {
    for (var i = 0; i < items.length; i++) {
      if (isOptionalStep(items[i])) continue;
      total++;
      if (flags is List && i < flags.length && flags[i] == true) done++;
    }
  }
  return (done: done, total: total);
}

/// The counts saved with a submitted report (`checklistCompletedCount` and
/// `checklistTotalCount`), or null when there is no count to show: an old
/// report that lacks either one, or a checklist with no required step.
({int done, int total})? savedChecklistCounts(Map<String, dynamic>? report) {
  final done = report?['checklistCompletedCount'];
  final total = report?['checklistTotalCount'];
  if (done is! num || total is! num || total <= 0) return null;
  return (done: done.toInt(), total: total.toInt());
}

/// "Required steps: X of Y completed".
String checklistSummaryLine(int done, int total) =>
    'Required steps: $done of $total completed';
