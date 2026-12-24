-- Highlights the owner took away, so a device that still has one can't bring it back. A highlight
-- stands only if it was made after this. Only a new table, so an app that doesn't know it syncs as before.
CREATE TABLE highlight_removals (
  id TEXT PRIMARY KEY,
  book_id TEXT NOT NULL,
  at INTEGER NOT NULL
) WITHOUT ROWID;
