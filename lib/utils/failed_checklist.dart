/// What the technician gets when the AI checklist could not be generated: a
/// message, and the system's own two steps so the job can still be finished.
/// Nothing here comes from the knowledge base.
library;

import 'dart:io';

import 'package:http/http.dart' show ClientException;

import 'rag_logic.dart';

/// The `checklistSource` of such a checklist; it also says why it failed.
const checklistOffline = 'offline';
const checklistUnavailable = 'unavailable';

bool isFailedChecklist(Object? source) =>
    source == checklistOffline || source == checklistUnavailable;

/// [checklistOffline] when [error] means the network could not be reached,
/// else [checklistUnavailable] (busy, timeout, daily limit or anything else).
String failureSource(Object error) =>
    error is SocketException || error is ClientException
    ? checklistOffline
    : checklistUnavailable;

const failedChecklistTitle = 'Checklist could not be generated';

String failedChecklistText(String source) => source == checklistOffline
    ? 'No internet connection. Please check your connection and try again.'
    : 'The AI service is busy. Please try again.';

/// "Diagnose on site" and the supervisor step, as in a "no matching procedure"
/// checklist, except that the first one must not say the TM documents do not
/// cover the problem: they were never checked.
List<Map<String, Object>> failedChecklistItems() {
  final steps = noMatchChecklist(const []).items;
  return [
    {
      ...steps.first,
      'detail':
          'Diagnose the problem on site and write what you find in the report '
          'notes.',
    },
    {...steps.last},
  ];
}
