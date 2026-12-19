# RAG_HANDOFF.md — how checklist generation works today (TMAssist)

Written by reading the code only. No existing file was changed to produce this report.
Secrets: none are written here. Secrets are shown as `MY_KEY` or described, never printed.
**Not found** means the code or the repo does not contain it.

Contents: 1 Packages · 2 Gemini usage · 3 Full code · 4 Knowledge base · 5 Ticket flow · 6 Firestore · 7 Checklist screen · 8 Other uses · 9 Risks

---

## 1. Packages

Taken from `pubspec.yaml` (comments removed). `google_generative_ai` is resolved to **0.4.7** in `pubspec.lock`.

````yaml
environment:
  sdk: ^3.10.0

dependencies:
  flutter:
    sdk: flutter
  firebase_core: ^4.7.0
  firebase_auth: ^6.4.0
  cloud_firestore: ^6.3.0
  provider: ^6.1.5+1
  file_picker: ^8.0.7
  image_picker: ^1.1.2
  http: ^1.2.2
  geolocator: ^12.0.0
  geocoding: ^3.0.0
  google_generative_ai: ^0.4.3
  pdf: ^3.10.8
  printing: ^5.12.0
  fl_chart: ^1.2.0
  webview_flutter: ^4.14.1
  cupertino_icons: ^1.0.8
  signature: ^6.4.0
  flutter_dotenv: ^6.0.1
  google_fonts: ^8.2.1
  shared_preferences: ^2.5.5

dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_lints: ^6.0.0
  flutter_native_splash: ^2.4.7

flutter:
  uses-material-design: true
  assets:
    - .env
    - assets/images/supervisor_icon.png
    - assets/images/customer_icon.png
    - assets/images/technician_icon.png
    - assets/images/splash_logo.png
````

No vector database, embedding or search package is present. **Not found:** any RAG, embedding, vector or retrieval code.

**How the Gemini key is stored and loaded (value not shown):**
- It is stored in a local `.env` file as `GEMINI_API_KEY=MY_KEY`. `.env` is listed in `.gitignore` (line 48), so it is not committed.
- `main.dart` calls `await dotenv.load(fileName: '.env')` before Firebase starts.
- `lib/config/app_constants.dart` reads it: `static String get geminiApiKey => dotenv.env['GEMINI_API_KEY'] ?? '';` (empty string if missing).
- `.env` is also declared under `flutter: assets:` in `pubspec.yaml`, so the file is **bundled into the built app**. The key therefore ships inside the client (see Risks).
- Every Gemini model object is created with `apiKey: AppConstants.geminiApiKey`.

---

## 2. Gemini usage

All three call sites use the **`google_generative_ai` package** (`GenerativeModel.generateContent`). There is **no raw HTTP call to Gemini** (`http` is used only for Cloudinary uploads). The model name comes from one constant: `geminiModel = 'gemini-3.5-flash-lite'` in `lib/core/config/ai_config.dart`.

| # | File | Function | Model | Purpose | When it runs | How it calls |
|---|---|---|---|---|---|---|
| 1 | `lib/core/services/ai_extraction_service.dart` | `AiExtractionService.extractTicketDetails` | `gemini-3.5-flash-lite` | Turns the customer's free text into category, title, description, address, area, phone | Submit Ticket screen, AI mode, when the customer taps the extract button (`_extractDetails`). Optional | package; plain text answer (no JSON mode); `withGeminiRetry`; 45 s limit per attempt |
| 2 | `lib/core/services/ai_classification_service.dart` | `AiClassificationService.classify` | `gemini-3.5-flash-lite` | Classifies the ticket into one of 13 subcategories, with confidence and reason | Start of every checklist generation | package; temperature 0; JSON mode; response schema with enums; `withGeminiRetry`; 15 s limit for the call including its retry |
| 3 | `lib/core/services/checklist_service.dart` | `ChecklistService.generateChecklist` | `gemini-3.5-flash-lite` | Decides, for every knowledge-base step, whether it applies, and writes detail, priority and time | Every checklist generation, after classification | package; JSON mode; `maxOutputTokens: 2048`; no schema; `withGeminiRetry`; 35 s limit for the call including its retry |

**Gemini calls per ticket, from submission to resolution**
- **Submission:** 0 or 1. One call (#1) only if the customer used AI mode. Manual form entry makes no call.
- **Checklist generation:** 2 calls (#2 and #3) each time the technician generates or regenerates. Each can retry once (after 2 s, only on 503, 429 or a network error, never on a timeout), so the maximum is 4 requests per generation.
- **Report and resolution:** 0. The report text is built in code from the checklist titles (`report_screen.dart`, `_buildReportText`: "Nothing is sent anywhere").
- **Typical total:** 3 calls (1 extraction + 2 checklist) when the checklist is generated once. More if the technician regenerates.

Related config: `lib/core/config/timeouts.dart` (`aiSuggestion` 45 s, `checklistGeneration` 60 s for the whole run, `classification` 15 s, `checklistGemini` 35 s, `slowHint` 10 s) and the retry helper `lib/utils/gemini_retry.dart`.

---

## 3. Full code

Files that call Gemini, classify the ticket (AI and keyword fallback), or build or save the checklist. Code fences use four backticks because some sources contain triple backticks.

Size rules applied:
- `checklist_service.dart` is over 600 lines. Everything is included **except the body of `_getKnowledgeBase`** (the 13 knowledge-base texts, lines 110 to 520). Section 4 describes it and shows two complete entries.
- `checklist_screen.dart` is 1523 lines. Its full code is in **section 7**, as that section asks, and is not repeated here. The functions in it that matter for this section are `runChecklistGeneration`, `confirmRegenerate`, `_handleGenerate`, `_generate`, `_saveChecklist`, `_handleToggle`, `_write` and `_openReport`.
- `submit_ticket_screen.dart` is over 600 lines. Only `_submitForm` and `_extractDetails` are included.
- `ticket_service.dart` and `auto_assignment_service.dart` are included because they decide how the category is used before any checklist exists.

### `lib/core/config/ai_config.dart`

````dart
/// The Gemini model used by both AI features: the ticket suggestion and the
/// technician checklist. Change it here only.
///
/// Sampling settings (temperature, topP, topK) are not sent: Gemini 3.x
/// models deprecate them.
const geminiModel = 'gemini-3.5-flash-lite';
````

### `lib/core/config/timeouts.dart`

````dart
/// How long the app waits for slow operations before giving up. Reads of
/// Firestore data, login, register and supervisor writes deliberately have no
/// limit here.
class Timeouts {
  Timeouts._();

  /// Gemini: the category / title suggestion on Submit Ticket.
  static const aiSuggestion = Duration(seconds: 45);

  /// Gemini: checklist generation on the technician Checklist screen. The
  /// whole run: classification ([classification]), the past-cases lookup and
  /// the checklist request ([checklistGemini]), with a little time to spare.
  static const checklistGeneration = Duration(seconds: 60);

  /// The Gemini request that classifies the ticket, retry included. When it is
  /// too slow the keyword detector is used instead.
  static const classification = Duration(seconds: 15);

  /// The Gemini request inside checklist generation, retry included. It is
  /// shorter than [checklistGeneration], so when Gemini is too slow there is
  /// still time to build the no-AI checklist from the knowledge base.
  static const checklistGemini = Duration(seconds: 35);

  /// Cloudinary uploads (customer attachment and technician proof photo).
  static const fileUpload = Duration(seconds: 45);

  /// Current position and reverse address lookup on Submit Ticket.
  static const location = Duration(seconds: 15);

  /// Creating a ticket. A timeout here does not mean the write failed: the
  /// write stays queued while the phone is offline.
  static const ticketCreate = Duration(seconds: 20);

  /// Reading the signed-in user's profile after the app starts. A bad network
  /// must not leave the start screen spinning for ever.
  static const profileLoad = Duration(seconds: 15);

  /// Waiting for Firebase to hand back the session saved on the phone at
  /// startup (no network is needed for this).
  static const authRestore = Duration(seconds: 3);

  /// How long a Gemini call may run before the "Still working…" hint shows.
  static const slowHint = Duration(seconds: 10);
}
````

### `lib/config/app_constants.dart`

````dart
import 'package:flutter_dotenv/flutter_dotenv.dart';

class AppConstants {
  static String get geminiApiKey => dotenv.env['GEMINI_API_KEY'] ?? '';
}
````

### `lib/utils/gemini_retry.dart`

````dart
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:google_generative_ai/google_generative_ai.dart';
import 'package:http/http.dart' show ClientException;

/// Whether a failed Gemini call is worth one more try: the service is
/// overloaded (HTTP 503), rate limited (429) or the network dropped. Timeouts
/// and rejected requests (400, 401, 403, a bad key, an unsupported location)
/// are never retried.
bool isRetryableGeminiError(Object error) {
  if (error is TimeoutException) return false;
  if (error is InvalidApiKey || error is UnsupportedUserLocation) return false;
  if (error is SocketException || error is ClientException) return true;

  if (error is GenerativeAIException) {
    final text = error.message.toLowerCase();
    // The SDK reports 5xx as "Server Error [503]: ..." and puts other API
    // errors into the message text.
    final status = RegExp(r'\[(\d{3})\]').firstMatch(text)?.group(1);
    if (status != null) return status == '503' || status == '429';
    return text.contains('overloaded') ||
        text.contains('resource has been exhausted') ||
        text.contains('rate limit');
  }
  return false;
}

/// Runs [call]; when it fails with a retryable error (see
/// [isRetryableGeminiError]) waits [pause] and runs it once more. At most one
/// retry. In debug builds it prints which call it was ([label]), how long each
/// attempt took and whether it was retried (never the API key).
Future<T> withGeminiRetry<T>(
  Future<T> Function() call, {
  required String label,
  Duration pause = const Duration(seconds: 2),
  bool Function(Object error)? isRetryable,
}) async {
  final retryable = isRetryable ?? isRetryableGeminiError;
  var attempt = 1;
  while (true) {
    final watch = Stopwatch()..start();
    try {
      final result = await call();
      _log(label, attempt, watch, 'ok');
      return result;
    } catch (e) {
      _log(label, attempt, watch, 'failed (${e.runtimeType})');
      if (attempt >= 2 || !retryable(e)) rethrow;
      attempt++;
      await Future<void>.delayed(pause);
    }
  }
}

void _log(String label, int attempt, Stopwatch watch, String outcome) {
  if (!kDebugMode) return;
  debugPrint(
    '[gemini:$label] attempt $attempt took ${watch.elapsedMilliseconds} ms, '
    '$outcome${attempt > 1 ? ' (retried)' : ''}',
  );
}
````

### `lib/core/services/ai_extraction_service.dart`

````dart
import 'package:google_generative_ai/google_generative_ai.dart';
import '../../config/app_constants.dart';
import '../config/ai_config.dart';
import '../constants/service_areas.dart';
import '../../utils/gemini_retry.dart';
import '../config/timeouts.dart';
import '../../utils/phone_clean.dart';

class AiExtractionService {
  late final GenerativeModel _model;

  AiExtractionService() {
    _model = GenerativeModel(
      model: geminiModel,
      apiKey: AppConstants.geminiApiKey,
    );
  }

  Future<Map<String, String>> extractTicketDetails(String userInput) async {
    final prompt =
        '''
You are an AI assistant for a telecommunications company called TM (Telekom Malaysia).
A customer has described their issue in natural language.

First, determine if the input is a relevant technical or service complaint (network, hardware, software, billing, location, or general service issues).
If the input is random words, gibberish, or completely unrelated to any service issue, set isRelevant to "false" and leave all other fields empty.

Your job is to extract the following fields:
- isRelevant: "true" if the input is a valid issue description, "false" if it is gibberish or irrelevant
- category: must be exactly one of "Network", "Hardware", "Software", "Other", using these definitions:
    * Network: no internet, red light or LOS, slow or unstable internet, frequent disconnections, wifi coverage or weak wifi signal, a forgotten or wrong Wi-Fi password, or devices that cannot join the Wi-Fi, or a wired PC or STB not connecting to the router (LAN light off).
    * Hardware: modem, ONU, router or TV box not powering on, dead or damaged devices, damaged cables, ports or connectors, loose or broken parts.
    * Software: TV or IPTV problems (no signal on the TV box, channels not loading), home phone or voice problems (no dial tone, cannot make or receive calls), websites not opening or DNS problems, PPPoE (internet login) username or password problems, account login problems, service or VLAN configuration.
    * Other: relevant service requests that are not a technical fault, such as billing or account enquiries, new installation or relocation, package changes, or general questions.
- title: a short, clear summary of the issue (max 10 words)
- description: a clean version of the customer's description in English, keeping the customer's own words for symptoms and devices
- address: the location mentioned by the customer, or empty string if not mentioned
- area: must be exactly one of these values: ${ServiceAreas.all.map((a) => '"$a"').join(', ')}. If the customer mentions a neighbourhood, township or taman that is inside one of the listed cities, choose that listed city (for example, Brickfields is in Kuala Lumpur and SS2 is in Petaling Jaya). Use "Other" only if the location is outside all listed cities, or if no location is mentioned or the location is unclear. Never output a value that is not in the list.
- phone: the customer's phone number, ONLY if the customer wrote one in their message. If no phone number is written, return an empty string. Never guess, never invent, and never copy a number from anywhere else.
  * Do not return other numbers as a phone number, such as account numbers, ticket IDs, house or lot numbers, port numbers, VLAN IDs, speeds (for example 300Mbps), dates or times.
  * Malaysian numbers look like 012-345 6789, 0123456789, 03-1234 5678, +60 12-345 6789 or 6012 3456789. Return it exactly as the customer wrote it.

Category rules:
- TV, home phone, website or DNS, and account or configuration problems are Software, even if the customer says "no signal" or "not working".
- Use Network only for connectivity or line problems affecting the internet itself.
- ONU or ONT registration or authentication problems, including "not authenticated", are Network. PPPoE username, password, login or authentication problems are Software.
- Wi-Fi problems, including a forgotten or wrong Wi-Fi password, are Network. Only PPPoE (internet login on the router) username or password problems are Software.
- Prefer Network, Hardware or Software whenever the complaint is a technical fault. Use Other only as a last resort.
- If the ticket mentions more than one issue, choose the category of the main complaint.

Language rules:
- The customer may write in English or Malay. Always write title and description in English.
- In the description, keep the customer's own key terms for devices and services unchanged (for example "TV box", "home phone", "website", "wifi", "router", "ONU", "VLAN"). Do not replace them with generic words.
- Keep the customer's own words for the symptom (for example 'internet is down', 'red light', 'slow', 'keeps disconnecting'). Do not replace them with different wording.

Customer input:
"$userInput"

Respond ONLY with a valid JSON object. No explanation, no markdown, no extra text.
Format (this is only a template; never copy any text from it, and use only what the customer wrote):
{
  "isRelevant": "true or false",
  "category": "one of Network, Hardware, Software, Other",
  "title": "short summary in English, max 10 words",
  "description": "the customer's description in English, keeping their own key words",
  "address": "location mentioned, or empty string",
  "area": "one value from the area list above",
  "phone": "phone number written by the customer, or empty string"
}
''';

    try {
      final content = [Content.text(prompt)];
      // One retry after 2 s on 503 / 429 / network errors; never on a timeout.
      final response = await withGeminiRetry(
        () => _model.generateContent(content).timeout(Timeouts.aiSuggestion),
        label: 'suggestion',
      );
      return parseExtraction(response.text ?? '');
    } catch (e) {
      throw Exception('AI extraction failed: $e');
    }
  }

  /// Reads the AI's answer (code fences are removed first). Every key is
  /// always present; a missing value is an empty string. `phone` is cleaned
  /// by [cleanExtractedPhone] and is empty unless it is a valid number.
  static Map<String, String> parseExtraction(String responseText) {
    final cleaned = responseText
        .replaceAll('```json', '')
        .replaceAll('```', '')
        .trim();

    final Map<String, dynamic> parsed = _parseJson(cleaned);

    return {
      'isRelevant': parsed['isRelevant']?.toString() ?? 'true',
      'category': parsed['category']?.toString() ?? '',
      'title': parsed['title']?.toString() ?? '',
      'description': parsed['description']?.toString() ?? '',
      'address': parsed['address']?.toString() ?? '',
      'area': parsed['area']?.toString() ?? '',
      'phone': cleanExtractedPhone(parsed['phone']?.toString()),
    };
  }

  static Map<String, dynamic> _parseJson(String text) {
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');

    if (start == -1 || end == -1) {
      throw Exception('No valid JSON found in response');
    }

    final jsonString = text.substring(start, end + 1);

    return {
      'isRelevant': _extractField(jsonString, 'isRelevant'),
      'category': _extractField(jsonString, 'category'),
      'title': _extractField(jsonString, 'title'),
      'description': _extractField(jsonString, 'description'),
      'address': _extractField(jsonString, 'address'),
      'area': _extractField(jsonString, 'area'),
      'phone': _extractField(jsonString, 'phone'),
    };
  }

  static String _extractField(String json, String field) {
    final pattern = RegExp('"$field"\\s*:\\s*"(.*?)"', dotAll: true);
    final match = pattern.firstMatch(json);
    return match?.group(1)?.trim() ?? '';
  }
}
````

### `lib/core/services/ai_classification_service.dart`

````dart
import 'package:flutter/foundation.dart'; // kDebugMode, debugPrint
import 'package:google_generative_ai/google_generative_ai.dart';
import '/config/app_constants.dart';
import '../../utils/classification_parse.dart';
import '../../utils/gemini_retry.dart';
import '../config/ai_config.dart';
import '../config/timeouts.dart';

/// [CLASSIFY] debug output, debug builds only. Only prompt and response text
/// is printed, never the API key or a header.
void _dbg(String message) {
  if (kDebugMode) debugPrint(message);
}

/// The classification prompt for one ticket. [category] is only a hint.
String buildClassificationPrompt({
  required String category,
  required String title,
  required String description,
}) {
  return '''
You are an AI assistant for TM (Telekom Malaysia). Classify the customer ticket below into exactly one issue type.

=== ALLOWED ISSUE TYPES ===
- fiber_loss: No optical signal or total loss of the fibre link (red light, LOS). Causes: damaged or dirty fibre, or a fault between the OLT and the customer.
- onu_auth_failure: The ONU is not authenticated or registered with the OLT. Causes: ONU password missing or wrong, or an ONU brand that does not match the OLT.
- wifi_issue: Wi-Fi coverage, signal or connection problems on the customer's devices. Causes: poor router placement, interference from other 2.4GHz devices, too many devices, or a Wi-Fi password mismatch.
- speed_degradation: The internet works but is slower than the plan. Causes: weak optical link, a shared PON port, or a poor LAN cable between the ONU and the premise gateway.
- intermittent: The connection keeps dropping and coming back. Causes: loose or dirty connectors, a bent patch cord, or unstable ONU power.
- ont_failure: The ONU/ONT has no power or a hardware fault. Causes: faulty power adapter or power port, or a faulty unit.
- router_failure: The customer's own router or modem is faulty. Causes: no power or a crashed router, the WAN or Wi-Fi light off, or a wiped configuration after a reset.
- cable_damage: A physically damaged fibre patch cord, connector, fibre wall socket, or the LAN cable between the ONU and the router (kinked, crushed, loose or scratched).
- pppoe_auth: The internet login fails. Causes: wrong PPPoE username or password on the router, a suspended account, or the wrong WAN type.
- vlan_config: IPTV, TV box or service VLAN problems (voice 400, internet 500, IPTV 600). Causes: wrong service VLAN, or the STB on the wrong port.
- voip_issue: The home phone or voice service is faulty. Causes: VoIP not configured on the ONU, the phone on the wrong port, or the voice VLAN wrong.
- lan_connection: A wired PC or the STB does not connect to the router (LAN light off, no wired connection). Causes: a loose or faulty LAN cable between the router and the device, the device switched off, or a faulty LAN port on the router or the device.
- general: Billing, account, package, installation or relocation requests, websites or apps that do not open while the connection works, or an issue that is not a clear technical fault or is too unclear to place.

=== TICKET ===
Category (hint only): $category
Title: $title
Description: $description

=== RULES ===
- Classify by the main complaint of the ticket.
- Pay attention to negation. For example, "no red light" means the light is NOT red, so it does not point to fiber_loss.
- A Wi-Fi password problem is wifi_issue, not pppoe_auth. pppoe_auth is only for the internet login (PPPoE) on the router.
- Use general for requests that are not a fault, or when the issue is unclear.
- The category is a hint, not a constraint. Choose the issue type that the title and description describe, even if it is in a different category.
- Base your answer only on what the ticket says. Do not invent details.

Respond ONLY with a valid JSON object, with no markdown and no extra text:
{
  "subcategory": "one allowed issue type from the list above",
  "confidence": "high, medium or low",
  "reason": "one short English sentence, max 25 words, based only on what the ticket says"
}
''';
}

/// Asks Gemini which issue type a ticket is. Never throws: any failure,
/// timeout or unusable answer gives null, and the caller uses the keyword
/// detector instead.
class AiClassificationService {
  AiClassificationService({GenerativeModel? model})
    : _model =
          model ??
          GenerativeModel(
            model: geminiModel,
            apiKey: AppConstants.geminiApiKey,
            generationConfig: GenerationConfig(
              temperature: 0,
              responseMimeType: 'application/json',
              responseSchema: classificationSchema,
            ),
          );

  final GenerativeModel _model;

  Future<AiClassification?> classify({
    required String category,
    required String title,
    required String description,
  }) async {
    final prompt = buildClassificationPrompt(
      category: category,
      title: title,
      description: description,
    );

    _dbg('[CLASSIFY] >>> PROMPT');
    for (final line in prompt.split('\n')) {
      _dbg('[CLASSIFY] $line');
    }
    _dbg('[CLASSIFY] <<< END PROMPT');

    try {
      final content = [Content.text(prompt)];
      final response = await withGeminiRetry(
        () => _model.generateContent(content),
        label: 'classify',
      ).timeout(Timeouts.classification);
      final text = response.text ?? '';
      _dbg('[CLASSIFY] >>> RAW RESPONSE');
      for (final line in text.split('\n')) {
        _dbg('[CLASSIFY] $line');
      }
      _dbg('[CLASSIFY] <<< END RESPONSE');

      final result = parseClassificationResponse(text);
      if (result == null) {
        _dbg('[CLASSIFY] invalid or incomplete answer; the rules will be used');
      }
      return result;
    } catch (e) {
      _dbg('[CLASSIFY] ERROR ${e.runtimeType}: $e; the rules will be used');
      return null;
    }
  }
}
````

### `lib/utils/classification_parse.dart`

````dart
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
````

### `lib/core/services/subcategory_detector.dart`

````dart
/// The outcome of [SubcategoryDetector.detect].
class SubcategoryResult {
  const SubcategoryResult({
    required this.subcategory,
    required this.confidence,
    required this.score,
    required this.matchedTerms,
  });

  /// One of the knowledge-base subcategories, or `general` when nothing
  /// matched.
  final String subcategory;

  /// `high`, `medium` or `low` (`low` only for the `general` fallback).
  final String confidence;

  /// Sum of the weights of the matched terms, plus the category bonus.
  final int score;

  /// The terms of the winning subcategory that were found in the text.
  final List<String> matchedTerms;
}

/// A keyword and how strongly it points to a subcategory.
class _Term {
  const _Term(this.text, this.weight, {this.wholeWord = false});
  final String text;
  final int weight;

  /// Match as a whole word even though the term is longer than 4 characters
  /// (for example "voice", which must not match inside "invoice").
  final bool wholeWord;
}

/// Finds the issue type of a ticket from its words. Pure Dart: no Firebase and
/// no Gemini. Every subcategory has weighted keywords; the one with the highest
/// score wins.
class SubcategoryDetector {
  SubcategoryDetector._();

  /// Order used to break a tie between two subcategories with the same score:
  /// the more specific, more distinctive service faults come first, and the
  /// broad connectivity and Wi-Fi symptoms come last.
  static const tiePriority = <String>[
    'onu_auth_failure',
    'voip_issue',
    'ont_failure',
    'vlan_config',
    'lan_connection',
    'pppoe_auth',
    'intermittent',
    'fiber_loss',
    'speed_degradation',
    'cable_damage',
    'router_failure',
    'wifi_issue',
  ];

  /// Subcategories that belong to each Gemini category. The category is only
  /// a hint (+1), never a gate.
  static const _categorySubcategories = <String, Set<String>>{
    'network': {
      'fiber_loss',
      'onu_auth_failure',
      'speed_degradation',
      'intermittent',
      'wifi_issue',
      'lan_connection',
    },
    'hardware': {'ont_failure', 'cable_damage', 'router_failure'},
    'software': {'vlan_config', 'voip_issue', 'pppoe_auth'},
  };

  /// A device that is dead or has no power is an ONT fault whatever else the
  /// text says. "dead" alone is not here: "internet is dead" is a network
  /// fault.
  static const _powerFaultTerms = <String>[
    'not turning on',
    'no power',
    'not powering',
    'power led',
    'power adapter',
  ];

  // Weight 3: distinctive service terms and power faults.
  // Weight 2: clear symptoms.
  // Weight 1: weak words that appear in many kinds of tickets.
  static const _table = <String, List<_Term>>{
    'onu_auth_failure': [
      _Term('onu password', 3),
      _Term('auth led', 3),
      _Term('auth light', 3),
      _Term('not authenticated', 3),
      _Term('not registered', 2),
      _Term('register back', 2),
      // Malay
      _Term('register balik', 2),
    ],
    'voip_issue': [
      _Term('voip', 3),
      _Term('telephone', 3),
      _Term('landline', 3),
      _Term('dial tone', 3),
      _Term('tel1', 3),
      _Term('tel2', 3),
      _Term('home phone', 3),
      _Term('phone line', 3),
      _Term('voice', 1, wholeWord: true),
      // Malay
      _Term('telefon rumah', 3),
      _Term('talian telefon', 3),
      _Term('nada dail', 3),
      _Term('tak boleh buat panggilan', 3),
    ],
    'ont_failure': [
      _Term('not turning on', 3),
      _Term('no power', 3),
      _Term('not powering', 3),
      _Term('power led', 3),
      _Term('power adapter', 3),
      _Term('ont', 2),
      _Term('onu', 2),
      _Term('no light', 2),
      // Malay
      _Term('tak hidup', 3),
      _Term('tidak menyala', 3),
      _Term('tiada kuasa', 3),
      _Term('adapter rosak', 3),
      _Term('semua lampu padam', 3),
      _Term('lampu padam', 3),
      _Term('all lights off', 3),
    ],
    'vlan_config': [
      _Term('vlan', 3),
      _Term('iptv', 3),
      _Term('hypptv', 3),
      _Term('tv box', 3),
      _Term('tv channel', 3),
      _Term('set top box', 3),
      _Term('set-top', 3),
      _Term('misconfigured', 3),
      _Term('tv', 3),
      _Term('configuration', 2),
      _Term('setup', 1),
      // Malay
      _Term('siaran', 2),
      _Term('saluran', 2),
      _Term('stb', 2),
    ],
    'lan_connection': [
      _Term('lan port', 3),
      _Term('lan cable', 3),
      _Term('lan light', 3),
      _Term('lan led', 3),
      _Term('ethernet cable', 3),
      _Term('network cable', 3),
      _Term('rj45', 3),
      _Term('wired connection', 3),
      _Term('wired', 2, wholeWord: true),
      // Malay
      _Term('kabel lan', 3),
      _Term('port lan', 3),
      _Term('lampu lan', 3),
      _Term('kabel ethernet', 3),
    ],
    'pppoe_auth': [
      _Term('pppoe', 3),
      _Term('password', 2),
      _Term('authentication', 2),
      _Term('login', 2),
      _Term('log in', 2),
      _Term('credential', 2),
      _Term('username', 2),
    ],
    'intermittent': [
      _Term('intermittent', 3),
      _Term('disconnect', 2),
      _Term('dropping', 2),
      _Term('unstable', 2),
      _Term('not stable', 2),
      _Term('keeps cutting', 2),
      _Term('on and off', 2),
      _Term('cuts off', 2),
      _Term('cut off', 2),
      _Term('random', 1),
      _Term('comes back', 1),
      // Malay
      _Term('kejap ada kejap tak ada', 3),
      _Term('putus-putus', 2),
      _Term('terputus', 2),
      _Term('selalu putus', 2),
      _Term('tak stabil', 2),
      _Term('putus sambung', 2),
      _Term('kejap ada kejap tak', 3),
      _Term('sambung putus', 2),
    ],
    'fiber_loss': [
      _Term('los', 2),
      _Term('fiber', 1),
      _Term('fibre', 1),
      _Term('no internet', 2),
      _Term('red light', 2),
      _Term('no connection', 2),
      _Term('signal loss', 2),
      _Term('completely down', 2),
      _Term('total outage', 2),
      _Term('link led', 2),
      _Term('internet is dead', 2),
      _Term('internet dead', 2),
      // Whole-word, so "internet download" does not match "internet down".
      _Term('internet down', 2, wholeWord: true),
      _Term('internet is down', 2, wholeWord: true),
      _Term('internet not working', 2, wholeWord: true),
      _Term('internet outage', 2, wholeWord: true),
      _Term('internet mati', 2, wholeWord: true),
      _Term('internet tak jalan', 2, wholeWord: true),
      _Term('internet connection down', 2, wholeWord: true),
      _Term('internet connection is down', 2, wholeWord: true),
      _Term('internet connection has been down', 2, wholeWord: true),
      _Term('no signal', 1),
      // Malay
      _Term('line putus', 3),
      _Term('tiada internet', 2),
      _Term('tak ada internet', 2),
      _Term('tak dapat internet', 2),
      _Term('lampu merah', 2),
    ],
    'speed_degradation': [
      _Term('buffering', 2),
      _Term('lagging', 2),
      _Term('low speed', 2),
      _Term('slow', 1),
      _Term('slower', 1),
      _Term('speed', 1),
      _Term('mbps', 1),
      // Malay
      _Term('lambat', 1),
      _Term('perlahan', 1),
      _Term('kelajuan', 1),
    ],
    'cable_damage': [
      _Term('cable', 2),
      _Term('loose', 2),
      _Term('damaged', 2),
      _Term('broken', 2),
      _Term('connector', 2),
      _Term('patch cord', 2),
      _Term('bent', 2),
      _Term('port', 1),
      // Malay
      _Term('kabel rosak', 3),
      _Term('wayar putus', 3),
      _Term('kabel longgar', 3),
    ],
    'router_failure': [
      _Term('router', 2),
      _Term('ethernet', 2),
      _Term('admin page', 2),
      _Term('lan', 1),
      _Term('cannot access', 1),
      _Term('router is broken', 2, wholeWord: true),
    ],
    'wifi_issue': [
      _Term('weak signal', 2),
      _Term('cannot connect', 2),
      _Term('no wifi', 2),
      _Term('wifi', 1),
      _Term('wi-fi', 1),
      _Term('wireless', 1),
      // Malay
      _Term('wifi lemah', 2),
      _Term('isyarat lemah', 2),
      _Term('tak boleh sambung wifi', 2),
      _Term('tak boleh connect', 2),
      _Term('tak dapat connect', 2),
    ],
  };

  /// Whether [term] is in [text] (already lowercase). Terms of 4 characters or
  /// fewer, and terms marked [wholeWord], match whole words (with an optional
  /// s, ed, ing or ly); other longer terms match anywhere.
  static bool termMatches(String text, String term, {bool wholeWord = false}) {
    if (wholeWord || term.length <= 4) {
      return RegExp(
        '\\b${RegExp.escape(term)}(s|ed|ing|ly)?\\b',
      ).hasMatch(text);
    }
    return text.contains(term);
  }

  static SubcategoryResult detect({
    required String category,
    required String title,
    required String description,
  }) {
    final text = '$title $description'.toLowerCase();

    // A power fault beats everything else, unless the text also has an ONU
    // authentication term: "power LED on but auth LED red" is an auth fault.
    final power = [
      for (final t in _powerFaultTerms)
        if (termMatches(text, t)) t,
    ];
    final authMatched = _table['onu_auth_failure']!.any(
      (t) => termMatches(text, t.text, wholeWord: t.wholeWord),
    );
    if (power.isNotEmpty && !authMatched) {
      return SubcategoryResult(
        subcategory: 'ont_failure',
        confidence: 'high',
        score: power.length * 3,
        matchedTerms: power,
      );
    }

    // The power override was skipped because of an auth term: the category
    // hint then helps only onu_auth_failure, so it cannot push a power
    // subcategory (ont_failure) past the explicit auth term.
    final authOnlyBonus = power.isNotEmpty && authMatched;

    final scored = _scoreAll(text, category, authOnlyBonus);

    if (scored.isEmpty) {
      return const SubcategoryResult(
        subcategory: 'general',
        confidence: 'low',
        score: 0,
        matchedTerms: [],
      );
    }

    final top = scored.first;
    final runnerUp = scored.length > 1 ? scored[1] : null;
    final clear = runnerUp == null || top.score - runnerUp.score >= 1;
    final confidence = top.score >= 3 && clear ? 'high' : 'medium';

    return SubcategoryResult(
      subcategory: top.subcategory,
      confidence: confidence,
      score: top.score,
      matchedTerms: top.matched,
    );
  }

  /// Every subcategory that has at least one matched term, best first (ties
  /// in [tiePriority] order), with its score and matched terms. For
  /// diagnostics: the runner-up is the second entry. [detect] uses the same
  /// scoring, so the first entry is its answer (a power-fault override aside).
  static List<SubcategoryResult> rank({
    required String category,
    required String title,
    required String description,
  }) {
    final text = '$title $description'.toLowerCase();
    final power = [
      for (final t in _powerFaultTerms)
        if (termMatches(text, t)) t,
    ];
    final authMatched = _table['onu_auth_failure']!.any(
      (t) => termMatches(text, t.text, wholeWord: t.wholeWord),
    );
    final scored = _scoreAll(text, category, power.isNotEmpty && authMatched);
    return [
      for (final s in scored)
        SubcategoryResult(
          subcategory: s.subcategory,
          confidence: '',
          score: s.score,
          matchedTerms: s.matched,
        ),
    ];
  }

  static List<_Scored> _scoreAll(
    String text,
    String category,
    bool authOnlyBonus,
  ) {
    final hinted =
        _categorySubcategories[category.trim().toLowerCase()] ??
        const <String>{};

    final scored = <_Scored>[];
    _table.forEach((subcategory, terms) {
      final matched = [
        for (final t in terms)
          if (termMatches(text, t.text, wholeWord: t.wholeWord)) t,
      ];
      if (matched.isEmpty) return;
      var score = matched.fold<int>(0, (sum, t) => sum + t.weight);
      // The category only adds to a subcategory that already has a match.
      if (hinted.contains(subcategory) &&
          (!authOnlyBonus || subcategory == 'onu_auth_failure')) {
        score += 1;
      }
      scored.add(
        _Scored(subcategory, score, [for (final t in matched) t.text]),
      );
    });

    scored.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      return tiePriority
          .indexOf(a.subcategory)
          .compareTo(tiePriority.indexOf(b.subcategory));
    });
    return scored;
  }
}

class _Scored {
  _Scored(this.subcategory, this.score, this.matched);
  final String subcategory;
  final int score;
  final List<String> matched;
}
````

### `lib/core/services/checklist_service.dart` (all except the body of `_getKnowledgeBase`)

````dart
﻿import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart'; // kDebugMode, debugPrint
import 'package:google_generative_ai/google_generative_ai.dart';
import '/config/app_constants.dart';
import '../../utils/gemini_retry.dart';
import 'subcategory_detector.dart';
import 'ai_classification_service.dart';
import '../../utils/classification_parse.dart';
import '../../utils/similar_cases.dart';
import '../../utils/checklist_kb.dart';
import '../../utils/checklist_parse.dart';
import '../config/timeouts.dart';
import '../config/ai_config.dart';

/// TEMP-DEBUG [CHECKLIST] output: the text sent to Gemini and what comes back.
/// Printed only in debug builds, in pieces so long responses are not cut off.
/// It never includes the API key or any header: only prompt and response text.
void _dbg(String message) {
  if (kDebugMode) debugPrint(message);
}

void _classifyLog(String message) {
  if (kDebugMode) debugPrint(message);
}

class ChecklistService {
  late final GenerativeModel _model;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  ChecklistService() {
    _model = GenerativeModel(
      model: geminiModel,
      apiKey: AppConstants.geminiApiKey,
      generationConfig: GenerationConfig(
        responseMimeType: 'application/json',
        // Cuts off a runaway (repeating) response; it then fails to parse and
        // the no-AI fallback checklist is used.
        maxOutputTokens: 2048,
      ),
    );
  }

  /// True when the latest [generateChecklist] call could not use the AI and
  /// built the checklist from the knowledge base instead.
  bool lastUsedFallback = false;

  /// The whole knowledge-base entry text, for tests.
  @visibleForTesting
  static String knowledgeBaseFor(String subcategory) =>
      _getKnowledgeBase(subcategory);

  /// The safety notes of the knowledge-base entry of [subcategory], exactly as
  /// written there (no AI). Empty when the entry has none.
  static List<String> safetyNotesFor(String subcategory) =>
      safetyNotesFromKb(_getKnowledgeBase(subcategory));

  /// The numbered Field Procedures of the knowledge-base entry of
  /// [subcategory], exactly as written there (no AI).
  static List<String> fieldProceduresFor(String subcategory) =>
      fieldProceduresFromKb(_getKnowledgeBase(subcategory));

  /// The no-AI checklist for [subcategory]: one item per numbered Field
  /// Procedure of its knowledge-base entry (see [fallbackChecklistFromKb]).
  static List<Map<String, Object>> fallbackChecklistFor(String subcategory) =>
      fallbackChecklistFromKb(_getKnowledgeBase(subcategory));

  /// The keyword detector's result of the latest [generateChecklist] call
  /// (saved as `ruleSubcategory`, `ruleConfidence`).
  SubcategoryResult? lastDetection;

  /// Gemini's validated classification of the latest call, or null when it
  /// failed (saved as `aiSubcategory`, `aiConfidence`, `aiReason`).
  AiClassification? lastAiClassification;

  /// The subcategory the latest call used, and its source (saved as
  /// `detectedSubcategory`, `detectedConfidence`, `classificationSource`).
  ClassificationDecision? lastDecision;

  final AiClassificationService _classifier = AiClassificationService();

  /// The issue type of the ticket, found by [SubcategoryDetector] (weighted
  /// keywords; the category is only a hint). `general` when nothing matched;
  /// the knowledge base then uses its general entry.
  String _detectSubcategory(String category, String title, String description) {
    final result = SubcategoryDetector.detect(
      category: category,
      title: title,
      description: description,
    );

    lastDetection = result;

    // TEMP-DEBUG [CHECKLIST] start
    _dbg(
      '[CHECKLIST] subcategory=${result.subcategory} '
      'confidence=${result.confidence} score=${result.score} '
      'matched=${result.matchedTerms}',
    );
    if (result.subcategory == 'general') {
      _dbg(
        '[CHECKLIST] USING FALLBACK subcategory general (no keyword matched)',
      );
    }
    // TEMP-DEBUG [CHECKLIST] end

    return result.subcategory;
  }

  // ... static String _getKnowledgeBase(String subcategory) { switch (subcategory) { ... } }
  //     OMITTED HERE: the 13 knowledge-base text entries (section 4 shows two complete ones).

  // --- Fetch Similar Past Tickets WITH Resolution Notes ---
  /// Past cases of the SAME subcategory only (at most 3), or null when none
  /// qualify, in which case the prompt has no past-cases section at all.
  Future<String?> _getSimilarTicketsContext(
    String category,
    String subcategory,
    String currentTicketId,
  ) async {
    try {
      // Same query as before (category + status, so no new index); the
      // subcategory filter is applied here in Dart.
      final ticketSnapshot = await _firestore
          .collection('tickets')
          .where('category', isEqualTo: category)
          .where('status', whereIn: ['RESOLVED', 'CLOSED'])
          .limit(20)
          .get();

      // Only tickets saved with this subcategory can qualify, so only their
      // reports are read.
      final docs = [
        for (final d in ticketSnapshot.docs)
          if (d.id != currentTicketId &&
              d.data()['detectedSubcategory']?.toString() == subcategory)
            d,
      ];

      if (docs.isEmpty) {
        _dbg(
          '[CHECKLIST] NO past cases section (no RESOLVED/CLOSED ticket of category $category with subcategory $subcategory)',
        ); // TEMP-DEBUG [CHECKLIST]
        return null;
      }

      final reports = await Future.wait([
        for (final d in docs) _firestore.collection('reports').doc(d.id).get(),
      ]);

      final data = <String, Map<String, dynamic>>{};
      final reportOf = <String, Map<String, dynamic>>{};
      final candidates = <SimilarCandidate>[];
      for (var i = 0; i < docs.length; i++) {
        final doc = docs[i];
        final report = reports[i];
        final reportData = report.exists
            ? (report.data() ?? <String, dynamic>{})
            : <String, dynamic>{};
        data[doc.id] = doc.data();
        reportOf[doc.id] = reportData;
        candidates.add(
          SimilarCandidate(
            id: doc.id,
            subcategory: doc.data()['detectedSubcategory']?.toString(),
            // Only the human-written technician notes are used.
            notes: report.exists
                ? reportData['technicianNotes']?.toString()
                : null,
          ),
        );
      }

      final selection = chooseSimilarCases(
        candidates,
        currentSubcategory: subcategory,
        currentTicketId: currentTicketId,
      );

      if (selection.chosen.isEmpty) {
        _dbg(
          '[CHECKLIST] NO past cases section (tickets with subcategory $subcategory had no meaningful technician notes)',
        ); // TEMP-DEBUG [CHECKLIST]
        return null;
      }

      final buffer = StringBuffer();
      buffer.writeln(
        'Past resolved "$category" tickets (same subcategory: $subcategory):',
      );
      buffer.writeln();

      var count = 0;
      for (final candidate in selection.chosen) {
        final notes = (reportOf[candidate.id]?['technicianNotes'] ?? '')
            .toString()
            .trim();
        count++;
        buffer.writeln('--- Past Case $count ---');
        buffer.writeln('Technician note: $notes');
        buffer.writeln();
      }

      return buffer.toString();
    } catch (e, st) {
      // TEMP-DEBUG [CHECKLIST] start
      _dbg('[CHECKLIST] ERROR in _getSimilarTicketsContext: $e');
      _dbg('[CHECKLIST] STACK $st');
      _dbg(
        '[CHECKLIST] ERROR ... leaving the past cases section out of the prompt',
      );
      // TEMP-DEBUG [CHECKLIST] end
      return null;
    }
  }

  // --- Generate Checklist ---
  Future<List<Map<String, Object>>> generateChecklist({
    required String ticketId,
    required String category,
    required String title,
    required String description,
  }) async {
    // Reset first, so an earlier fallback never carries into this call.
    lastUsedFallback = false;
    lastAiClassification = null;
    lastDecision = null;

    // Step 4: Classify into subcategory. The keyword detector always runs
    // (local and free); Gemini's answer wins when it is valid.
    final ruleSubcategory = _detectSubcategory(category, title, description);
    final rule = lastDetection!;
    final ai = await _classifier.classify(
      category: category,
      title: title,
      description: description,
    );
    final decision = decideClassification(
      ai: ai,
      ruleSubcategory: rule.subcategory,
      ruleConfidence: rule.confidence,
    );
    lastAiClassification = ai;
    lastDecision = decision;
    final subcategory = decision.subcategory;
    _classifyLog(
      '[CLASSIFY] final=$subcategory confidence=${decision.confidence} '
      'source=${decision.source} (ai=${ai?.subcategory}, rule=$ruleSubcategory)',
    );

    // Step 5: Retrieve subcategory-specific knowledge base
    final knowledgeBase = _getKnowledgeBase(subcategory);

    // TEMP-DEBUG [CHECKLIST] start
    _dbg('[CHECKLIST] category=$category subcategory=$subcategory');
    _dbg('[CHECKLIST] KB length=${knowledgeBase.length}');
    _dbg(
      '[CHECKLIST] KB first 120 chars: ${knowledgeBase.substring(0, knowledgeBase.length < 120 ? knowledgeBase.length : 120).replaceAll('\n', ' ')}',
    );
    // TEMP-DEBUG [CHECKLIST] end

    // Step 5: Retrieve past resolved cases with resolution notes
    final similarTickets = await _getSimilarTicketsContext(
      category,
      subcategory,
      ticketId,
    );

    // The past cases section exists only when same-subcategory cases do.
    final pastCasesSection = similarTickets == null
        ? ''
        : '=== PAST RESOLVED CASES (extra detail only) ===\n'
              '$similarTickets\n';

    // Step 6: Construct prompt
    final kbSteps = fieldProceduresFromKb(knowledgeBase);
    final stepCount = kbSteps.length;
    final prompt =
        '''
You are an AI assistant for TM (Telekom Malaysia) field technicians.
Your job is to generate a specific, actionable troubleshooting checklist based on the ticket below.

=== TM KNOWLEDGE BASE — "$category" / "$subcategory" ISSUE ===
$knowledgeBase

$pastCasesSection=== CURRENT TICKET TO SOLVE ===
Category: $category
Detected Issue Type: $subcategory
Issue Title: $title
Customer Description: $description



=== YOUR TASK ===
The knowledge base's Field Procedures are numbered 1 to $stepCount. Go through every one of them, in order, and decide for each whether it applies to THIS ticket. The app builds the checklist from your answers.
Use the knowledge base for correct TM procedures, tools, and acceptable value ranges.
If past cases are given, use them only to add detail. They must never add steps, tools, systems or values that are not in the knowledge base. If a past case conflicts with the knowledge base, follow the knowledge base.

Return a JSON array with exactly one object per knowledge-base step, for steps 1 to $stepCount, in order. Each object has:
- step: the step number from the knowledge base
- applies: true or false
- detail: specific instruction relevant to this exact ticket (1-2 short sentences, max 40 words, mention specific TM tools, settings, or values where applicable). Only if applies is true
- priority: exactly one of "High", "Medium", or "Low". Only if applies is true
- estimatedTime: realistic time like "5 mins", "10 mins", "15 mins", "30 mins". Only if applies is true

Rules:
- A step applies if it could be needed while resolving THIS ticket, including conditional follow-up steps that the likely fix would trigger (for example, a step that applies 'after any ONU replacement' when the ONU may need replacing). A step does not apply only if it clearly cannot apply to this ticket. A short checklist is correct when only a few steps apply.
- Do not merge steps, repeat steps, or add steps that are not in the knowledge base. Use only the step numbers 1 to $stepCount.
- Assign priority so it never rises down the list (all High items first, then Medium, then Low); physical and link checks come before any configuration change.
- Use abbreviations exactly as written in the knowledge base (ONU, PG, STB and so on). Do not expand them or invent new abbreviations.
- High = directly targets most likely root cause for this specific issue type
- Medium = important verification or diagnostic step
- Low = good practice check, less likely root cause
- Reference specific TM values only when they appear in the knowledge base above (e.g. VLAN 400/500/600, ONU sensitivity -28 dBm, throughput at least 90% of plan). Do not invent values.
- Details must only use tools and values from the knowledge base. Do NOT generate generic steps that could apply to any IT issue.
- If the knowledge base has Safety Notes, include each relevant note in the detail of the step it applies to (for example the step that changes settings).

Respond ONLY with a valid JSON array. No explanation, no markdown, no preamble.
[
  {
    "step": 1,
    "applies": true,
    "detail": "Specific instruction referencing this ticket and TM procedures.",
    "priority": "High",
    "estimatedTime": "10 mins"
  },
  {
    "step": 2,
    "applies": false
  }
]''';

    try {
      // TEMP-DEBUG [CHECKLIST] start
      _dbg('[CHECKLIST] >>> PROMPT');
      for (final line in prompt.split('\n')) {
        _dbg('[CHECKLIST] $line');
      }
      _dbg('[CHECKLIST] <<< END PROMPT');
      // TEMP-DEBUG [CHECKLIST] end
      final content = [Content.text(prompt)];
      final stopwatch = Stopwatch()..start();
      // One retry after 2 s on 503 / 429 / network errors; never on a timeout.
      // The whole request, retry included, is limited so that a slow Gemini
      // still leaves time for the no-AI fallback below.
      final response = await withGeminiRetry(
        () => _model.generateContent(content),
        label: 'checklist',
      ).timeout(Timeouts.checklistGemini);
      stopwatch.stop();
      _dbg(
        'DEBUG [Checklist] Gemini response time: ${stopwatch.elapsedMilliseconds}ms (${(stopwatch.elapsedMilliseconds / 1000).toStringAsFixed(1)}s)',
      );
      _dbg('DEBUG [Checklist] Subcategory detected: $subcategory');
      final responseText = response.text ?? '';

      // TEMP-DEBUG [CHECKLIST] start
      _dbg('[CHECKLIST] >>> RAW RESPONSE');
      for (final line in responseText.split('\n')) {
        _dbg('[CHECKLIST] $line');
      }
      _dbg('[CHECKLIST] <<< END RESPONSE');
      // TEMP-DEBUG [CHECKLIST] end

      // The code builds the checklist from Gemini's per-step answers.
      final items = buildChecklistFromStepEvaluations(responseText, kbSteps);

      // TEMP-DEBUG [CHECKLIST] start
      _dbg('[CHECKLIST] parsed ${items.length} item(s)');
      if (items.isEmpty) {
        _dbg(
          '[CHECKLIST] WARNING parser matched 0 items; using the no-AI fallback checklist',
        );
      }
      // TEMP-DEBUG [CHECKLIST] end

      if (items.isEmpty) {
        throw Exception('No checklist items in the response');
      }
      return items;
    } catch (e, st) {
      // TEMP-DEBUG [CHECKLIST] start
      _dbg('[CHECKLIST] ERROR in generateChecklist: $e');
      _dbg('[CHECKLIST] STACK $st');
      // TEMP-DEBUG [CHECKLIST] end

      // Gemini failed (after its retry), timed out or gave nothing usable:
      // build the checklist from the knowledge base, without the AI.
      final fallback = fallbackChecklistFromKb(knowledgeBase);
      if (fallback.isNotEmpty) {
        lastUsedFallback = true;
        _dbg(
          '[CHECKLIST] USING NO-AI FALLBACK checklist (${fallback.length} items from the knowledge base)',
        ); // TEMP-DEBUG [CHECKLIST]
        return fallback;
      }
      throw Exception('Checklist generation failed: $e');
    }
  }
}
````
Omitted from this file: only `_getKnowledgeBase`. Everything else is above: `knowledgeBaseFor`, `safetyNotesFor`, `fieldProceduresFor`, `fallbackChecklistFor`, `lastDetection`, `lastAiClassification`, `lastDecision`, `_detectSubcategory`, `_getSimilarTicketsContext`, `generateChecklist`.

### `lib/utils/checklist_kb.dart`

````dart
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
````

### `lib/utils/checklist_parse.dart`

````dart
﻿import 'dart:convert';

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
````

### `lib/utils/similar_cases.dart`

````dart
/// A technician note needs at least this many characters ...
const minNoteChars = 20;

/// ... and at least this many words, so "gud" or "ok" do not count.
const minNoteWords = 4;

/// Whether [note] is a real, human-written technician note.
bool isMeaningfulNote(String? note) {
  final text = (note ?? '').trim();
  if (text.length < minNoteChars) return false;
  return text.split(RegExp(r'\s+')).length >= minNoteWords;
}

/// A past resolved ticket that may be shown to the AI as a similar case.
class SimilarCandidate {
  const SimilarCandidate({
    required this.id,
    required this.subcategory,
    required this.notes,
  });

  final String id;

  /// The ticket's saved `detectedSubcategory`; null for older tickets.
  final String? subcategory;

  /// The technician notes of its report (the only part of a past case that is
  /// sent to the AI).
  final String? notes;

  /// Usable only when the notes are meaningful ([isMeaningfulNote]).
  bool get usable => isMeaningfulNote(notes);
}

/// The cases picked for the prompt.
class SimilarSelection {
  const SimilarSelection(this.chosen);

  /// Past tickets with the same subcategory as the current one; empty when
  /// none qualify (the prompt then has no past-cases section).
  final List<SimilarCandidate> chosen;
}

/// Picks at most [max] similar cases: only past tickets whose saved
/// subcategory equals [currentSubcategory] and whose report is usable. There
/// is no fill-in from the rest of the category. The current ticket is never
/// chosen, and the input order is kept.
SimilarSelection chooseSimilarCases(
  List<SimilarCandidate> candidates, {
  required String currentSubcategory,
  required String currentTicketId,
  int max = 3,
}) {
  final same = [
    for (final c in candidates)
      if (c.id != currentTicketId &&
          c.usable &&
          c.subcategory == currentSubcategory)
        c,
  ];
  return SimilarSelection(same.take(max).toList());
}
````

### `lib/utils/subcategory_labels.dart`

````dart
﻿/// Readable names for the subcategory ids saved on a ticket
/// (`detectedSubcategory`), in one place.
const subcategoryNames = <String, String>{
  'fiber_loss': 'Fiber loss / no connection',
  'onu_auth_failure': 'ONU authentication failure',
  'speed_degradation': 'Speed degradation',
  'intermittent': 'Intermittent connection',
  'ont_failure': 'ONT / power failure',
  'cable_damage': 'Cable damage',
  'vlan_config': 'IPTV / VLAN configuration',
  'voip_issue': 'Home phone (VoIP)',
  'wifi_issue': 'Wi-Fi issue',
  'router_failure': 'Router failure',
  'pppoe_auth': 'Login / authentication',
  'lan_connection': 'LAN / wired connection',
  'general': 'General service request',
};

/// The "Based on" line for the checklist screen, or null when the ticket has
/// no saved detection (an older ticket), so nothing is shown.
///
/// - high / medium confidence: "Based on: NAME | Confidence: High".
/// - low confidence, `general` or an unknown id:
///   "General procedure: the issue was not clearly identified".
String? basedOnLine(String? subcategory, String? confidence) {
  final id = (subcategory ?? '').trim();
  final level = (confidence ?? '').trim().toLowerCase();
  if (id.isEmpty || level.isEmpty) return null;

  final name = subcategoryNames[id];
  if (name == null || id == 'general' || level == 'low') {
    return 'General procedure: the issue was not clearly identified';
  }
  if (level != 'high' && level != 'medium') {
    return 'General procedure: the issue was not clearly identified';
  }
  final shown = level == 'high' ? 'High' : 'Medium';
  return 'Based on: $name | Confidence: $shown';
}

/// The body of "Why this issue type?" on the "Based on" card, or null when the
/// section is hidden.
///
/// - `ai`: the AI's reason (hidden when there is none);
/// - `rule`: a fixed sentence about the keyword rules;
/// - anything else (older tickets, no saved source): hidden.
String? matchExplanation({required String? source, required String? reason}) {
  switch ((source ?? '').trim()) {
    case 'ai':
      final why = (reason ?? '').trim();
      return why.isEmpty ? null : why;
    case 'rule':
      return 'AI classification was unavailable, so keyword rules matched '
          'this issue type from the ticket text.';
    default:
      return null;
  }
}

/// Shown instead of a name when the issue type was not clearly identified.
const generalProcedureText =
    'General procedure: the issue was not clearly identified';

/// The parts of the "Based on" card. [level] is "High", "Medium" or "Low",
/// or null when no confidence bar should be shown.
typedef BasedOnInfo = ({String title, String? level});

/// What the "Based on" card shows, or null when the ticket has no saved
/// detection (an older ticket), so there is no card.
///
/// - a known subcategory with high / medium confidence: its name and level;
/// - `general` or low confidence: [generalProcedureText] with "Low";
/// - an unknown subcategory or confidence: [generalProcedureText], no level.
BasedOnInfo? basedOnInfo(String? subcategory, String? confidence) {
  final id = (subcategory ?? '').trim();
  final level = (confidence ?? '').trim().toLowerCase();
  if (id.isEmpty || level.isEmpty) return null;

  final name = subcategoryNames[id];
  if (name == null) return (title: generalProcedureText, level: null);
  if (id == 'general') return (title: generalProcedureText, level: 'Low');
  return switch (level) {
    'high' => (title: name, level: 'High'),
    'medium' => (title: name, level: 'Medium'),
    'low' => (title: name, level: 'Low'),
    _ => (title: generalProcedureText, level: null),
  };
}
````

### `lib/utils/checklist_toggle.dart`

````dart
import 'dart:async';

/// The checklist flags with the item at [index] flipped. The list is padded
/// with `false` first when it is shorter than [index] + 1, so a ticket whose
/// `checklistDone` is missing or short still works. Every other flag keeps its
/// value, which is what makes it safe to apply to the list read inside a
/// transaction.
List<bool> flipChecklistItem(List<dynamic> current, int index) {
  final flags = [for (final e in current) e == true];
  while (flags.length <= index) {
    flags.add(false);
  }
  flags[index] = !flags[index];
  return flags;
}

/// The checklist flags with the item at [index] set to [value] (padded like
/// [flipChecklistItem]). Used inside the write transaction so a queued tap
/// always ends in the state the user saw.
List<bool> setChecklistItem(List<dynamic> current, int index, bool value) {
  final flags = [for (final e in current) e == true];
  while (flags.length <= index) {
    flags.add(false);
  }
  flags[index] = value;
  return flags;
}

/// Taps that have not reached the server yet, laid over the server's flags so
/// the screen can update at once.
///
/// - [toggle] records the new value for an item and counts the write.
/// - [apply] gives the flags to show: the server's, with pending items
///   replaced by their recorded value.
/// - [succeeded] / [failed] report the end of one write. A failed item goes
///   back to the server value at once. A successful one stays covered until a
///   snapshot shows the new value (or two later snapshots have passed, so a
///   change made elsewhere is not hidden for ever); this keeps a snapshot
///   from before the write from flipping the box back for a moment.
/// - [observe] is fed every snapshot.
class ChecklistOverlay {
  final Map<int, bool> _desired = {};
  final Map<int, int> _inFlight = {};
  // Snapshots seen since the item's last write finished.
  final Map<int, int> _settled = {};

  bool get isEmpty => _desired.isEmpty;

  /// The flag to show for [index].
  bool effective(List<bool> server, int index) =>
      _desired[index] ?? (index < server.length ? server[index] : false);

  List<bool> apply(List<bool> server) {
    if (_desired.isEmpty) return server;
    final out = List<bool>.of(server);
    _desired.forEach((i, v) {
      while (out.length <= i) {
        out.add(false);
      }
      out[i] = v;
    });
    return out;
  }

  /// Flips what the user currently sees for [index]; returns the new value.
  bool toggle(List<bool> server, int index) {
    final value = !effective(server, index);
    _desired[index] = value;
    _inFlight[index] = (_inFlight[index] ?? 0) + 1;
    _settled.remove(index);
    return value;
  }

  void succeeded(int index) {
    final left = (_inFlight[index] ?? 1) - 1;
    if (left > 0) {
      _inFlight[index] = left;
    } else {
      _inFlight.remove(index);
      _settled[index] = 0;
    }
  }

  void failed(int index) {
    final left = (_inFlight[index] ?? 1) - 1;
    if (left > 0) {
      _inFlight[index] = left;
    } else {
      _inFlight.remove(index);
      _settled.remove(index);
      _desired.remove(index);
    }
  }

  void observe(List<bool> server) {
    for (final i in _settled.keys.toList()) {
      final shown = i < server.length ? server[i] : false;
      final seen = _settled[i]! + 1;
      if (shown == _desired[i] || seen >= 2) {
        _settled.remove(i);
        _desired.remove(i);
      } else {
        _settled[i] = seen;
      }
    }
  }
}

/// Whether the Service Report may be generated: `checklistItems` is not empty
/// and each item has a true flag in `checklistDone`.
bool checklistComplete(Map<String, dynamic>? data) {
  final items = data?['checklistItems'];
  final done = data?['checklistDone'];
  if (items is! List || items.isEmpty) return false;
  if (done is! List || done.length < items.length) return false;
  for (var i = 0; i < items.length; i++) {
    if (done[i] != true) return false;
  }
  return true;
}

enum DrainResult { saved, failed, timedOut }

/// Waits for the checklist write queue before the report opens. [hadFailure]
/// is read after the queue ends; a wait longer than [timeout] gives up so a
/// button can never stay stuck.
Future<DrainResult> drainWrites(
  Future<void> queue, {
  required bool Function() hadFailure,
  Duration timeout = const Duration(seconds: 10),
}) async {
  try {
    await queue.timeout(timeout);
  } on TimeoutException {
    return DrainResult.timedOut;
  } catch (_) {
    return DrainResult.failed;
  }
  return hadFailure() ? DrainResult.failed : DrainResult.saved;
}
````

### `lib/utils/checklist_summary.dart`

````dart
/// How many checklist items are done, and how many there are, from a ticket
/// map (`checklistItems` and `checklistDone`). Missing data counts as zero.
({int done, int total}) checklistCounts(Map<String, dynamic>? data) {
  final items = data?['checklistItems'];
  final flags = data?['checklistDone'];
  final total = items is List ? items.length : 0;
  var done = 0;
  if (flags is List) {
    for (var i = 0; i < total && i < flags.length; i++) {
      if (flags[i] == true) done++;
    }
  }
  return (done: done, total: total);
}

/// The counts saved with a submitted report (`checklistCompletedCount` and
/// `checklistTotalCount`), or null for an old report that lacks either one.
({int done, int total})? savedChecklistCounts(Map<String, dynamic>? report) {
  final done = report?['checklistCompletedCount'];
  final total = report?['checklistTotalCount'];
  if (done is! num || total is! num) return null;
  return (done: done.toInt(), total: total.toInt());
}

/// "Checklist: X of Y Completed".
String checklistSummaryLine(int done, int total) =>
    'Checklist: $done of $total Completed';
````

### `lib/utils/report_draft.dart`

````dart
/// A text that identifies a checklist: the item titles, in order. A report
/// draft stores it, so a draft built from an older checklist can be told apart
/// from one that matches the ticket today.
String checklistSignature(Object? items) {
  if (items is! List) return '';
  return items
      .map((e) => e is Map ? (e['title'] ?? '').toString().trim() : '')
      .join('\n');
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
/// has steps and its stored `checklistSignature` equals the current checklist's.
/// Otherwise the screen opens in the "before Generate" state, still with the
/// notes and the photo.
RestoredDraft restoreDraft(
  Map<String, dynamic>? draft,
  Object? checklistItems,
) {
  if (draft == null) return const RestoredDraft(generated: false);

  String text(String key) => (draft[key] ?? '').toString();

  final notes = text('technicianNotes');
  final proof = text('proofUrl');
  final steps = text('stepsTaken');
  final matches =
      steps.trim().isNotEmpty &&
      draft['checklistSignature'] is String &&
      draft['checklistSignature'] == checklistSignature(checklistItems);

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
````

### `lib/core/services/ticket_service.dart`

````dart
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'auto_assignment_service.dart';
import '../../utils/friendly_error.dart';

class TicketService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  Future<void> createTicket({
    required String category,
    required String title,
    required String description,
    required String address,
    required String area,
    required String contactNumber,
    String? attachmentUrl,
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw Exception('No logged in user found.');
    }

    final userDoc = await _firestore.collection('users').doc(user.uid).get();
    final userData = userDoc.data();

    if (userData == null) {
      throw Exception('Customer profile not found.');
    }

    // Step 1: Create the ticket
    final ticketRef = await _firestore.collection('tickets').add({
      'category': category.trim(),
      'title': title.trim(),
      'description': description.trim(),
      'address': address.trim(),
      'area': area.trim(),
      'contactNumber': contactNumber.trim(),
      'attachmentUrl': attachmentUrl,
      'status': 'NEW',
      'customerId': user.uid,
      'customerName': userData['fullName'] ?? 'Unknown User',
      'customerEmail': user.email,
      'technicianId': null,
      'supervisorId': null,
      'assignmentType': 'MANUAL',
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });

    // Step 2: Auto assign best technician
    try {
      final autoAssignmentService = AutoAssignmentService();
      await autoAssignmentService.assignBestTechnician(
        ticketRef.id,
        category.trim(),
        area: area.trim(),
      );
    } catch (e) {
      print('Auto assignment error: $e');
    }
  }

  /// Soft-cancels a ticket (nothing is deleted). Allowed only while the ticket
  /// is NEW, or ASSIGNED and the technician has not started the job.
  Future<void> cancelTicket(String ticketId, {String? reason}) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw Exception('No logged in user found.');
    }

    final ref = _firestore.collection('tickets').doc(ticketId);
    final snap = await ref.get();
    final data = snap.data();
    if (!snap.exists || data == null) {
      throw const FriendlyException('Ticket not found.');
    }

    if (data['customerId'] != user.uid) {
      throw const FriendlyException('You can only cancel your own tickets.');
    }

    final status = (data['status'] ?? '').toString().toUpperCase();
    final canCancel =
        status == 'NEW' || (status == 'ASSIGNED' && data['startedAt'] == null);
    if (!canCancel) {
      throw const FriendlyException('Ticket can no longer be cancelled');
    }

    final trimmedReason = reason?.trim() ?? '';
    await ref.update({
      'status': 'CANCELLED',
      'cancelledAt': FieldValue.serverTimestamp(),
      'cancelledBy': user.uid,
      if (trimmedReason.isNotEmpty) 'cancellationReason': trimmedReason,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }
}
````

### `lib/core/services/auto_assignment_service.dart`

````dart
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../utils/coverage.dart';
import '../../utils/pending_technicians.dart';

class AutoAssignmentService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  Future<String?> assignBestTechnician(
    String ticketId,
    String category, {
    String? area,
  }) async {
    try {
      final techSnap = await _firestore
          .collection('users')
          .where('role', isEqualTo: 'technician')
          .get();

      // Pending and rejected technicians never get tickets; a missing
      // `approved` field (older accounts) counts as approved.
      final approvedTechs = assignableOnly(techSnap.docs, (d) => d.data());
      if (approvedTechs.isEmpty) return null;

      final activeTicketsSnap = await _firestore
          .collection('tickets')
          .where('status', whereIn: ['ASSIGNED', 'IN_PROGRESS'])
          .get();

      final resolvedTicketsSnap = await _firestore
          .collection('tickets')
          .where('status', whereIn: ['RESOLVED', 'CLOSED'])
          .get();

      final allTechs = approvedTechs;

      bool matchesSkill(QueryDocumentSnapshot t) {
        final spec = t.data() as Map<String, dynamic>;
        return (spec['specialization']?.toString().toLowerCase() ?? '') ==
            category.toLowerCase();
      }

      bool coversArea(QueryDocumentSnapshot t) {
        if (area == null || area.isEmpty || area == 'Other') return true;
        final data = t.data() as Map<String, dynamic>;
        final areas = List<String>.from(data['coverageAreas'] ?? []);
        return areas.contains(area);
      }

      // Fallback chain
      String note = '';
      var candidates = allTechs
          .where((t) => matchesSkill(t) && coversArea(t))
          .toList();

      // The normal match found someone. For an "Other" (or empty) area that
      // says why nobody's coverage was checked.
      if (candidates.isNotEmpty && isAnyArea(area)) {
        note = 'Area marked as Other, assigned by skill and workload';
      }

      if (candidates.isEmpty) {
        // Skill matched, coverage did not: the "Outside Coverage Area" pill
        // (assignedOutsideCoverage) says that, so the note stays empty.
        candidates = allTechs.where(matchesSkill).toList();
      }
      if (candidates.isEmpty) {
        candidates = allTechs.where((t) {
          final data = t.data() as Map<String, dynamic>;
          return (data['specialization']?.toString().toLowerCase() ?? '') ==
              'other';
        }).toList();
        if (candidates.isNotEmpty)
          note = 'No matching specialist, assigned to general technician';
      }
      if (candidates.isEmpty) {
        candidates = allTechs;
        note = 'No matching specialist or coverage, assigned by workload';
      }

      String? bestTechnicianId;
      String bestTechnicianName = 'Unknown Technician';
      List<String>? bestCoverage;
      double bestScore = -1;

      for (final techDoc in candidates) {
        final techId = techDoc.id;
        final techData = techDoc.data() as Map<String, dynamic>;

        final activeCount = activeTicketsSnap.docs
            .where(
              (t) =>
                  (t.data() as Map<String, dynamic>)['technicianId'] == techId,
            )
            .length;

        double workloadScore;
        if (activeCount == 0) {
          workloadScore = 50;
        } else if (activeCount == 1) {
          workloadScore = 40;
        } else if (activeCount == 2) {
          workloadScore = 25;
        } else if (activeCount == 3) {
          workloadScore = 10;
        } else {
          workloadScore = 0;
        }

        final resolvedCount = resolvedTicketsSnap.docs
            .where(
              (t) =>
                  (t.data() as Map<String, dynamic>)['technicianId'] == techId,
            )
            .length;

        final totalHandled = activeCount + resolvedCount;
        final performanceScore = totalHandled > 0
            ? (resolvedCount / totalHandled) * 50
            : 25;

        final totalScore = workloadScore + performanceScore;

        if (totalScore > bestScore) {
          bestScore = totalScore;
          bestTechnicianId = techId;
          bestTechnicianName = (techData['fullName'] ?? 'Unknown Technician')
              .toString();
          final coverage = techData['coverageAreas'];
          bestCoverage = coverage is List
              ? [for (final a in coverage) a.toString()]
              : null;
        }
      }

      if (bestTechnicianId != null) {
        await _firestore.collection('tickets').doc(ticketId).update({
          'technicianId': bestTechnicianId,
          'technicianName': bestTechnicianName,
          'status': 'ASSIGNED',
          'assignedAt': FieldValue.serverTimestamp(),
          'assignmentType': 'AUTO',
          'assignmentNote': note,
          // A snapshot at assignment time; never recomputed later.
          'assignedOutsideCoverage': isOutsideCoverage(bestCoverage, area),
        });
      }

      return bestTechnicianId;
    } catch (e) {
      throw Exception('Auto assignment failed: $e');
    }
  }
}
````

### `lib/features/customer/submit_ticket_screen.dart` (relevant functions only)

````dart
  Future<void> _submitForm() async {
    if (_isSubmitting) return;
    if (!_formKey.currentState!.validate()) return;

    _formKey.currentState!.save();

    setState(() {
      _isSubmitting = true;
    });

    try {
      // The timeout only stops WAITING. Firestore keeps the write queued while
      // the phone is offline, so the ticket may still be created: the call is
      // never repeated from here.
      await _ticketService
          .createTicket(
            category: _category!,
            title: _title!,
            description: _description!,
            address: _address!,
            area: _area!,
            contactNumber: _contactNumber!,
            attachmentUrl: _attachmentUrl, // add file upload later
          )
          .timeout(Timeouts.ticketCreate);

      if (!mounted) return;

      showAppSnack(
        context,
        'Ticket submitted successfully!',
        kind: SnackKind.success,
      );

      Navigator.pop(context);
    } on TimeoutException {
      // Not a failure: the form stays as it is, and the user is told to check
      // My Tickets before submitting again.
      if (!mounted) return;
      showAppSnack(
        context,
        'Your network is slow. Your ticket may still be submitted once you '
        'are back online. Please check My Tickets before submitting again.',
        kind: SnackKind.info,
      );
    } catch (e, st) {
      if (!mounted) return;

      showAppSnack(
        context,
        friendlyError(
          e,
          fallback: 'Could not submit your ticket. Please try again.',
          stackTrace: st,
        ),
        kind: SnackKind.error,
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }


  Future<void> _extractDetails() async {
    if (_aiInputController.text.trim().isEmpty) {
      showAppSnack(context, 'Please describe your issue first');
      return;
    }

    setState(() => _isExtracting = true);
    _slowHint.start(() {
      if (mounted) setState(() => _showSlowHint = true);
    });

    try {
      final result = await _aiExtractionService.extractTicketDetails(
        _aiInputController.text.trim(),
      );

      // Edge case — irrelevant or gibberish input
      if (result['isRelevant'] == 'false') {
        if (!mounted) return;
        showDialog(
          context: context,
          builder: (context) => const InvalidInputDialog(),
        );
        return;
      }

      // Valid input — fill the form
      setState(() {
        _selectedCategory = result['category'];
        _titleController.text = result['title'] ?? '';
        _descriptionController.text = result['description'] ?? '';

        if (result['address'] != null && result['address']!.isNotEmpty) {
          _addressController.text = result['address']!;
          _address = result['address'];
        }
        // Ignore case and spaces, but always store the canonical spelling:
        // auto-assignment compares exact strings.
        final aiArea = canonicalArea(result['area']);
        if (aiArea != null) {
          _selectedArea = aiArea;
        }
        // A phone number the customer wrote (already cleaned and checked). An
        // empty result, or something already typed, leaves the field alone.
        final aiPhone = result['phone'] ?? '';
        if (aiPhone.isNotEmpty && _contactController.text.trim().isEmpty) {
          _contactController.text = aiPhone;
        }
      });

      showAppSnack(
        context,
        'Details extracted! Please review and complete the form.',
        kind: SnackKind.success,
      );
    } catch (e, st) {
      // Timeout or any failure: the form stays usable, so the customer can
      // choose the category themselves. The raw error is only logged.
      friendlyError(e, stackTrace: st);
      if (!mounted) return;
      showAppSnack(
        context,
        'Could not get an AI suggestion. You can choose the category yourself.',
        kind: SnackKind.error,
      );
    } finally {
      _slowHint.stop();
      if (mounted) {
        setState(() {
          _isExtracting = false;
          _showSlowHint = false;
        });
      }
    }
  }
````
Not included from this file: `_getCurrentLocation`, the attachment upload and remove functions, `dispose`, `build` and the form widget builders.

---

## 4. Knowledge base

- **Where it is stored:** inside code, as Dart triple-quoted string literals in `ChecklistService._getKnowledgeBase(String subcategory)` (`lib/core/services/checklist_service.dart`, lines 110 to 520). It is **not** in Firestore, not in an asset file and not in a JSON file.
- **Structure:** a `switch (subcategory)` returns one plain-text entry per subcategory. The `default:` entry is used for `general` and for any unknown id.
- **Text layout of every entry** (the parsers depend on these headings):

```
<Title> — Field Procedures:

[optional extra section, for example service standards]

Common Causes:
- ...

Required Tools:
- ...

Field Procedures:
1. step text
2. step text

Safety Notes:
- ...

Source: <where the content came from>
```

- **How code reads an entry (`lib/utils/checklist_kb.dart`):** `fieldProceduresFromKb` takes the numbered lines after `Field Procedures:` until a blank line, `Safety Notes:` or `Source:`. `safetyNotesFromKb` takes the `- ` lines after `Safety Notes:`. The whole entry text is also pasted into the Gemini checklist prompt.
- **Counts:** 13 entries (12 subcategories plus `default` for `general`). Every entry has a `Source:` line. Numbered Field Procedures per entry: fiber_loss 7, onu_auth_failure 6, wifi_issue 9, speed_degradation 8, intermittent 8, lan_connection 6, ont_failure 7, router_failure 6, cable_damage 9, pppoe_auth 6, vlan_config 8, voip_issue 6, general 8.
- **Choice of entry:** by the final subcategory from classification (section 5, step 8). There is no search or ranking, only the switch.
- **All subcategory ids, grouped as in the file's comments:**
  - Network: `fiber_loss`, `onu_auth_failure`, `wifi_issue`, `speed_degradation`, `intermittent`, `lan_connection`
  - Hardware: `ont_failure`, `router_failure`, `cable_damage`
  - Software: `pppoe_auth`, `vlan_config`, `voip_issue`
  - Default entry: `general`
  (The keyword detector has its own category hint map, `_categorySubcategories` in `subcategory_detector.dart`. The Gemini classifier has its own allowed list, `classifiableSubcategories` in `classification_parse.dart`.)

### Example entry 1: `onu_auth_failure`

````text
TM Unifi ONU Authentication Failure — Field Procedures:

Common Causes:
- ONU authentication password not configured or incorrect
- ONU brand does not match the OLT
- Service VLAN fault on ONU or OLT

Required Tools:
- Laptop with LAN cable
- TM work order (contains the ONU authentication password)

Field Procedures:
1. Read the ONU LEDs: Power on, LINK white and stable, AUTH off means the ONU is not authenticated
2. If LINK is also off, treat it as a fibre fault first
3. Check that the ONU brand matches the OLT
4. Reconfigure the ONU authentication password as given in the work order
5. Reboot the ONU, then confirm AUTH and LINK are stable
6. If LINK and AUTH are on but there is still no service, call the FTC to check the service VLAN on the ONU and OLT

Safety Notes:
- Do not share the authentication password outside TM systems
- Use the credentials in the TM work instruction

Source: Technical content (LED meanings, VLAN IDs, ports, thresholds, fault flow) from the TM Training Centre Unifi FTTH modules review deck; safety reminders are general field-safety practice; the extra safety and procedure lines were reviewed by a TM collaborator, 30 November 2026.
````

### Example entry 2: `wifi_issue`

````text
TM WiFi Connectivity — Field Procedures:

Common Causes:
- RG placed against a wall, on the floor or near metal objects
- Interference from other 2.4GHz devices, such as DECT phones
- Too many users, or heavy downloading, on the connection
- Outdated router firmware or device network driver
- WLAN radio off (WLAN LED off)
- Customer device using the wrong Wi-Fi name or password

Required Tools:
- Ethernet cable for the wired test

Field Procedures:
1. Check the Wi-Fi name and password, making sure the customer's device is using the correct ones
2. Run a wired test, connecting a PC directly to the RG with an Ethernet cable, to see whether the problem is the Wi-Fi setup; if wired works, the problem is Wi-Fi
3. Check the WLAN LED on the RG, where solid green means the radio is on and blinking means data is moving; if it is off, call TMUC to set up the wireless configuration
4. Check how many users are on the connection, and whether anyone is doing heavy downloading
5. Restart the PC and RG: switch them off for 30 to 60 seconds, then switch them on again
6. Reposition the RG or device: move the RG to a central, open spot in the home, off the floor and away from walls and metal objects, or move the device closer to the RG
7. Reduce interference by avoiding other wireless devices on the 2.4GHz band, such as DECT phones
8. Update the firmware or driver: update the router firmware or the device's network adaptor driver
9. If the problem persists, escalate to TMUC, with the results of the wired test and the checks above

Safety Notes:
- Inform the customer before switching the RG off, as all services drop briefly

Source: Technical content (wired test, WLAN LED, user count, reboot, RG placement, interference, firmware and driver updates) from the TM UniFi Consumer Service Guide (Residential), Wi-Fi performance advice and router LED table, pages 20 to 22 and 56; the Wi-Fi name and password check, the escalation step and the safety note are general field practice, pending review by the TM collaborator
````

**Per-step output used by the app:** each checklist item gets `kbStep` (its number in the entry). The item title is always made in code by `shortActionTitle(stepText)`, never by Gemini.

---

## 5. Ticket flow

**Short answers**
- **When is the checklist generated?** Not on submission and not when the ticket is opened. It is generated **only when the technician taps Generate** on the Checklist screen of an `IN_PROGRESS` ticket (`ChecklistScreen._generate`). `initState` only opens the Firestore stream. The checklist button is enabled only for `IN_PROGRESS` (`ticket_detail_screen.dart`, `_buildActionsCard`: `checklistEnabled = isInProgress`).
- **Does auto-assignment use the category?** Yes, and only the category, not the subcategory. The category is set on the Submit Ticket screen before the ticket exists: suggested by Gemini (extraction call) and kept or changed by the customer, or picked manually. `AutoAssignmentService.assignBestTechnician(ticketId, category, area:)` runs straight after the ticket is created and matches `users.specialization == category` (case-insensitive) and `coverageAreas` containing the area. The subcategory does not exist at that point. It is created later, at checklist generation.
- **When Gemini fails:** see the table at the end of this section.

**Steps**

1. **Customer describes the problem.** `lib/features/customer/submit_ticket_screen.dart`.
   - AI mode: `_extractDetails()` calls `AiExtractionService.extractTicketDetails(text)` (Gemini call #1) and fills category, title, description, address, area and phone. Irrelevant text (`isRelevant == 'false'`) shows `InvalidInputDialog`.
   - Manual mode: the customer picks the category from `Network`, `Hardware`, `Software`, `Other` and types the rest.
2. **Customer submits.** `_submitForm()` calls `TicketService.createTicket(...)` (`ticket_service.dart`) and waits at most 20 s (`Timeouts.ticketCreate`).
3. **Ticket document is created.** `createTicket` adds `tickets/{auto id}` with `status: 'NEW'`, `assignmentType: 'MANUAL'`, `technicianId: null`, and the customer's name and email from `users/{uid}`.
4. **Auto-assignment.** Still inside `createTicket`: `AutoAssignmentService.assignBestTechnician(...)` (`auto_assignment_service.dart`). It loads approved technicians, filters by category and area (with fallbacks), scores workload (0 to 50) plus performance (0 to 50), and on success updates the ticket: `technicianId`, `technicianName`, `status: 'ASSIGNED'`, `assignedAt`, `assignmentType: 'AUTO'`, `assignmentNote`, `assignedOutsideCoverage`. An error is caught and printed; the ticket then stays `NEW` for a supervisor.
5. **Supervisor can assign manually.** `lib/features/supervisor/assign_ticket_screen.dart` updates the same fields with `assignmentType: 'MANUAL'` and `supervisorId`.
6. **Technician starts the job.** `lib/features/technician/ticket_detail_screen.dart`, `_startJob()`: `ASSIGNED` becomes `IN_PROGRESS` (it re-reads the ticket first, so a customer cancel is not overwritten).
7. **Technician opens the checklist.** The button in `_buildActionsCard` pushes route `/tech/checklist` (`lib/router.dart`) to `ChecklistScreen(ticketId)`.
8. **Technician taps Generate.** `_handleGenerate` (asks for confirmation if a checklist exists), then `_generate`, which creates a new `ChecklistService()` and calls `generateChecklist(ticketId, category, title, description)` with a 60 s limit. Inside `generateChecklist` (`checklist_service.dart`):
   1. `_detectSubcategory` runs the keyword detector (`SubcategoryDetector.detect`): always, local and free.
   2. `AiClassificationService.classify` (Gemini call #2) returns `{subcategory, confidence, reason}` or null.
   3. `decideClassification` takes Gemini's answer if valid, else the keyword result. Output: final subcategory, confidence and source (`ai` or `rule`).
   4. `_getKnowledgeBase(subcategory)` gives the entry text.
   5. `_getSimilarTicketsContext` gives up to 3 past technician notes of the same subcategory (section 8).
   6. The prompt is built: knowledge-base entry, past cases (if any), the ticket, and a per-step task.
   7. `_model.generateContent` (Gemini call #3), then `buildChecklistFromStepEvaluations` turns the answer into items.
   8. On any failure or an empty result: `fallbackChecklistFromKb` (no AI).
9. **Result is saved.** `runChecklistGeneration` decides whether to save; `_saveChecklist` writes one batch to `tickets/{id}` (fields in section 6) and clears the stale generated part of `drafts/{id}` if it exists.
10. **Technician works through the list.** Tapping an item runs `_handleToggle` then `_write`: a Firestore transaction that sets only that index of `checklistDone`. The screen updates at once from a local overlay (`ChecklistOverlay`).
11. **Checklist complete.** When every item is ticked, "Ticket Ready for Report" opens `ReportScreen` (`report_screen.dart`). The report text is built in code from the item titles ("✓ title" or "✗ title"), with no AI.
12. **Report submitted.** `ReportService.saveReport` writes `reports/{ticketId}` and sets the ticket to `status: 'RESOLVED'`, `hasReport: true`. A supervisor later signs it and the ticket becomes `CLOSED` (`supervisor/ticket_detail_screen.dart`).

**What happens when things fail**

| Situation | What the code does |
|---|---|
| Extraction call (Gemini #1) fails or times out (45 s per attempt) | The form stays usable. Snack bar "Could not get an AI suggestion. You can choose the category yourself." The customer picks the category manually. |
| Classification call (Gemini #2) fails, times out (15 s) or gives an invalid answer | Returns null. The keyword detector's result is used (`classificationSource: 'rule'`). Never throws. |
| Checklist call (Gemini #3) fails, times out (35 s) or gives nothing usable | `fallbackChecklistFromKb`: up to 9 knowledge-base steps, priority by position (first 3 High, next 3 Medium, rest Low), time "5 mins". `lastUsedFallback = true`, saved with `checklistSource: 'knowledge_base'`; the screen shows an "AI checklist unavailable" banner. |
| A fallback happens on a regenerate (a checklist already exists) | `runChecklistGeneration` does **not** save. The current checklist and ticks are kept and a snack bar says so. A first-time run saves the fallback. |
| The whole generation takes more than 60 s | `TimeoutException`: nothing saved; the existing checklist is kept ("Taking too long…"), or "Could not generate the checklist" on a first run. |
| The past-cases query fails | Caught; the past-cases section is left out of the prompt. |
| Phone offline while creating a ticket | The 20 s wait ends with a "network is slow, may still be submitted" message. Firestore keeps the write queued (comment in `_submitForm`). Auto-assignment reads other collections with `.get()`; if that throws, it is caught and the ticket stays `NEW`. No custom Firestore offline settings exist (**Not found:** `persistenceEnabled` or `Settings(...)`), so SDK defaults apply. |
| Phone offline while generating a checklist | Gemini cannot answer, so classification falls back to keywords and the checklist to the knowledge base. Saving then depends on Firestore. How the SDK acknowledges a queued batch offline is SDK behaviour; **Not found** in this repo's code. |
| Offline on the Checklist screen | The ticket stream is a normal `snapshots()` stream. A failed tick write reverts the tick and shows "Could not update the checklist. Please try again." |

---

## 6. Firestore

**Security rules: Not found.** The repo has no `firestore.rules`, `storage.rules`, `firestore.indexes.json` or `.firebaserc` (`firebase.json` only holds FlutterFire platform config). The rules live in the Firebase console and cannot be read from code. The only trace is `lib/utils/friendly_error.dart`, which has a case for `permission-denied`. Any new field on `tickets/{id}` (for example from a RAG pipeline) must be allowed by those console rules, so check them before changing fields.

**Collections used in code:** `users`, `tickets`, `reports`, `drafts`. **Not found:** a collection for checklists, a knowledge base or embeddings. The checklist is stored **inside the ticket document**.

### `tickets/{ticketId}`

Customer details are made up.

| Field | Type | Written by | Example |
|---|---|---|---|
| `category` | string | createTicket | `"Network"` |
| `title` | string | createTicket | `"Internet Connection Down"` |
| `description` | string | createTicket | `"No internet since morning, red light on the modem"` |
| `address` | string | createTicket | `"12 Jalan Contoh, Taman Demo"` |
| `area` | string | createTicket | `"Petaling Jaya"` |
| `contactNumber` | string | createTicket | `"012-345 6789"` |
| `attachmentUrl` | string or null | createTicket | `null` |
| `status` | string | many | `"NEW"`, `"ASSIGNED"`, `"IN_PROGRESS"`, `"RESOLVED"`, `"CLOSED"`, `"CANCELLED"` |
| `customerId` | string | createTicket | `"uid_demo_customer"` |
| `customerName` | string | createTicket | `"Aisha Demo"` |
| `customerEmail` | string | createTicket | `"aisha.demo@example.com"` |
| `technicianId` | string or null | createTicket, assignment | `"uid_demo_tech"` |
| `technicianName` | string | assignment | `"Ravi Demo"` |
| `supervisorId` | string or null | createTicket, manual assign | `null` |
| `assignmentType` | string | createTicket, assignment | `"AUTO"` or `"MANUAL"` |
| `assignmentNote` | string | assignment | `"No matching specialist, assigned to general technician"` |
| `assignedAt` | timestamp | assignment | server timestamp |
| `assignedOutsideCoverage` | bool | assignment | `false` |
| `createdAt` | timestamp | createTicket | server timestamp |
| `updatedAt` | timestamp | many | server timestamp |
| `hasReport` | bool | saveReport | `true` |
| `cancelledAt`, `cancelledBy`, `cancellationReason` | timestamp, string, string | cancelTicket | server timestamp, `"uid_demo_customer"`, `"Issue fixed itself"` |

**Checklist and classification fields** (all on the ticket document, written together by `_saveChecklist`):

| Field | Type | Example |
|---|---|---|
| `checklistItems` | array of maps | see the item shape below |
| `checklistDone` | array of bool, same length and order as `checklistItems` | `[true, false, false]` |
| `detectedSubcategory` | string, the FINAL result | `"wifi_issue"` |
| `detectedConfidence` | string: `high`, `medium` or `low` | `"high"` |
| `classificationSource` | string: `ai` or `rule` | `"ai"` |
| `aiSubcategory` | string or null (null if the AI failed) | `"wifi_issue"` |
| `aiConfidence` | string or null | `"high"` |
| `aiReason` | string or null | `"Customer reports weak Wi-Fi signal in one room."` |
| `ruleSubcategory` | string | `"wifi_issue"` |
| `ruleConfidence` | string | `"medium"` |
| `checklistSource` | string: `ai` or `knowledge_base` | `"ai"` |
| `updatedAt` | timestamp | server timestamp |

**One item in `checklistItems`** (a map):

| Key | Type | Example |
|---|---|---|
| `title` | string (made in code from the knowledge-base step) | `"Run a wired test"` |
| `detail` | string (Gemini's text, or the knowledge-base step text) | `"Connect a PC to the RG with an Ethernet cable and compare."` |
| `priority` | `"High"`, `"Medium"` or `"Low"` | `"High"` |
| `estimatedTime` | string | `"10 mins"` |
| `kbStep` | int (the step's number in the knowledge-base entry) | `2` |

Older tickets may lack `kbStep`, the classification fields, or both. The code reads them with fallbacks (`?? ''`).

**Read but never written:** `startedAt` is read by `cancelTicket` (`data['startedAt'] == null`). **Not found:** any code in `lib/` that writes it.

### Other collections touched by the flow

- `drafts/{ticketId}` (technician report draft): `issueSummary`, `stepsTaken`, `technicianNotes`, `proofUrl`, `checklistSignature`, `updatedAt`. When a checklist is regenerated, `issueSummary`, `stepsTaken` and `resolutionSummary` are cleared and `checklistSignature` is deleted, in the same batch as the ticket update. Notes and photo are kept.
- `reports/{ticketId}` (submitted report): `ticketId`, `ticketTitle`, `category`, `customerName`, `technicianName`, `address`, `createdAt`, `issueSummary`, `stepsTaken`, `checklistCompletedCount`, `checklistTotalCount`, `technicianNotes`, `supervisorComments`, `proofUrl`, `technicianSignature` (base64), `technicianSignedAt`, `status: 'SUBMITTED'`, `submittedAt`, `updatedAt`, and after sign-off `supervisorSignature`, `supervisorName`, `signedAt`. Checklist generation never touches it.
- `users/{uid}`: customers have `fullName`, `email`, `phone`, `address`, `role: 'customer'`, `createdAt`. Technicians have `fullName`, `email`, `phone`, `staffId`, `specialization` (compared with a ticket's `category`), `coverageAreas` (list of strings), `role: 'technician'`, `approved` (bool), `createdAt`.

**Queries on `tickets` that matter here:** in `_getSimilarTicketsContext`, `category == X` and `status in [RESOLVED, CLOSED]` with `limit(20)` and no ordering; the subcategory filter is then applied in Dart. `AutoAssignmentService` reads all tickets with status `ASSIGNED`/`IN_PROGRESS` and `RESOLVED`/`CLOSED` to score workload.

`lib/models/ticket.dart` is a small model used only by `customer_home_screen.dart` (`_mapDocToTicket`). It maps a few fields and has `List<String> checklistItems`, which that screen never fills. It does not carry the real checklist item maps.

---

## 7. Checklist screen

Full code of `lib/features/technician/checklist_screen.dart`.

````dart
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../../core/services/checklist_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../utils/checklist_toggle.dart';
import '../../utils/report_draft.dart';
import '../../widgets/app_snack.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/stream_error.dart';
import '../../core/config/timeouts.dart';
import '../../utils/slow_hint.dart';
import '../../widgets/slow_hint_text.dart';
import '../../utils/subcategory_labels.dart';
import '../../utils/checklist_kb.dart';

/// A snack bar to show when a generate run ends.
typedef ChecklistMessage = ({String text, SnackKind kind});

const ChecklistMessage checklistGenerated = (
  text: 'Checklist generated successfully!',
  kind: SnackKind.success,
);
const ChecklistMessage checklistFromKnowledgeBase = (
  text: 'AI was unavailable. The checklist uses the knowledge base steps.',
  kind: SnackKind.info,
);
const ChecklistMessage checklistKeptAiUnavailable = (
  text: 'AI unavailable. Your current checklist was kept. Please try again.',
  kind: SnackKind.error,
);
const ChecklistMessage checklistKeptTooSlow = (
  text: 'Taking too long. Your current checklist was kept. Please try again.',
  kind: SnackKind.error,
);
const ChecklistMessage checklistFailed = (
  text: 'Could not generate the checklist. Please try again.',
  kind: SnackKind.error,
);

/// One generate run, without any Firebase or Gemini of its own: [generate]
/// asks for the items, [usedFallback] says whether they came from the no-AI
/// fallback, and [save] writes them. Returns the message to show.
///
/// When a checklist already exists ([hasExisting]), [save] is called only for
/// a real AI result: a fallback, an empty result, an error or a timeout keeps
/// the current checklist. A first-time run saves the fallback too.
Future<ChecklistMessage> runChecklistGeneration({
  required bool hasExisting,
  required Future<List<Map<String, Object>>> Function() generate,
  required bool Function() usedFallback,
  required Future<void> Function(List<Map<String, Object>> items) save,
}) async {
  final List<Map<String, Object>> items;
  try {
    items = await generate();
  } on TimeoutException {
    return hasExisting ? checklistKeptTooSlow : checklistFailed;
  } catch (_) {
    return hasExisting ? checklistKeptAiUnavailable : checklistFailed;
  }

  final fallback = usedFallback();
  if (hasExisting && (fallback || items.isEmpty)) {
    return checklistKeptAiUnavailable;
  }
  // Nothing usable came back: write nothing.
  if (items.isEmpty) return checklistFailed;

  try {
    await save(items);
  } catch (_) {
    return checklistFailed;
  }
  return fallback ? checklistFromKnowledgeBase : checklistGenerated;
}

/// Asks before an existing checklist is replaced. False for "Cancel" and for a
/// tap outside the dialog.
Future<bool> confirmRegenerate(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Regenerate checklist?'),
      content: const Text(
        'This replaces the current checklist and clears all ticks.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: TextButton.styleFrom(foregroundColor: AppColors.cancelledFg),
          child: const Text('Replace'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

class ChecklistScreen extends StatefulWidget {
  final String ticketId;

  const ChecklistScreen({super.key, required this.ticketId});

  @override
  State<ChecklistScreen> createState() => _ChecklistScreenState();
}

class _ChecklistScreenState extends State<ChecklistScreen> {
  bool _isGenerating = false;

  // Created once: a stream made inside build() would re-subscribe (and flash
  // a loading screen) on every setState, such as when generation starts.
  late Stream<DocumentSnapshot> _ticketStream;

  @override
  void initState() {
    super.initState();
    _createStream();
  }

  // Also used by "Try Again", which needs a fresh subscription.
  void _createStream() {
    _ticketStream = FirebaseFirestore.instance
        .collection('tickets')
        .doc(widget.ticketId)
        .snapshots()
        .map((snap) {
          final Object? data = snap.data();
          _serverDone = _flags(data is Map ? data['checklistDone'] : null);
          _overlay.observe(_serverDone);
          return snap;
        });
  }

  // Taps not yet confirmed by the server, shown at once (see ChecklistOverlay).
  final ChecklistOverlay _overlay = ChecklistOverlay();
  List<bool> _serverDone = const [];
  // Writes run one after another so taps reach the server in order.
  Future<void> _writes = Future.value();

  List<bool> _flags(Object? raw) =>
      raw is List ? [for (final e in raw) e == true] : <bool>[];

  Map<String, dynamic> _asMap(Object? e) {
    if (e is Map<String, dynamic>) return e;
    if (e is Map) {
      return Map<String, dynamic>.from(
        e.map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    return <String, dynamic>{};
  }

  Future<void> _handleGenerate(Map<String, dynamic> ticketData) async {
    final checklistItems = List<Map<String, dynamic>>.from(
      (ticketData['checklistItems'] ?? []).map(_asMap),
    );
    final hasExisting = checklistItems.isNotEmpty;

    // Replacing a checklist (and its ticks) needs a confirmation first.
    if (hasExisting && !await confirmRegenerate(context)) return;

    await _generate(ticketData, hasExisting: hasExisting);
  }

  Future<void> _generate(
    Map<String, dynamic> ticketData, {
    required bool hasExisting,
  }) async {
    setState(() => _isGenerating = true);
    _slowHint.start(() {
      if (mounted) setState(() => _showSlowHint = true);
    });

    // A new service for every run: its fallback flag and detection belong to
    // this run only, even if an earlier, timed-out run finishes late.
    final service = ChecklistService();

    try {
      final message = await runChecklistGeneration(
        hasExisting: hasExisting,
        generate: () => service
            .generateChecklist(
              ticketId: widget.ticketId,
              category: ticketData['category']?.toString() ?? 'Other',
              title: ticketData['title']?.toString() ?? '',
              description: ticketData['description']?.toString() ?? '',
            )
            .timeout(Timeouts.checklistGeneration),
        usedFallback: () => service.lastUsedFallback,
        save: (items) => _saveChecklist(items, service),
      );

      if (mounted) {
        showAppSnack(context, message.text, kind: message.kind);
      }
    } finally {
      _slowHint.stop();
      if (mounted) {
        setState(() {
          _isGenerating = false;
          _showSlowHint = false;
        });
      }
    }
  }

  /// Saves a new checklist in place of the old one, with every item unticked.
  Future<void> _saveChecklist(
    List<Map<String, Object>> items,
    ChecklistService service,
  ) async {
    final donelist = List.filled(items.length, false);

    // The ticket and the report draft change in ONE batch: the draft's
    // generated part (built from the old checklist) is cleared in the same
    // write, while the technician's notes and photo stay. The draft is read
    // first, so a failure leaves everything as it was. A submitted report
    // (reports/{id}) is final and is never touched.
    final db = FirebaseFirestore.instance;
    final draftRef = db.collection('drafts').doc(widget.ticketId);
    final draftSnap = await draftRef.get();
    final batch = db.batch();
    // The detected issue type is saved with the checklist, for the "Based
    // on" label and for finding similar cases later.
    final rule = service.lastDetection;
    final decision = service.lastDecision;
    final ai = service.lastAiClassification;
    batch.update(db.collection('tickets').doc(widget.ticketId), {
      'checklistItems': items,
      'checklistDone': donelist,
      // The FINAL result (Gemini's when valid, else the keyword rules'); the
      // similar-cases lookup reads detectedSubcategory.
      if (decision != null) ...{
        'detectedSubcategory': decision.subcategory,
        'detectedConfidence': decision.confidence,
        'classificationSource': decision.source,
      },
      // Both results are kept; the ai fields are null when the AI failed.
      'aiSubcategory': ai?.subcategory,
      'aiConfidence': ai?.confidence,
      'aiReason': ai?.reason,
      if (rule != null) ...{
        'ruleSubcategory': rule.subcategory,
        'ruleConfidence': rule.confidence,
      },
      // Tells the screen to show the "AI unavailable" note.
      'checklistSource': service.lastUsedFallback ? 'knowledge_base' : 'ai',
      'updatedAt': FieldValue.serverTimestamp(),
    });
    if (draftSnap.exists) {
      batch.update(draftRef, {
        ...staleDraftFields,
        'checklistSignature': FieldValue.delete(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }

  /// The screen updates at once from the overlay; the write then runs in a
  /// queue. Inside the transaction the list is read from Firestore and only
  /// the tapped index is set, so quick taps cannot overwrite each other.
  void _handleToggle(int index) {
    final value = _overlay.toggle(_serverDone, index);
    setState(() {});
    _writes = _writes.then((_) => _write(index, value));
  }

  // "Still working…" shows when generation takes longer than 10 seconds.
  final SlowHint _slowHint = SlowHint(after: Timeouts.slowHint);
  bool _showSlowHint = false;

  @override
  void dispose() {
    _slowHint.stop();
    super.dispose();
  }

  bool _isOpeningReport = false;
  int _failedWrites = 0;

  /// "Ticket Ready for Report": waits until every tap is saved so the report
  /// screen sees the finished checklist, then opens it. Extra taps while
  /// waiting are ignored.
  Future<void> _openReport() async {
    if (_isOpeningReport) return;
    setState(() => _isOpeningReport = true);
    final failedBefore = _failedWrites;
    final result = await drainWrites(
      _writes,
      hadFailure: () => _failedWrites != failedBefore,
    );
    if (!mounted) return;
    setState(() => _isOpeningReport = false);
    if (result != DrainResult.saved) {
      showAppSnack(
        context,
        'Could not save your checklist. Please try again.',
        kind: SnackKind.error,
      );
      return;
    }
    Navigator.pushNamed(context, '/tech/report', arguments: widget.ticketId);
  }

  Future<void> _write(int index, bool value) async {
    final ref = FirebaseFirestore.instance
        .collection('tickets')
        .doc(widget.ticketId);

    try {
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final snap = await tx.get(ref);
        final current = snap.data()?['checklistDone'];
        tx.update(ref, {
          'checklistDone': setChecklistItem(
            current is List ? current : const [],
            index,
            value,
          ),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      });
      _overlay.succeeded(index);
      if (mounted) setState(() {});
    } catch (_) {
      _failedWrites++;
      _overlay.failed(index);
      if (mounted) {
        setState(() {});
        showAppSnack(
          context,
          'Could not update the checklist. Please try again.',
          kind: SnackKind.error,
        );
      }
    }
  }

  Widget _messageScaffold(String title, Widget body) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: body,
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot>(
      stream: _ticketStream,
      builder: (context, snapshot) {
        if (!snapshot.hasData &&
            snapshot.connectionState == ConnectionState.waiting) {
          return _messageScaffold(
            'Checklist Generation',
            const Center(child: CircularProgressIndicator()),
          );
        }

        if (snapshot.hasError) {
          return _messageScaffold(
            'Error',
            StreamError(
              error: snapshot.error,
              onRetry: () => setState(_createStream),
            ),
          );
        }

        if (!snapshot.hasData || !snapshot.data!.exists) {
          return _messageScaffold(
            'Error',
            const EmptyState(
              icon: Icons.confirmation_number_outlined,
              title: 'Ticket not found',
            ),
          );
        }

        final data = snapshot.data!.data() as Map<String, dynamic>;
        final checklistItems = List.from(
          data['checklistItems'] ?? [],
        ).map(_asMap).toList();
        final checklistDone = List.from(
          data['checklistDone'] ?? [],
        ).map((e) => e == true).toList();

        return ChecklistView(
          ticketTitle: (data['title'] ?? '').toString(),
          category: (data['category'] ?? '').toString(),
          items: checklistItems,
          done: _overlay.apply(checklistDone),
          isGenerating: _isGenerating,
          showSlowHint: _showSlowHint,
          detectedSubcategory: (data['detectedSubcategory'] ?? '').toString(),
          detectedConfidence: (data['detectedConfidence'] ?? '').toString(),
          fromKnowledgeBase: data['checklistSource'] == 'knowledge_base',
          classificationSource: (data['classificationSource'] ?? '').toString(),
          aiReason: (data['aiReason'] ?? '').toString(),
          otherSteps: otherStepsForChecklist(
            kbSteps: (data['detectedSubcategory'] ?? '').toString().isEmpty
                ? const []
                : ChecklistService.fieldProceduresFor(
                    data['detectedSubcategory'].toString(),
                  ),
            fromKnowledgeBase: data['checklistSource'] == 'knowledge_base',
            items: checklistItems,
          ),
          safetyNotes: (data['detectedSubcategory'] ?? '').toString().isEmpty
              ? const []
              : ChecklistService.safetyNotesFor(
                  data['detectedSubcategory'].toString(),
                ),
          onToggle: (index, value) => _handleToggle(index),
          onGenerate: () => _handleGenerate(data),
          onReady: _openReport,
          isOpeningReport: _isOpeningReport,
        );
      },
    );
  }
}

/// The checklist page. Separate from [ChecklistScreen] so it can be built
/// without Firebase; the screen loads the data, generates and saves.
class ChecklistView extends StatelessWidget {
  final String ticketTitle;

  /// Empty when the ticket has no category (the pill is then hidden).
  final String category;

  /// Each item has `title`, `detail`, `priority` and `estimatedTime`.
  final List<Map<String, dynamic>> items;
  final List<bool> done;
  final bool isGenerating;

  /// True when generation has been running for a while: a small "Still
  /// working…" line shows under the generate or regenerate button.
  final bool showSlowHint;

  /// What the checklist was based on (saved when it was generated); both are
  /// empty for older tickets, which show no "Based on" label.
  final String detectedSubcategory;
  final String detectedConfidence;

  /// True when the checklist was built from the knowledge base because the AI
  /// was unavailable; a note says so.
  final bool fromKnowledgeBase;

  /// `ai` or `rule` (saved with the checklist; empty for older tickets), and
  /// the AI's one-sentence reason. They only add a note to the "Based on" card.
  final String classificationSource;
  final String aiReason;

  /// The safety notes of the detected knowledge-base entry (none for older
  /// tickets), shown exactly as written there.
  final List<String> safetyNotes;

  /// Knowledge-base steps that are not in this checklist, for reference only
  /// (see [otherStepsForChecklist]). Empty hides the section.
  final List<KbStepRef> otherSteps;
  final void Function(int index, bool value) onToggle;
  final VoidCallback onGenerate;

  /// Opens the service report ("Ticket Ready for Report").
  final VoidCallback onReady;

  /// True while the screen waits for the last taps to be saved: the button
  /// shows a spinner and ignores taps.
  final bool isOpeningReport;

  const ChecklistView({
    super.key,
    required this.ticketTitle,
    required this.category,
    required this.items,
    required this.done,
    required this.isGenerating,
    this.showSlowHint = false,
    this.detectedSubcategory = '',
    this.detectedConfidence = '',
    this.fromKnowledgeBase = false,
    this.classificationSource = '',
    this.aiReason = '',
    this.safetyNotes = const [],
    this.otherSteps = const [],
    required this.onToggle,
    required this.onGenerate,
    required this.onReady,
    this.isOpeningReport = false,
  });

  @override
  Widget build(BuildContext context) {
    final total = items.length;
    final doneCount = done.where((d) => d).length;
    final allDone = total > 0 && doneCount == total;

    final basedOn = basedOnInfo(detectedSubcategory, detectedConfidence);
    final why = matchExplanation(
      source: classificationSource,
      reason: aiReason,
    );

    return Scaffold(
      appBar: AppBar(
        leading: Navigator.canPop(context)
            ? IconButton(
                tooltip: 'Back',
                icon: const Icon(Icons.arrow_back_ios_new, size: 20),
                onPressed: () => Navigator.maybePop(context),
              )
            : null,
        title: const Text('Checklist Generation'),
      ),
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.s3,
            AppSpacing.s4,
            AppSpacing.s3,
            // With a checklist, the bottom bar sits below the list and covers
            // the safe area; without one, the list has to clear it itself.
            total == 0
                ? MediaQuery.paddingOf(context).bottom + AppSpacing.s4
                : AppSpacing.s3,
          ),
          children: [
            _ProgressCard(
              title: ticketTitle,
              category: category,
              done: doneCount,
              total: total,
            ),
            const SizedBox(height: AppSpacing.s4),
            if (total == 0)
              _EmptyChecklistCard(
                isGenerating: isGenerating,
                showSlowHint: showSlowHint,
                onGenerate: onGenerate,
              )
            else ...[
              if (basedOn != null) ...[
                _BasedOnCard(
                  info: basedOn,
                  source: classificationSource,
                  why: why,
                ),
                const SizedBox(height: AppSpacing.s4),
                if (safetyNotes.isNotEmpty) ...[
                  _SafetyNotesBox(notes: safetyNotes),
                  const SizedBox(height: AppSpacing.s4),
                ],
                if (fromKnowledgeBase) ...[
                  const _AiUnavailableBanner(),
                  const SizedBox(height: AppSpacing.s4),
                ],
              ],
              for (var i = 0; i < total; i++) ...[
                if (i > 0) const SizedBox(height: AppSpacing.s3),
                _ChecklistItemCard(
                  key: ValueKey('checklist-item-$i'),
                  title: items[i]['title']?.toString() ?? '',
                  detail: items[i]['detail']?.toString() ?? '',
                  priority: items[i]['priority']?.toString() ?? 'Medium',
                  estimatedTime:
                      items[i]['estimatedTime']?.toString() ?? '10 mins',
                  isDone: i < done.length ? done[i] : false,
                  onToggle: () =>
                      onToggle(i, !(i < done.length ? done[i] : false)),
                ),
              ],
              if (otherSteps.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.s4),
                _OtherStepsSection(steps: otherSteps),
              ],
            ],
          ],
        ),
      ),
      bottomNavigationBar: total == 0
          ? null
          : _BottomBar(
              allDone: allDone,
              isOpeningReport: isOpeningReport,
              isGenerating: isGenerating,
              showSlowHint: showSlowHint,
              onReady: onReady,
              onRegenerate: onGenerate,
            ),
    );
  }
}

/// The actions pinned under the checklist: "Ticket Ready for Report" (once
/// every item is ticked) above "Regenerate Checklist".
class _BottomBar extends StatelessWidget {
  final bool allDone;
  final bool isOpeningReport;
  final bool isGenerating;
  final bool showSlowHint;
  final VoidCallback onReady;
  final VoidCallback onRegenerate;

  const _BottomBar({
    required this.allDone,
    required this.isOpeningReport,
    required this.isGenerating,
    required this.showSlowHint,
    required this.onReady,
    required this.onRegenerate,
  });

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.surfaceBg,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.s3,
            AppSpacing.s1,
            AppSpacing.s3,
            AppSpacing.s3,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (allDone) ...[
                ElevatedButton(
                  onPressed: isOpeningReport ? () {} : onReady,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.resolvedFg,
                    minimumSize: const Size.fromHeight(52),
                  ),
                  child: isOpeningReport
                      ? const SizedBox.square(
                          dimension: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: AppColors.onPrimary,
                          ),
                        )
                      : const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.check),
                            SizedBox(width: AppSpacing.s2),
                            // Wraps instead of overflowing with large text.
                            Flexible(child: Text('Ticket Ready for Report')),
                          ],
                        ),
                ),
                const SizedBox(height: AppSpacing.s2),
              ],
              OutlinedButton.icon(
                onPressed: isGenerating ? null : onRegenerate,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  backgroundColor: AppColors.surfaceCard,
                  foregroundColor: AppColors.primary,
                  side: const BorderSide(color: AppColors.primary, width: 1.5),
                  textStyle: AppText.bodyStrong,
                ),
                icon: isGenerating
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded),
                label: Text(
                  isGenerating ? 'Generating...' : 'Regenerate Checklist',
                ),
              ),
              if (isGenerating && showSlowHint) const SlowHintText(),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProgressCard extends StatelessWidget {
  final String title;
  final String category;
  final int done;
  final int total;

  const _ProgressCard({
    required this.title,
    required this.category,
    required this.done,
    required this.total,
  });

  @override
  Widget build(BuildContext context) {
    final complete = total > 0 && done == total;
    final fraction = total == 0 ? 0.0 : done / total;
    final summary = total == 0
        ? '0 of 0'
        : '$done of $total (${(fraction * 100).round()}%)';

    return Container(
      padding: const EdgeInsets.all(AppSpacing.s4),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.brLg,
        boxShadow: AppShadows.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: AppText.heading.copyWith(color: AppColors.ink),
                ),
              ),
              if (category.isNotEmpty) ...[
                const SizedBox(width: AppSpacing.s2),
                _Pill(
                  label: category,
                  foreground: AppColors.primary,
                  background: AppColors.primaryTint,
                  vertical: AppSpacing.s1,
                  horizontal: AppSpacing.s3,
                ),
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.s3),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Progress',
                  style: AppText.caption.copyWith(color: AppColors.inkMuted),
                ),
              ),
              Text(
                summary,
                style: AppText.caption.copyWith(
                  color: AppColors.ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s2),
          Semantics(
            label: 'Checklist $done of $total done',
            excludeSemantics: true,
            child: ClipRRect(
              borderRadius: AppRadius.brPill,
              child: Container(
                height: 8,
                color: AppColors.border,
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: fraction,
                  child: Container(
                    color: complete ? AppColors.resolvedFg : AppColors.primary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;
  final Color foreground;
  final Color background;
  final double vertical;
  final double horizontal;

  const _Pill({
    required this.label,
    required this.foreground,
    required this.background,
    required this.vertical,
    required this.horizontal,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(vertical: vertical, horizontal: horizontal),
      decoration: BoxDecoration(
        color: background,
        borderRadius: AppRadius.brPill,
      ),
      child: Text(
        label,
        style: AppText.caption.copyWith(
          color: foreground,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _ChecklistItemCard extends StatelessWidget {
  final String title;
  final String detail;
  final String priority;
  final String estimatedTime;
  final bool isDone;
  final VoidCallback onToggle;

  const _ChecklistItemCard({
    super.key,
    required this.title,
    required this.detail,
    required this.priority,
    required this.estimatedTime,
    required this.isDone,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final Color priorityFg;
    final Color priorityBg;
    switch (priority.toLowerCase()) {
      case 'high':
        priorityFg = AppColors.cancelledFg;
        priorityBg = AppColors.cancelledBg;
      case 'medium':
        priorityFg = AppColors.newFg;
        priorityBg = AppColors.newBg;
      default:
        priorityFg = AppColors.resolvedFg;
        priorityBg = AppColors.resolvedBg;
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.s1,
        AppSpacing.s2,
        AppSpacing.s4,
        AppSpacing.s3,
      ),
      // A ticked item keeps the same card; its title and detail are muted.
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.brLg,
        boxShadow: AppShadows.card,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            checked: isDone,
            label: title,
            excludeSemantics: true,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onToggle,
              child: SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: isDone ? AppColors.primary : AppColors.surfaceCard,
                      borderRadius: AppRadius.brSm,
                      border: isDone
                          ? null
                          : Border.all(
                              color: AppColors.borderStrong,
                              width: 1.5,
                            ),
                    ),
                    child: isDone
                        ? const Icon(
                            Icons.check,
                            size: 16,
                            color: AppColors.onPrimary,
                          )
                        : null,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.s1),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: AppSpacing.s2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: AppText.bodyStrong.copyWith(
                            color: isDone ? AppColors.inkFaint : AppColors.ink,
                            decoration: isDone
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.s2),
                      _Pill(
                        label: priority,
                        foreground: priorityFg,
                        background: priorityBg,
                        vertical: 2,
                        horizontal: AppSpacing.s2,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.s1),
                  Text(
                    detail,
                    style: AppText.body.copyWith(
                      color: isDone ? AppColors.inkFaint : AppColors.inkMuted,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s2),
                  Row(
                    children: [
                      const ExcludeSemantics(
                        child: Icon(
                          Icons.access_time_rounded,
                          size: 16,
                          color: AppColors.inkMuted,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.s1),
                      Expanded(
                        child: Text(
                          estimatedTime,
                          style: AppText.caption.copyWith(
                            color: AppColors.inkMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// What the checklist was based on: the issue type, how sure the app is, and
/// (when saved) how it was classified, with an expandable "Why this issue type?".
class _BasedOnCard extends StatefulWidget {
  final BasedOnInfo info;

  /// `ai`, `rule` or empty (older tickets: no badge, no explanation).
  final String source;
  final String? why;

  const _BasedOnCard({required this.info, this.source = '', this.why});

  @override
  State<_BasedOnCard> createState() => _BasedOnCardState();
}

class _BasedOnCardState extends State<_BasedOnCard> {
  bool _open = true;

  @override
  Widget build(BuildContext context) {
    final level = widget.info.level;
    final why = widget.why;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.s4),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.brLg,
        boxShadow: AppShadows.card,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: AppColors.primaryTint,
                borderRadius: AppRadius.brMd,
              ),
              child: const Icon(
                Icons.info_outline,
                size: 20,
                color: AppColors.primary,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(switch (widget.source) {
                  'ai' => 'AI classification',
                  'rule' => 'Keyword match',
                  _ => 'Based on',
                }, style: AppText.caption.copyWith(color: AppColors.inkMuted)),
                Text(
                  widget.info.title,
                  style: AppText.heading.copyWith(color: AppColors.ink),
                ),
                if (level != null) ...[
                  const SizedBox(height: AppSpacing.s2),
                  _Confidence(level: level),
                ],
                if (why != null) ...[
                  const SizedBox(height: AppSpacing.s3),
                  _WhyThisMatch(
                    open: _open,
                    body: why,
                    onToggle: () => setState(() => _open = !_open),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A small rounded label.
class _BadgePill extends StatelessWidget {
  final String text;
  final Color background;
  final Color foreground;

  const _BadgePill({
    required this.text,
    required this.background,
    required this.foreground,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.s2,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: AppRadius.brPill,
      ),
      child: Text(text, style: AppText.caption.copyWith(color: foreground)),
    );
  }
}

/// "Other TM Procedure Steps (n)": the knowledge-base steps that are not in
/// the checklist. Collapsed by default, display only: no checkbox, nothing
/// saved, not counted in the progress.
class _OtherStepsSection extends StatefulWidget {
  final List<KbStepRef> steps;

  const _OtherStepsSection({required this.steps});

  @override
  State<_OtherStepsSection> createState() => _OtherStepsSectionState();
}

class _OtherStepsSectionState extends State<_OtherStepsSection> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final title = 'Other TM Procedure Steps (${widget.steps.length})';
    return Container(
      key: const ValueKey('other-steps-section'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.s4,
        vertical: AppSpacing.s1,
      ),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.brLg,
        boxShadow: AppShadows.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: _open,
            label: title,
            excludeSemantics: true,
            onTap: () => setState(() => _open = !_open),
            child: InkWell(
              onTap: () => setState(() => _open = !_open),
              borderRadius: AppRadius.brMd,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Row(
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSpacing.s2,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: AppText.bodyStrong.copyWith(
                                color: AppColors.ink,
                              ),
                            ),
                            Text(
                              'Not included in this checklist. '
                              'Shown for reference.',
                              style: AppText.caption.copyWith(
                                color: AppColors.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.s2),
                    AnimatedRotation(
                      turns: _open ? 0.5 : 0,
                      duration: const Duration(milliseconds: 150),
                      child: const Icon(
                        Icons.expand_more,
                        size: 20,
                        color: AppColors.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_open) ...[
            for (final step in widget.steps) ...[
              const Divider(height: 1, thickness: 1, color: AppColors.border),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.s3),
                child: Text(
                  step.text,
                  style: AppText.body.copyWith(color: AppColors.inkMuted),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// The "Why this issue type?" header (lightbulb, text, chevron) and its body.
class _WhyThisMatch extends StatelessWidget {
  final bool open;
  final String body;
  final VoidCallback onToggle;

  const _WhyThisMatch({
    required this.open,
    required this.body,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          expanded: open,
          label: 'Why this issue type?',
          excludeSemantics: true,
          onTap: onToggle,
          child: InkWell(
            onTap: onToggle,
            borderRadius: AppRadius.brMd,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                children: [
                  const Icon(
                    Icons.lightbulb_outline,
                    size: 18,
                    color: AppColors.primary,
                  ),
                  const SizedBox(width: AppSpacing.s2),
                  Expanded(
                    child: Text(
                      'Why this issue type?',
                      style: AppText.caption.copyWith(color: AppColors.primary),
                    ),
                  ),
                  AnimatedRotation(
                    turns: open ? 0.5 : 0,
                    duration: const Duration(milliseconds: 150),
                    child: const Icon(
                      Icons.expand_more,
                      size: 20,
                      color: AppColors.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (open)
          Text(
            body,
            key: const ValueKey('why-body'),
            style: AppText.caption.copyWith(color: AppColors.inkMuted),
          ),
      ],
    );
  }
}

/// "Confidence", a three-part bar (High 3, Medium 2, Low 1) and the word, so
/// the level never depends on colour alone.
class _Confidence extends StatelessWidget {
  final String level;

  const _Confidence({required this.level});

  @override
  Widget build(BuildContext context) {
    final (filled, bar) = switch (level) {
      'High' => (3, AppColors.resolvedFg),
      'Medium' => (2, AppColors.chartNew),
      _ => (1, AppColors.closedFg),
    };

    return Semantics(
      container: true,
      label: 'Confidence: $level',
      excludeSemantics: true,
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AppSpacing.s2,
        runSpacing: AppSpacing.s1,
        children: [
          Text(
            'Confidence',
            style: AppText.caption.copyWith(color: AppColors.inkMuted),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const SizedBox(width: AppSpacing.s1),
                Container(
                  key: ValueKey(
                    'confidence-segment-$i-${i < filled ? 'on' : 'off'}',
                  ),
                  width: 20,
                  height: 6,
                  decoration: BoxDecoration(
                    color: i < filled ? bar : AppColors.border,
                    borderRadius: AppRadius.brPill,
                  ),
                ),
              ],
            ],
          ),
          _BadgePill(
            text: level,
            background: switch (level) {
              'High' => AppColors.resolvedBg,
              'Medium' => AppColors.newBg,
              _ => AppColors.closedBg,
            },
            foreground: switch (level) {
              'High' => AppColors.resolvedFg,
              'Medium' => AppColors.newFg,
              _ => AppColors.closedFg,
            },
          ),
        ],
      ),
    );
  }
}

/// A warning banner for a checklist built from the knowledge base because
/// the AI was unavailable.
class _AiUnavailableBanner extends StatelessWidget {
  const _AiUnavailableBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('ai-unavailable-banner'),
      padding: const EdgeInsets.all(AppSpacing.s3),
      decoration: BoxDecoration(
        color: AppColors.newBg,
        borderRadius: AppRadius.brMd,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ExcludeSemantics(
            child: Icon(
              Icons.warning_amber_rounded,
              size: 20,
              color: AppColors.accentStrong,
            ),
          ),
          const SizedBox(width: AppSpacing.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'AI checklist unavailable',
                  style: AppText.bodyStrong.copyWith(color: AppColors.newFg),
                ),
                const SizedBox(height: AppSpacing.s1),
                Text(
                  'Showing the standard TM steps for this issue type. '
                  'Tap Regenerate to try the AI again.',
                  style: AppText.body.copyWith(color: AppColors.newFg),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The safety notes of the knowledge-base entry, straight from its text.
class _SafetyNotesBox extends StatelessWidget {
  final List<String> notes;

  const _SafetyNotesBox({required this.notes});

  @override
  Widget build(BuildContext context) {
    // The same plain white card as the checklist items.
    return Container(
      key: const ValueKey('safety-notes-card'),
      padding: const EdgeInsets.all(AppSpacing.s4),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.brLg,
        boxShadow: AppShadows.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const ExcludeSemantics(
                child: Icon(
                  Icons.warning_amber_rounded,
                  size: 20,
                  color: AppColors.accentStrong,
                ),
              ),
              const SizedBox(width: AppSpacing.s2),
              Expanded(
                child: Text(
                  'Safety Notes',
                  style: AppText.bodyStrong.copyWith(color: AppColors.ink),
                ),
              ),
            ],
          ),
          for (final note in notes) ...[
            const SizedBox(height: AppSpacing.s2),
            // The bullet sits in its own column, so wrapped lines line up.
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 28,
                  child: Text(
                    '\u2022',
                    textAlign: TextAlign.center,
                    style: AppText.body.copyWith(color: AppColors.ink),
                  ),
                ),
                Expanded(
                  child: Text(
                    note,
                    style: AppText.body.copyWith(color: AppColors.ink),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _EmptyChecklistCard extends StatelessWidget {
  final bool isGenerating;
  final bool showSlowHint;
  final VoidCallback onGenerate;

  const _EmptyChecklistCard({
    required this.isGenerating,
    required this.showSlowHint,
    required this.onGenerate,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.s4,
        AppSpacing.s8,
        AppSpacing.s4,
        AppSpacing.s6,
      ),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.brLg,
        boxShadow: AppShadows.card,
      ),
      child: Column(
        children: [
          ExcludeSemantics(
            child: Container(
              width: 72,
              height: 72,
              decoration: const BoxDecoration(
                color: AppColors.primaryTint,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.checklist_rounded,
                size: 36,
                color: AppColors.primary,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.s4),
          Text(
            'No checklist yet',
            textAlign: TextAlign.center,
            style: AppText.heading.copyWith(color: AppColors.ink),
          ),
          const SizedBox(height: AppSpacing.s2),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Text(
              'Tap below to generate an AI-powered checklist customized for this specific issue.',
              textAlign: TextAlign.center,
              style: AppText.body.copyWith(color: AppColors.inkMuted),
            ),
          ),
          const SizedBox(height: AppSpacing.s6),
          ElevatedButton.icon(
            onPressed: isGenerating ? null : onGenerate,
            style: ElevatedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            icon: isGenerating
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.onPrimary,
                    ),
                  )
                : const Icon(Icons.checklist_rounded, size: 20),
            label: Text(
              isGenerating ? 'Generating...' : 'Generate AI Checklist',
            ),
          ),
          if (isGenerating && showSlowHint) const SlowHintText(),
        ],
      ),
    );
  }
}
````

**Fields read by this screen**

- From the ticket (stream of `tickets/{id}`, in `build`): `title`, `category`, `checklistItems`, `checklistDone`, `detectedSubcategory`, `detectedConfidence`, `checklistSource`, `classificationSource`, `aiReason`.
- In `_handleGenerate` and `_generate` (same ticket map): `checklistItems` (does one exist), `category`, `title`, `description`.
- In `_write` (transaction): reads and writes `checklistDone`; writes `updatedAt`.
- In `_saveChecklist`: reads whether `drafts/{id}` exists; writes `checklistItems`, `checklistDone`, `detectedSubcategory`, `detectedConfidence`, `classificationSource`, `aiSubcategory`, `aiConfidence`, `aiReason`, `ruleSubcategory`, `ruleConfidence`, `checklistSource`, `updatedAt` on the ticket, and the stale draft fields on the draft.
- Per item: `title`, `detail`, `priority`, `estimatedTime` are shown. `kbStep` is read only by `otherStepsForChecklist` and is not shown.
- Derived, not stored: safety notes (`ChecklistService.safetyNotesFor(detectedSubcategory)`) and the "Other TM Procedure Steps" list (`ChecklistService.fieldProceduresFor(detectedSubcategory)` minus the saved `kbStep` numbers).
- Not read here: `aiSubcategory`, `aiConfidence`, `ruleSubcategory`, `ruleConfidence` (write-only).

---

## 8. Other uses

Files that read subcategory, confidence, reason, keyword match or checklist fields (found by searching `lib` and `test`).

**In `lib/`**

| File | What it reads | What for |
|---|---|---|
| `lib/core/services/checklist_service.dart` | `detectedSubcategory` of past tickets (in `_getSimilarTicketsContext`), `reports/{id}.technicianNotes` | Selecting past cases of the same subcategory. The technician note is the only past-case text sent to Gemini |
| `lib/utils/similar_cases.dart` | `SimilarCandidate.subcategory`, `notes` | `chooseSimilarCases`: same subcategory only, a usable note (at least 20 characters and 4 words), at most 3 |
| `lib/utils/subcategory_labels.dart` | subcategory id, confidence, source, reason | Display names, "Based on" card text, explanation text |
| `lib/utils/classification_parse.dart` | Gemini's answer | Allowed values, schema, validation, decision |
| `lib/features/technician/checklist_screen.dart` | see section 7 | Display and saving |
| `lib/features/technician/report_screen.dart` | `checklistItems` (titles), `checklistDone` | Builds "Steps Taken" (✓ or ✗ plus title); stores `checklistSignature(checklistItems)` in the draft; `restoreDraft(draft, checklistItems)`; saves `checklistCounts` in the report |
| `lib/utils/report_draft.dart` | `checklistItems` | `checklistSignature` = item titles joined; a draft is restored only if its stored signature equals the current one |
| `lib/utils/checklist_summary.dart` | `checklistItems`, `checklistDone` | `checklistCounts` (done and total), used by `report_screen.dart`, `supervisor/ticket_detail_screen.dart` and `report_pdf_service.dart` |
| `lib/utils/checklist_toggle.dart` | `checklistDone`, `checklistItems` | Tick flips, overlay, `checklistComplete`, `drainWrites` |
| `lib/features/technician/tech_home_screen.dart` | `checklistItems`, `checklistDone` | "Checklist X of Y done" on ticket cards |
| `lib/features/technician/tech_analytics_screen.dart` | `checklistDone` | Analytics counts |
| `lib/features/technician/ticket_detail_screen.dart` | `checklistDone` | Enables the report button when all are done |
| `lib/features/supervisor/ticket_detail_screen.dart`, `lib/core/services/report_pdf_service.dart` | counts through `checklist_summary.dart` | Show or print "Checklist: X of Y Completed" |
| `lib/models/ticket.dart`, `lib/features/customer/customer_home_screen.dart` | no real checklist data | A small model with unused checklist fields |

**Not found:** any supervisor or customer screen that shows `detectedSubcategory`, `detectedConfidence`, `aiReason` or the keyword match. Only the technician Checklist screen reads them. `aiSubcategory`, `aiConfidence`, `ruleSubcategory` and `ruleConfidence` are written and never read.

**In `test/`**

| Test file | Covers |
|---|---|
| `checklist_kb_test.dart` | Knowledge-base entries, Source lines, step counts, the fallback, safety notes, the other-steps logic, exact wording of some entries |
| `checklist_parse_test.dart` | `buildChecklistFromStepEvaluations` and the old `parseChecklistResponse` |
| `checklist_view_test.dart` | The `ChecklistView` widget: classification card, banner, other-steps section, progress |
| `checklist_regenerate_test.dart` | `runChecklistGeneration` (save or keep rules) |
| `checklist_toggle_test.dart` | Tick flips, overlay, drain |
| `classification_parse_test.dart` | AI answer parsing and decision, the classification prompt, explanation text |
| `subcategory_detector_test.dart` | Keyword detector rules |
| `detector_holdout_test.dart` | Accuracy measurement (never fails on a miss); rows hold expected subcategories |
| `similar_cases_test.dart` | `chooseSimilarCases` |
| `report_draft_test.dart` | `checklistSignature`, `restoreDraft`, stale fields |
| `debouncer_test.dart` | Also holds the `checklistCounts` summary tests |
| `ticket_contact_number_test.dart` | Ticket detail screens (mentions checklist fields) |
| `gemini_retry_test.dart` | Retry rules |
| `test/accuracy/set_a_labels.csv` to `set_d_labels.csv` | Labelled tickets (expected category and subcategory; set D also lists steps that must be included or excluded). **Not found:** any test or script that reads these files |

---

## 9. Risks

Things that could break if checklist generation and classification are replaced.

1. **The subcategory exists only after checklist generation.** Auto-assignment runs at ticket creation and uses `category` only. Past cases, labels and the Checklist screen all read `detectedSubcategory`. If RAG replaces classification, anything that expects a subcategory at submission needs a new step.
2. **The 13 subcategory ids are repeated in many places, kept in step by hand:** the keyword detector (`_table`, `tiePriority`, `_categorySubcategories`), the classifier (`classifiableSubcategories`, schema and prompt text), the label map, the knowledge-base `switch`, the tests and the CSVs. An id missing from one place does not throw: the card shows "General procedure" without a confidence bar, and the knowledge-base `default` entry is used for safety notes and other steps.
3. **Saved tickets keep their old ids.** Past-case matching is an exact string match on `detectedSubcategory`. Renaming or removing an id means old tickets stop matching, and old checklists show the wrong "Other TM Procedure Steps" until they are regenerated.
4. **The checklist item shape is read by several files.** `title`, `detail`, `priority`, `estimatedTime` are shown; `kbStep` drives "Other TM Procedure Steps". `checklistSignature` joins item **titles**, so changing how titles are made invalidates saved report drafts. The report text uses item titles only.
5. **`checklistDone` is a parallel array.** It is index-aligned with `checklistItems`, written per index in a transaction, and read by the home cards, analytics, the report gate (`checklistComplete`, `isChecklistDone`) and the report counts. A RAG checklist must still be a list with a matching list of flags, and regeneration must keep resetting the flags.
6. **The knowledge base is parsed by heading.** `fieldProceduresFromKb` and `safetyNotesFromKb` depend on the exact `Field Procedures:`, `Safety Notes:` and `Source:` headings and the `N. ` numbering. The prompt also tells Gemini the steps are numbered 1 to N. Chunked or retrieved text would break these helpers and the per-step "applies or not" design.
7. **"Other TM Procedure Steps" reads the live knowledge base.** It lists the steps whose number is not among the saved `kbStep` values, using the current text of the entry. If entries are edited or reordered, old tickets show the wrong list.
8. **Tests pin the current wording and behaviour** (step counts, exact step text in some entries, banner text, the fallback limit, prompt content). Replacing the pipeline will fail these tests.
9. **Latency and timeouts.** The whole run is limited to 60 s, classification to 15 s and the checklist call to 35 s (retry included). A new embedding or retrieval call needs its own limit, or the no-AI fallback is reached sooner. The fallback needs the knowledge-base text to stay available without the network.
10. **Fallback and save rules.** A fallback result is saved only on the first generation; on a regenerate it is discarded and the old checklist is kept. `ChecklistService` keeps per-run state (`lastUsedFallback`, `lastDecision`, `lastDetection`, `lastAiClassification`) that the screen reads to save fields, so a replacement must set the same signals or the screen must change.
11. **The API key is shipped inside the app.** `.env` is a Flutter asset, so `GEMINI_API_KEY` is part of the built app and can be read by anyone who unpacks it. A RAG design that sends more data from the phone widens that exposure. A backend call would need a new place for the key.
12. **Package version.** `google_generative_ai` is 0.4.7. **Not found:** any use of an embedding API in the code, and whether this version supports what RAG needs has not been checked.
13. **Firestore rules are unknown.** They are not in the repo. Any new ticket field or new collection (embeddings, chunks, logs) needs the console rules to allow it, and whether technician updates to `tickets` are field-restricted cannot be checked from code.
14. **Past cases are limited.** Only same-subcategory tickets from an unordered set of up to 20 resolved or closed tickets of the same category (`limit(20)`, no ordering), and only a technician note of at least 20 characters and 4 words. A RAG store could replace this, but `similar_cases.dart` and its tests would then be unused.
15. **Existing quirks a rewrite might trip on:** `startedAt` is read in `cancelTicket` but never written, so the "cannot cancel once started" check is always true as written; the accuracy CSVs are not read by any test.
16. **Cost.** Each generation is 2 Gemini calls (up to 4 requests with retries), and the checklist prompt contains the whole knowledge-base entry. Retrieval and embedding calls would add to that on every generate and regenerate.
