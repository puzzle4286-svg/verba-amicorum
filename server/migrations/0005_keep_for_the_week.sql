-- Letters now stay on the server for the week they arrive (and the next), and every device downloads them.
-- Opening is done by the app: the server only schedules the one-a-day order and remembers what was opened.
--  * reveal_day: the local day (days since 1970, owner's time zone) a letter may be opened. At most one per day, in order.
--  * last_reveal_day: the latest day handed out on the mailbox, so the next letter gets the day after.
ALTER TABLE letters ADD COLUMN reveal_day INTEGER NOT NULL DEFAULT 0;
ALTER TABLE mailboxes ADD COLUMN last_reveal_day INTEGER NOT NULL DEFAULT -1;
