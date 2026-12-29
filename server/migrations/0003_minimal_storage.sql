-- The server keeps only what it needs:
--  * letters until the owner has opened them and the app has confirmed it saved them,
--  * the week's counter and the last-opened time on the mailbox row (so opened letters can go),
--  * single-use invite codes (deleted when used or expired).

ALTER TABLE mailboxes ADD COLUMN week_idx INTEGER NOT NULL DEFAULT -1;
ALTER TABLE mailboxes ADD COLUMN week_count INTEGER NOT NULL DEFAULT 0;
ALTER TABLE mailboxes ADD COLUMN last_open_at INTEGER NOT NULL DEFAULT 0;

-- Carry existing mailboxes over.
UPDATE mailboxes SET
  week_idx     = COALESCE((SELECT MAX(week) FROM letters WHERE mailbox_id = mailboxes.id), -1),
  week_count   = COALESCE((SELECT COUNT(*) FROM letters l WHERE l.mailbox_id = mailboxes.id
                           AND l.week = (SELECT MAX(week) FROM letters WHERE mailbox_id = mailboxes.id)), 0),
  last_open_at = COALESCE((SELECT MAX(opened_at) FROM letters WHERE mailbox_id = mailboxes.id), 0);

CREATE TABLE invites (
  code_hash  TEXT PRIMARY KEY,   -- SHA-256 of the normalized code; the code itself is never stored
  expires_at INTEGER NOT NULL
);

-- Proof-of-work is replaced by Turnstile.
DROP TABLE challenges;
