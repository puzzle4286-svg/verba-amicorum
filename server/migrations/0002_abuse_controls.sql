-- Public link id is separate from the internal id so the owner can rotate the link.
ALTER TABLE mailboxes ADD COLUMN link_id TEXT;
UPDATE mailboxes SET link_id = id;
CREATE UNIQUE INDEX mailboxes_link_id ON mailboxes (link_id);
ALTER TABLE mailboxes ADD COLUMN paused INTEGER NOT NULL DEFAULT 0;

-- Random per-deployment salt, used to hash client IPs (we never store raw IPs).
CREATE TABLE meta (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

-- Fixed-window counters keyed by scope + hashed client.
CREATE TABLE rate_limits (
  key        TEXT NOT NULL,
  window     INTEGER NOT NULL,
  count      INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  PRIMARY KEY (key, window)
) WITHOUT ROWID;
CREATE INDEX rate_limits_expiry ON rate_limits (expires_at);

-- Single-use proof-of-work challenges for the sending website.
CREATE TABLE challenges (
  id         TEXT PRIMARY KEY,
  mailbox_id TEXT NOT NULL,
  salt       TEXT NOT NULL,
  bits       INTEGER NOT NULL,
  expires_at INTEGER NOT NULL
);
CREATE INDEX challenges_expiry ON challenges (expires_at);
