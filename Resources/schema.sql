PRAGMA user_version = 2;   -- v2 (0.5.2): entries.icon

-- Machines: 'laptop' (this Mac) and 'mini' (over SSH). Room for more.
CREATE TABLE machines (
  id          TEXT PRIMARY KEY,            -- 'laptop', 'mini'
  hostname    TEXT NOT NULL,
  ssh_target  TEXT,                        -- NULL for this Mac
  last_seen   INTEGER
);

CREATE TABLE groups (
  id          TEXT PRIMARY KEY,
  name        TEXT NOT NULL UNIQUE,
  sort_order  INTEGER NOT NULL DEFAULT 0,
  created_at  INTEGER NOT NULL
);

CREATE TABLE entries (
  id            TEXT PRIMARY KEY,                     -- stable forever
  kind          TEXT NOT NULL CHECK (kind IN ('window','tab','chat')),   -- chat = chat-only (no window)  ⚑ tab
  state         TEXT NOT NULL CHECK (state IN ('live','closed')),
  machine_id    TEXT NOT NULL REFERENCES machines(id),  -- where the tmux/chat runs (window itself is always on this Mac)
  title         TEXT NOT NULL DEFAULT '',             -- last raw title
  clean_title   TEXT NOT NULL DEFAULT '',             -- for matching + 2-letter chip
  user_name     TEXT,                                 -- optional rename (card action)
  created_at    INTEGER NOT NULL,
  closed_at     INTEGER,
  last_focused  INTEGER,                              -- "you looked" (heat)
  last_activity INTEGER,                              -- "it did something"
  activity      TEXT NOT NULL DEFAULT 'unknown'
                CHECK (activity IN ('unknown','idle','busy','finished','ask')),   -- ask = chat waiting for you (added in build 1, from session status 'waiting')
  unread        INTEGER NOT NULL DEFAULT 0,           -- finished after your last look
  pin_order     INTEGER,                              -- NULL = not pinned; 1..n left to right (J4)
  shrunk        INTEGER NOT NULL DEFAULT 0,           -- S4
  archived_at   INTEGER,                              -- J3: hidden, window stays open
  archive_mode  TEXT CHECK (archive_mode IN ('auto','manual')),
  group_id      TEXT REFERENCES groups(id) ON DELETE SET NULL,          -- J2: one group per entry
  parent_id     TEXT REFERENCES entries(id) ON DELETE SET NULL,         -- J1
  parent_source TEXT CHECK (parent_source IN ('auto','manual')),
  space_id      INTEGER,                              -- last known Space (SkyLight managed id; valid this login only, never a binding)
  desktop_num   INTEGER,                              -- what you see: "Desktop 2" (0 = full-screen Space). Added after gate v2
  frame_x REAL, frame_y REAL, frame_w REAL, frame_h REAL,               -- last known frame (top-left coords, main display)
  full_screen   INTEGER NOT NULL DEFAULT 0,
  tab_group     TEXT,                                 -- native tab group key (⚑)
  icon          TEXT,                                 -- 0.5.2: "emoji:🎵" | "sticker:<id>" | NULL (picker on the card)
  tmux_win      TEXT,                                 -- 0.5.2: the tmux window the rename went to: "<host><TAB>@<id>" (a clear goes to the same one)
  auto_name     TEXT,                                 -- 0.5.2: the automatic name at rename time (tmux shows the new name meanwhile)
  CHECK (parent_id IS NULL OR parent_id <> id)
);
CREATE INDEX entries_state   ON entries(state);
CREATE INDEX entries_pin     ON entries(pin_order) WHERE pin_order IS NOT NULL;
CREATE INDEX entries_parent  ON entries(parent_id);
CREATE INDEX entries_group   ON entries(group_id);
CREATE UNIQUE INDEX entries_pin_unique ON entries(pin_order) WHERE pin_order IS NOT NULL;

-- One level of nesting only (J1): a parent can't have a parent, a child can't have children.
CREATE TRIGGER nest_one_level_ins BEFORE INSERT ON entries
WHEN NEW.parent_id IS NOT NULL AND (
  (SELECT parent_id FROM entries WHERE id = NEW.parent_id) IS NOT NULL
  OR EXISTS (SELECT 1 FROM entries WHERE parent_id = NEW.id))
BEGIN SELECT RAISE(ABORT, 'nesting is one level'); END;
CREATE TRIGGER nest_one_level_upd BEFORE UPDATE OF parent_id ON entries
WHEN NEW.parent_id IS NOT NULL AND (
  (SELECT parent_id FROM entries WHERE id = NEW.parent_id) IS NOT NULL
  OR EXISTS (SELECT 1 FROM entries WHERE parent_id = NEW.id))
BEGIN SELECT RAISE(ABORT, 'nesting is one level'); END;

-- How an entry finds its window (section 2 ladder). Many rows per entry.
CREATE TABLE bindings (
  entry_id    TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,
  kind        TEXT NOT NULL CHECK (kind IN ('cgwid','claude_session','claude_pid','ax_document','tmux','ssh_tmux','launch_cmd','cwd_title','order')),
  value       TEXT NOT NULL,           -- cgwid: "12345"; claude_session: "<machine>:<uuid>"; claude_pid: "<pid>" (live only); ax_document: folder path; tmux: "<machine>:<session>:@<win>.%<pane>"; ssh_tmux: laptop window attached to a mini session
  live        INTEGER NOT NULL DEFAULT 1,   -- cgwid rows go live=0 when the window dies
  updated_at  INTEGER NOT NULL,
  PRIMARY KEY (entry_id, kind, value)
);
CREATE INDEX bindings_lookup ON bindings(kind, value);

-- Reopen recipe (S3) + chat link for conversation search. One row per entry, refreshed on change.
CREATE TABLE recipes (
  entry_id          TEXT PRIMARY KEY REFERENCES entries(id) ON DELETE CASCADE,
  cwd               TEXT,
  tmux_session      TEXT,
  tmux_window       TEXT,
  tmux_pane         TEXT,
  launch_cmd        TEXT,              -- e.g. --command=/tmp/...attach-<name>.sh
  last_command      TEXT,              -- typed, never run (S3)
  claude_session_id TEXT,              -- from ~/.claude/sessions/<pid>.json
  transcript_path   TEXT,              -- ~/.claude/projects/<cwd-slug>/<id>.jsonl (on machine_id)
  reopen_mode       TEXT NOT NULL DEFAULT 'type' CHECK (reopen_mode IN ('type')),
  updated_at        INTEGER NOT NULL
);
CREATE INDEX recipes_claude ON recipes(claude_session_id);

-- Event log (heat, ⌥Tab order, stats, archive age). Small rows; pruned after 90 days.
CREATE TABLE events (
  id        INTEGER PRIMARY KEY,
  entry_id  TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,
  at        INTEGER NOT NULL,
  kind      TEXT NOT NULL CHECK (kind IN ('focus','activity','title','created','closed','reopened',
                                          'pinned','unpinned','archived','unarchived','moved')),
  detail    TEXT                    -- small JSON or short text (e.g. 'busy', new title)
);
CREATE INDEX events_entry_at ON events(entry_id, at);
CREATE INDEX events_kind_at  ON events(kind, at);

-- Workspaces + sessions (J2). kind 'session' = automatic snapshot; 'workspace' = named by you.
CREATE TABLE workspaces (
  id          TEXT PRIMARY KEY,
  kind        TEXT NOT NULL CHECK (kind IN ('workspace','session')),
  name        TEXT NOT NULL,
  created_at  INTEGER NOT NULL,
  updated_at  INTEGER NOT NULL,
  layout      TEXT                  -- JSON: arrange on/off, split state, screen setup
);
CREATE TABLE workspace_items (
  workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
  entry_id     TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,
  position     INTEGER NOT NULL,
  frame_x REAL, frame_y REAL, frame_w REAL, frame_h REAL,
  space_id     INTEGER,
  full_screen  INTEGER NOT NULL DEFAULT 0,
  pin_order    INTEGER,
  PRIMARY KEY (workspace_id, entry_id)
);

-- Split screen (Stage 4): each window's page.
CREATE TABLE split_pages (
  entry_id   TEXT PRIMARY KEY REFERENCES entries(id) ON DELETE CASCADE,
  url        TEXT,                  -- http(s) only
  pinned     INTEGER NOT NULL DEFAULT 0,
  ratio      REAL,                  -- Ghostty share of the width, 0..1
  preset     TEXT CHECK (preset IN ('half','phone','ipad','tv','custom')),
  zoom       REAL,
  updated_at INTEGER NOT NULL
);

-- Conversation search (Stage 3). One row per thing we read text from.
CREATE TABLE text_sources (
  id          INTEGER PRIMARY KEY,
  machine_id  TEXT NOT NULL REFERENCES machines(id),
  kind        TEXT NOT NULL CHECK (kind IN ('transcript','scrollback')),
  locator     TEXT NOT NULL,         -- transcript: absolute .jsonl path on that machine; scrollback: tmux target
  entry_id    TEXT REFERENCES entries(id) ON DELETE SET NULL,   -- NULL until matched to a window/chat entry
  claude_session_id TEXT,
  byte_offset INTEGER NOT NULL DEFAULT 0,   -- transcripts only grow: read from here next time
  file_mtime  INTEGER,
  last_indexed INTEGER,
  closed_at   INTEGER,               -- chat/pane gone; pruned after search.closed_days (Q4)
  excluded    INTEGER NOT NULL DEFAULT 0,   -- "forget this chat" / excluded folder
  UNIQUE (machine_id, kind, locator)
);
CREATE INDEX text_sources_entry ON text_sources(entry_id);

-- Full-text index. User + assistant words and scrollback only (Q3: no tool output). Secrets masked before insert.
CREATE VIRTUAL TABLE text_index USING fts5(
  text,
  role UNINDEXED,          -- 'user' | 'assistant' | 'scrollback'
  source_id UNINDEXED,     -- text_sources.id
  at UNINDEXED,            -- ms time of the message / capture
  tokenize = 'porter unicode61 remove_diacritics 2',
  prefix = '2 3'
);

CREATE TABLE settings (
  key    TEXT PRIMARY KEY,
  value  TEXT NOT NULL      -- JSON
);
