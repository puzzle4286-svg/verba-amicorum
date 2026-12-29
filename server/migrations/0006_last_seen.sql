-- When the app last talked to the server (so the owner of the server can see which mailboxes are unused).
ALTER TABLE mailboxes ADD COLUMN last_seen_at INTEGER NOT NULL DEFAULT 0;
