-- Who may send newsletters: the owner approves or blocks each sender once, and letters from anyone
-- else wait here instead of the Inbox. Only new tables, so an app that doesn't know them syncs as before.

-- `verified` is whether Cloudflare's DMARC check says the mail really is from the address's domain.
-- An address is decided on once for each, so nobody gets in by writing an approved address in From.
CREATE TABLE newsletter_senders (
  address TEXT NOT NULL,
  verified INTEGER NOT NULL CHECK (verified IN (0, 1)),
  state TEXT NOT NULL CHECK (state IN ('approved', 'blocked')),
  name TEXT NOT NULL,
  decided_at INTEGER NOT NULL,
  PRIMARY KEY (address, verified)
) WITHOUT ROWID;

-- Letters waiting for that decision. Their HTML is here and not in FILES, whose daily writes sync
-- needs, and is null when it was too large to keep. An approved sender's become rows of `incoming`
-- with the same id, and stay here, `released`, until a device has them. `html` is last, so counting
-- what waits doesn't read through it.
CREATE TABLE newsletter_held (
  id TEXT PRIMARY KEY,
  address TEXT NOT NULL,
  verified INTEGER NOT NULL CHECK (verified IN (0, 1)),
  name TEXT NOT NULL,
  subject TEXT NOT NULL,
  published TEXT,
  url TEXT NOT NULL,
  dedup_key TEXT NOT NULL,
  bytes INTEGER NOT NULL,
  received_at INTEGER NOT NULL,
  released INTEGER NOT NULL DEFAULT 0,
  html TEXT
);
