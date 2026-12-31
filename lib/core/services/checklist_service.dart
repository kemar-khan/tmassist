import 'package:flutter/foundation.dart'; // kDebugMode, debugPrint

import '../../utils/failed_checklist.dart';
import '../../utils/rag_logic.dart';
import 'rag_checklist_service.dart';

/// Makes the technician checklist from the TM documents (see
/// [RagChecklistService]). When that fails, the items are the two system steps
/// of [failedChecklistItems].
class ChecklistService {
  /// Why the latest call failed (see [failureSource]), or null.
  String? lastFailure;

  /// The result of the latest [generateChecklist] call, or null when it failed
  /// (saved as `ragProblem`, `ragCovered`, `ragPages`, `ragRemovedSteps`).
  RagChecklist? lastRag;

  Future<List<Map<String, Object>>> generateChecklist({
    required String title,
    required String description,
  }) async {
    // Reset first, so an earlier failure never carries into this call.
    lastFailure = null;
    lastRag = null;

    try {
      final rag = await RagChecklistService().generate(
        title: title,
        description: description,
      );
      lastRag = rag;
      return rag.items;
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('[RAG] ERROR in generateChecklist: $e');
        debugPrint('[RAG] STACK $st');
      }
      lastFailure = failureSource(e);
      return failedChecklistItems();
    }
  }
}
