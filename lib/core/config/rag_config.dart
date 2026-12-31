/// Settings of the RAG checklist (retrieval from the TM documents).
library;

/// The TM pages, their embeddings, the prompt and the model settings. Made in
/// Colab by `python rag.py export`; never edit it by hand.
const ragAssetPath = 'assets/rag/rag_index.json';

/// Time limits, retry included. Together they stay under
/// `Timeouts.checklistGeneration`.
const ragEmbedTimeout = Duration(seconds: 10);
const ragGenerateTimeout = Duration(seconds: 45);

/// The checklist request of Gemini is often answered with 503 (overloaded), so
/// it may run up to [ragGenerateTries] times, waiting [ragGenerateRetryPause],
/// twice that, then four times that between the tries (2, 4, 8 s). All tries
/// and waits together stay inside [ragGenerateTimeout].
const ragGenerateTries = 4;
const ragGenerateRetryPause = Duration(seconds: 2);
