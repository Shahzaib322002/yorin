-- Automatic downloads (new chapters of chosen categories, rolling episodes): rows the app queued by itself. They wait
-- while the computer is on battery or a metered connection (when the OS says so); the user's own downloads never do.
ALTER TABLE desktop_download ADD COLUMN auto INTEGER NOT NULL DEFAULT 0;
