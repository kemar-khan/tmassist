/// Settings of the RAG checklist (retrieval from the TM documents).
library;

/// true: the checklist comes from the TM pages (RAG).
/// false: the earlier classification and knowledge-base pipeline is used.
const useRag = true;

/// Set to true only after the TM collaborator has confirmed the safety notes.
const safetyNotesReviewed = false;

/// The TM pages, their embeddings, the prompt and the model settings. Made in
/// Colab by `python rag.py export`; never edit it by hand.
const ragAssetPath = 'assets/rag/rag_index.json';

/// Time limits, retry included. Together they stay under
/// `Timeouts.checklistGeneration`, so the no-AI checklist can still be built.
const ragEmbedTimeout = Duration(seconds: 10);
const ragGenerateTimeout = Duration(seconds: 45);
