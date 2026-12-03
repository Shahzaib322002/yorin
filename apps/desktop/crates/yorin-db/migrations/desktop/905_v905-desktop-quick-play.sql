-- Quick play: the release the title last played (add-on, release group, info hash, file name pattern, as JSON), so
-- the next episode picks the same one.
ALTER TABLE desktop_media_pref ADD COLUMN release TEXT;
