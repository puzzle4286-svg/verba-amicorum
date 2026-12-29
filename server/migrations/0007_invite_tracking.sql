-- Invite codes the server owner can see and hand out. An unused code is kept readable so it can be shown
-- on the admin page; once used, the code itself is wiped and only the dates remain.
ALTER TABLE invites ADD COLUMN code TEXT;
ALTER TABLE invites ADD COLUMN created_at INTEGER NOT NULL DEFAULT 0;
ALTER TABLE invites ADD COLUMN given_out INTEGER NOT NULL DEFAULT 0;
ALTER TABLE invites ADD COLUMN used_at INTEGER;
