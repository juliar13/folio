CREATE TABLE library (
  singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
  revision INTEGER NOT NULL DEFAULT 0,
  refreshed_at INTEGER
) STRICT;
INSERT INTO library (singleton) VALUES (1);

CREATE TABLE folders (
  name TEXT PRIMARY KEY
) STRICT;

CREATE TABLE subscriptions (
  id TEXT PRIMARY KEY,
  url TEXT NOT NULL UNIQUE,
  title TEXT NOT NULL,
  website_url TEXT,
  folder TEXT REFERENCES folders(name) ON UPDATE CASCADE ON DELETE SET NULL,
  tint TEXT NOT NULL
) STRICT;

CREATE TABLE articles (
  feed_id TEXT NOT NULL REFERENCES subscriptions(id) ON DELETE CASCADE,
  entry_id TEXT NOT NULL,
  entry TEXT NOT NULL,
  received_at INTEGER NOT NULL,
  is_read INTEGER NOT NULL DEFAULT 0,
  is_saved INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (feed_id, entry_id)
) STRICT;

CREATE TABLE operations (
  key TEXT PRIMARY KEY,
  request TEXT NOT NULL,
  recorded_at INTEGER NOT NULL
) STRICT;

PRAGMA user_version = 1;
