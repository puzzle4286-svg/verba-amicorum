-- One row per app install. The server never sees the private key.
CREATE TABLE mailboxes (
  id              TEXT PRIMARY KEY,           -- public, goes in the link
  public_key      TEXT NOT NULL,              -- X25519, base64url (32 bytes)
  token_hash      TEXT NOT NULL UNIQUE,       -- SHA-256 hex of the owner's secret token
  tz_offset       INTEGER NOT NULL DEFAULT 0, -- owner's minutes east of UTC (last seen)
  weekly_capacity INTEGER NOT NULL,
  created_at      INTEGER NOT NULL            -- ms since epoch
);

-- Every letter is an opaque encrypted blob.
CREATE TABLE letters (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  mailbox_id  TEXT NOT NULL REFERENCES mailboxes(id) ON DELETE CASCADE,
  week        INTEGER NOT NULL,               -- week index the letter arrived in
  epk         TEXT NOT NULL,                  -- sender's ephemeral public key
  nonce       TEXT NOT NULL,
  ct          TEXT NOT NULL,                  -- ciphertext + GCM tag
  received_at INTEGER NOT NULL,
  opened_at   INTEGER                         -- NULL until the owner opens it
);
CREATE INDEX letters_week ON letters (mailbox_id, week);
CREATE INDEX letters_queue ON letters (mailbox_id, opened_at, id);
