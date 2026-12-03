# Sync fixtures

`merge-cases.json` is a copy of `contracts/fixtures/sync/merge-cases.json` in the Yorin monorepo, the golden merge
cases every Yorin app must pass. Update it from there, never by hand. `feature-account`'s `MergeFixturesTest` reads it.
