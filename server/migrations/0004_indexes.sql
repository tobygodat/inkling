CREATE INDEX IF NOT EXISTS incoming_url_state ON incoming (url, state);
CREATE INDEX IF NOT EXISTS highlights_readwise_sending ON highlights (readwise_sending) WHERE readwise_sending IS NOT NULL;
CREATE INDEX IF NOT EXISTS documents_active_saved ON documents (deleted, saved_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS books_added ON books (added DESC);
