-- His collections of articles and books, as the devices sync them. One new table that nothing else reads, so
-- an app or a Worker that doesn't know it works as before, and rolling the Worker back needs no change here.

-- The whole shelf as JSON, which only the devices take apart (src/collections.ts). `version` counts every
-- write taken. Only the latest is kept. A row of D1 holds 2 MB, so a long one is in parts.
CREATE TABLE collection_parts (
  version INTEGER NOT NULL,
  part INTEGER NOT NULL,
  text TEXT NOT NULL,
  PRIMARY KEY (version, part)
);
