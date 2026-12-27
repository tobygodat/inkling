-- Folders of notes, as the devices sync them. Only new tables and two triggers, so an app or a Worker that
-- doesn't know them works as before, and rolling the Worker back needs no change here.

-- Every folder and note. `parent` is a folder's id, or '' at the top; the row with id '' is the top
-- itself and only carries its agent settings. `key` is the name as a disk that ignores case compares it:
-- no two live items in one folder share one (src/notes.ts sees to it). `version` counts the texts taken.
-- `trash` is '' for a live item, or the id of the item whose deletion took this one along, so a deleted
-- folder comes back whole. `document` is the version of the row in `documents` this note was last in step
-- with, or 0 for a note the older apps don't see. `seq` is the clock's value when the row last changed.
CREATE TABLE notes (
  id TEXT PRIMARY KEY,
  parent TEXT NOT NULL,
  name TEXT NOT NULL,
  key TEXT NOT NULL,
  folder INTEGER NOT NULL CHECK (folder IN (0, 1)),
  version INTEGER NOT NULL,
  hash TEXT NOT NULL,
  bytes INTEGER NOT NULL,
  saved_at INTEGER NOT NULL,
  device TEXT NOT NULL,
  parent_at INTEGER NOT NULL,
  name_at INTEGER NOT NULL,
  reading INTEGER CHECK (reading IN (0, 1)),
  editing INTEGER CHECK (editing IN (0, 1, 2)),
  trash TEXT NOT NULL,
  trashed_at INTEGER NOT NULL,
  document INTEGER NOT NULL,
  seq INTEGER NOT NULL
);

CREATE INDEX notes_changed ON notes (seq, id);
CREATE INDEX notes_children ON notes (parent, key);

-- The texts, the latest and those before it, so a device that edited an older one can merge. A row of D1
-- holds 2 MB, so a long text is in parts.
CREATE TABLE note_texts (
  id TEXT NOT NULL,
  version INTEGER NOT NULL,
  part INTEGER NOT NULL,
  text TEXT NOT NULL,
  PRIMARY KEY (id, version, part)
);

-- One row. Every change to the notes counts `seq` up, and is made only if `seq` is still what it was when
-- the change was worked out, so two requests at once can't cross. `stale` says an older app wrote to
-- `documents` since, which the next notes request takes in.
CREATE TABLE note_clock (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  seq INTEGER NOT NULL,
  stale INTEGER NOT NULL
);
INSERT INTO note_clock (id, seq, stale) VALUES (1, 1, 1);

CREATE TRIGGER documents_added AFTER INSERT ON documents BEGIN
  UPDATE note_clock SET seq = seq + 1, stale = 1;
END;
CREATE TRIGGER documents_changed AFTER UPDATE ON documents BEGIN
  UPDATE note_clock SET seq = seq + 1, stale = 1;
END;
