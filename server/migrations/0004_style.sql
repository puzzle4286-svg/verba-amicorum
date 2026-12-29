-- The owner's look (theme, accent, letter font, letter background), shown on their sending page.
-- JSON of whitelisted names only; '' means the app defaults.
ALTER TABLE mailboxes ADD COLUMN style TEXT NOT NULL DEFAULT '';
