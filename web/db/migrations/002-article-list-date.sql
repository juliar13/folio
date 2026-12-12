ALTER TABLE library ADD COLUMN ignore_updated_articles INTEGER NOT NULL DEFAULT 0
  CHECK (ignore_updated_articles IN (0, 1));
ALTER TABLE articles ADD COLUMN original_list_date INTEGER;

PRAGMA user_version = 2;
