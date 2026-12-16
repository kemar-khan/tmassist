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
