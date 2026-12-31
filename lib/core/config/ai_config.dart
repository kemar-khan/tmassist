/// The Gemini model of the ticket suggestion. The technician checklist takes
/// its model from the RAG data file.
///
/// Sampling settings (temperature, topP, topK) are not sent: Gemini 3.x
/// models deprecate them.
const geminiModel = 'gemini-3.5-flash-lite';
