# Shiori platform architecture

The target architecture for Shiori as one product on iOS, Android, desktop and the web: where the
code lives, how the apps share contracts and code, how builds and releases run, and how we get there
from today's separate repos. It is written to be decision-ready. **Decided** rows are what we'd do;
**Open** rows need the user's call, each with a recommendation.

Written 2026-11-29. It builds on `docs/MEDIA_PLAN.md`, `docs/DESKTOP_PLAN.md`,
`docs/media-backup-format.md`, `docs/media-runtime.md`, `docs/RELEASING-IOS.md`, mihon's
`RELEASING-SHIORI.md` and `docs/WEBSITE_PLAN.md`. This is planning only. Nothing here moves code
until the media work (batch 3) is done and the user approves the migration.

**House rules carried into every section**

- One maintainer working with AI agents: fewer moving parts beats elegance.
- The work email never appears in public history. Public code is published only as squashed commits
  authored `Yorin <yorinapp@users.noreply.github.com>`.
- No `Co-Authored-By` or Claude trailers in any commit, in any repo.
- Pushes and releases stay **user-triggered** (a command the user runs, or a `workflow_dispatch`
  click). Automation does the work; the user presses the button.
- Clean, uncluttered, premium UI on every platform.

---

## 0. Summary

| # | Topic | Status | Recommendation |
|---|---|---|---|
| A1 | Repo topology | Decided | Private monorepo **`yorinapp/yorin`** (the current iOS repo, already renamed) holding all apps, shared contracts, Rust core, backend and docs. |
| A2 | Android placement | Decided (updated 2026-12-03: upstream Mihon is no longer merged; `apps/android` is the only home and the `mihon` repo is archived) | `apps/android` as a **git subtree** of the Mihon fork with full history, plus an `upstream` remote for mihonapp/mihon. |
| A3 | Public satellites | Decided | Kept separate on purpose: `shiori-extensions` (community), release repos `yorin-ios`, `yorin-android`, `yorin-desktop`. Public source is exported by CI as squashed commits. |
| A4 | Social | Decided | A **build flavor** on every platform (iOS compile-time flag like Android's `-Pshiori.social`), replacing the long-lived iOS `friends` branch. |
| A5 | Shared code | Decided | Contracts and golden fixtures first (cheap, high value). Rust `core/` is used by desktop from day one and reaches mobile through **UniFFI**, one crate at a time, starting with the backup codec. |
| A6 | Tooling | Decided | Native build systems per app; **`just`** as the one task runner; GitHub Actions with path filters. |
| A7 | Versioning | Decided | One product version (`0.21.3`), per-platform build numbers (iOS and Android both at 51 today). |
| A8 | Releases | Decided | One `release` workflow, run by hand, that builds and publishes to the three release repos and redeploys the website. |
| A9 | Desktop repo | **Open** (O1) | Start desktop **inside the monorepo** (`apps/desktop`), which supersedes D2 in `DESKTOP_PLAN.md`, if the migration happens first. Otherwise start in `shiori-desktop-src` as that plan says and subtree it in later. |
| A10 | Timing | **Open** (O2) | Migrate right after media batch 3, before desktop M0. About **2–3 weeks** of agent-assisted work. |

---

## 1. Today

| Repo (GitHub) | Local folder | Visibility | Content | Branches that matter |
|---|---|---|---|---|
| `yorinapp/yorin` (was `tachiyomi-ios`) | `projects/tachiyomi-ios` | private | iOS app (SwiftUI, XcodeGen, `Packages/MangaKit`), docs, `backend/` (Supabase, `friends` only) | `main` = Shiori, `friends` = Shiori Friends (+ `App/Friends`, `backend/`, `cards/`, `tools/`) |
| `mihonapp/mihon` fork | `projects/mihon` | `origin` is upstream; no private remote | Android app, both builds from one tree via `-Pshiori.social` | `friends` |
| `yorinapp/yorin-android` | n/a | public | Squashed `shiori-public` source + APK releases | `main` |
| `yorinapp/yorin-ios` | n/a | public | IPA releases read by the in-app updater | n/a |
| `shiori-extensions` (was `tachiyomi-ios-extensions`) | `tachiyomi-ios-extensions` | public | Source SDK, manga + media sources, media prelude; CI publishes `dist/` to the `repo` branch (`index.json`, `media.json`) | `main`, `repo` |
| `yorinapp/yorin-desktop` | n/a | public (planned) | Desktop installers + `latest.json` for the Tauri updater | n/a |

**Pain points this architecture removes**

- Contracts (backup field plan, media prelude, palettes, fixtures) are copied between repos by
  scripts (`sync-media-prelude.sh`, `sync-media-sources.sh`) and drift silently.
- The iOS `friends` branch has to be merged after every batch; it diverges by ~460 files.
- Releases are manual, multi-step and per-repo; the build number has to be kept in step by hand.
- The Android fork has no private remote: its only backup is the local disk and the squashed
  public export.

---

## 2. Target repo topology

```
yorinapp/yorin                       private product monorepo (the current iOS repo)
├─ apps/
│  ├─ ios/          SwiftUI app: App/, Packages/MangaKit, project.yml, AppTests, UITests
│  ├─ android/      Mihon fork (git subtree, full history; upstream = mihonapp/mihon)
│  ├─ desktop/      Tauri 2: src-tauri/ (app crate) + ui/ (SvelteKit SPA)
│  └─ web/          SvelteKit website and later web app (see WEBSITE_PLAN.md)
├─ core/            Rust workspace: shiori-backup, shiori-media-core, shiori-trackers,
│                   shiori-sync, shiori-js, shiori-db … (desktop uses all; mobile via UniFFI)
├─ packages/
│  └─ ui/           Svelte design system shared by desktop + web (tokens from contracts/)
├─ contracts/       the cross-platform truth, versioned, with codegen and golden fixtures
│  ├─ backup/       shiori_backup.proto (field plan), CHANGELOG.md
│  ├─ media-host/   mediaApi JSON Schema + pinned media-prelude.js (+ .sha256)
│  ├─ manga-host/   host API level 2 (pinned copy of the SDK's host.ts)
│  ├─ sync/         Shiori Sync folder format 3 spec + JSON Schema
│  ├─ trackers/     trackers.json: ids, scales, status maps per media type
│  ├─ design/       tokens.json (DTCG) → Swift / Kotlin / CSS
│  ├─ social/       Supabase API contract (from backend/README.md)
│  └─ fixtures/     golden files every platform's CI must pass (today's docs/media-fixtures)
├─ backend/         Supabase: migrations, edge functions, seed (moved from the friends branch)
├─ docs/            plans, ADRs (docs/adr/NNNN-*.md), parity matrix, release guides
├─ tools/           codegen, export-public, bump-version, card-admin, fixture makers
├─ justfile         one entry point for every task
└─ .github/workflows/
```

### Why each part is where it is

| Path | Why |
|---|---|
| **Monorepo at all** | One maintainer, many agents. A contract change and every platform's adoption land in **one commit and one PR**, and CI proves all platforms still pass the fixtures. No cross-repo version dance, no copy scripts. |
| `apps/ios` | The repo is already the iOS repo. `git mv` keeps its history and every existing worktree workflow. |
| `apps/android` as a subtree | Upstream Mihon must stay mergeable. A subtree keeps the full fork history, so `git subtree pull` from `upstream` merges normally. A submodule would mean a second repo, detached heads and agents forgetting to bump the pointer. |
| `apps/desktop` | Desktop is the first consumer of `core/` and `packages/ui`; putting it next to them avoids publishing crates and npm packages privately. |
| `apps/web` | Shares `packages/ui` and tokens with desktop and reads release data the release workflow produces. |
| `core/` (Rust) | Desktop needs a Rust core anyway (Tauri). Writing the pure logic once (backup codec, episode mapping, watched rules, tracker math) and reusing it on mobile through UniFFI shrinks three implementations to one, but only where it pays (see §5). |
| `packages/ui` | One design system for the two web-tech surfaces. Mobile stays native (SwiftUI, Compose) and gets the same **tokens**, not the same components. |
| `contracts/` | Formats are what make Shiori one product: a backup made on any app restores on any other, a source runs on every host. They deserve one home, a version, a changelog and tests in every app. |
| `backend/` | Leaves the `friends` branch. It's private infrastructure, not app code, and is excluded from every public export. |
| `docs/` | ADRs record why; the parity matrix shows what each platform has. Agents read them first. |
| `tools/` | Scripts that touch more than one app (codegen, export, version bump) shouldn't live inside any single app. |

### Public satellites, kept separate on purpose

| Repo | Why it stays out of the monorepo |
|---|---|
| `shiori-extensions` | **Community-facing.** Contributors fork it and open PRs; forks of the monorepo would expose private code. It's consumed **at runtime** (apps fetch `repo/index.json`, `repo/media.json`), not at build time, so it needs no build coupling. It stays the source of truth for the host contracts it defines; the monorepo vendors pinned copies in `contracts/manga-host` and `contracts/media-host` (sha256-checked in CI), as `sync-media-prelude.sh` does today. |
| `yorin-ios` | The in-app updater reads `api.github.com/repos/yorinapp/yorin-ios/releases`. A release-only repo keeps that stable, public and free of source. |
| `yorin-android` | Same for Android, plus the squashed public source the Mihon licence (Apache-2.0) and community expect. |
| `yorin-desktop` | Hosts installers and the Tauri updater's `latest.json`. |

**Automated public export.** A `public-export` workflow (run by hand) builds, for each public
source repo, a tree with private paths removed (social code, `backend/`, `cards/`, card tools,
`Config/Friends*.xcconfig`). It commits that tree with `git commit-tree`, using the previous public
commit as parent and `Yorin <yorinapp@users.noreply.github.com>` as author and committer, then
pushes with a per-repo deploy key. That is today's `shiori-public` recipe, made repeatable. Guards:

- the job fails if any commit it would push carries an author or committer email other than the
  noreply address;
- it scans the exported tree for the patterns in the `FORBIDDEN_PATTERNS` secret (the work email
  domain, Supabase project ref, internal hostnames), so the patterns themselves never sit in the
  repo;
- it builds the plain flavor **from the exported tree** before pushing, which proves the export is
  complete and has no social code.

---

## 3. Architecture diagram

```
                         ┌──────────────────────── yorinapp/yorin (private monorepo) ───────────────────────┐
                         │                                                                                    │
                         │   contracts/  ── codegen ──►  Swift · Kotlin · Rust · TS types + golden fixtures   │
                         │   (backup.proto, media-host schema, sync, trackers, design tokens, social API)     │
                         │        ▲  pinned copy (sha256)                 │ consumed + tested by every app    │
                         │        │                                       ▼                                   │
 ┌──────────────────┐    │   ┌──────────┐  ┌──────────────┐  ┌──────────────────┐  ┌──────────────────────┐   │
 │ shiori-extensions│────┼──►│ apps/ios │  │ apps/android │  │  apps/desktop    │  │      apps/web        │   │
 │ (public)         │    │   │ SwiftUI  │  │ Compose      │  │ Tauri + Svelte   │  │ SvelteKit (static)   │   │
 │ sdk · sources ·  │    │   └────┬─────┘  └──────┬───────┘  └───┬───────┬──────┘  └──────┬───────────────┘   │
 │ media prelude    │    │        │ UniFFI (later) │ UniFFI (later)│ direct│ packages/ui ◄──┘                   │
 │ CI → repo branch │    │        ▼               ▼               ▼       │ (tokens from contracts/design)     │
 └──────┬───────────┘    │   ┌──────────────────────────────────────────┐ │                                    │
        │ runtime fetch  │   │ core/ (Rust): backup · media-core ·      │ │                                    │
        │ index.json,    │   │ trackers · sync · js · db                │ │                                    │
        │ media.json     │   └──────────────────────────────────────────┘ │                                    │
        ▼                │                                                 │                                    │
   all four apps         │   backend/ (Supabase) ◄── social flavor only: Shiori Friends iOS/Android(/desktop) │
                         │                       ◄── web phase 2+ accounts (separate project, see website)    │
                         └───────────────┬───────────────────────┬────────────────────────┬──────────────────┘
                     release workflow    │                       │                        │ deploy workflow
                    (workflow_dispatch)  ▼                       ▼                        ▼
                         ┌──────────────────────┐  ┌──────────────────────┐  ┌──────────────────────────┐
                         │ yorin-ios (public)   │  │ yorin-android        │  │ yorin-desktop (public)   │
                         │ IPAs, v0.21.3-51     │  │ APKs + squashed src  │  │ installers + latest.json │
                         └─────────┬────────────┘  └─────────┬────────────┘  └────────────┬─────────────┘
                                   │ GitHub Releases API (in-app updaters, website download page)
                                   ▼
                         ┌──────────────────────────────────────────────────────────────┐
                         │ Website (Cloudflare Pages): downloads, sources list, changelog│
                         └──────────────────────────────────────────────────────────────┘
```

---

## 4. Social as a build flavor

**Decided.** Social (League, Arena, Cards, suggestions, recaps) becomes a compile-time flavor on
every platform. The `friends` branch is retired after the migration below.

| Platform | Flag | Plain build | Social build |
|---|---|---|---|
| Android | `-Pshiori.social=false` (exists) | `app.shiori`, "Shiori", no Supabase config | `app.mihon.friends`, "Shiori Friends" |
| iOS | `SHIORI_SOCIAL` in `SWIFT_ACTIVE_COMPILATION_CONDITIONS` (new) | target **Shiori**: the old personal bundle ID, "Shiori", asset `Shiori.ipa` | target **ShioriFriends**: "Shiori Friends", `Shiori-Friends.ipa`; target **Tachiyomi** (the maintainer's library), `Tachiyomi-Friends.ipa` |
| Desktop | Cargo feature `social` + Vite env (DESKTOP_PLAN D10) | default | later, private only |

Bundle IDs and asset names stay exactly as `RELEASING-IOS.md` lists them, so installed apps keep
updating in place.

**iOS design.**

- XcodeGen targets from the existing `ReaderApp` template. Only the social targets include
  `App/Friends/**`, `Resources/ShioriCards/**`, the Supabase package and `Config/Friends.xcconfig`.
- The ~22 shared files that `friends` touches today (Library sections, Settings rows, Routes,
  DeepLinks, QuickActions, ReaderCapture, the read log) talk to social through one small seam: a
  `SocialFeatures` protocol registered at app start. The plain build registers a no-op. `#if
  SHIORI_SOCIAL` appears only at the composition root (`TachiyomiApp.swift`, `Routes.swift`), not
  scattered through views.
- Tests run for both flavors in CI.
- **Leak guard.** CI greps the plain IPA and APK for Supabase hosts and social symbol names and fails
  if it finds any.

**Migration path (iOS).**

| Step | Where | Result |
|---|---|---|
| 1 | `friends` | Introduce the `SocialFeatures` seam and the `SHIORI_SOCIAL` flag; move the remaining social code under `App/Friends`. `friends` still builds as today. |
| 2 | `friends` | Add the `ShioriFriends` target; the `Shiori` target drops social sources and the flag. Build all three targets from one commit. Verify each IPA by its asset name and the leak guard. |
| 3 | `main` | Merge `friends` into `main` **once**. This deliberately ends the "never merge friends into main" rule, which exists to keep social out of *public* code; the public export (§2) now does that job by stripping paths. |
| 4 | both | Tag `archive/friends-final`, delete `friends`. All work goes on `main` and its feature branches. |

Effort: **2–4 days**, mostly step 1 (the seam) and checking every flavor on a device.

**Open (O3): public Android source.** `yorin-android` public source is squashed from the
`friends` tree today, so it may already contain social code with an empty config. Recommendation:
move Android social code into its own Gradle module (`feature-social`) included only when
`shiori.social=true`, and strip it in the export, the same as iOS.

---

## 5. Shared code: contracts first, Rust core second

| Layer | Shared how | When |
|---|---|---|
| **Contracts + fixtures** | Files in `contracts/`, codegen into each app, golden tests in each app's CI | Migration phase 3 |
| **Design tokens** | `contracts/design/tokens.json` → Swift `AppTheme` palettes, Compose colours, CSS custom properties | Migration phase 3 (generated once from `AppTheme.swift`, then that JSON is the source) |
| **Rust core on desktop** | Direct Cargo dependency | Desktop M0 |
| **Rust core on mobile** | UniFFI → XCFramework (Swift package) and `.so` + Kotlin bindings (`cargo-ndk`, arm64-v8a) | Incremental, one crate per step, each behind the gate below |

**UniFFI rollout order** (pure, well-tested logic first; nothing touching UI or the OS):

| Step | Crate | Replaces | Why first |
|---|---|---|---|
| 1 | `shiori-backup` | `BackupFieldPlan`/encoder on iOS, the backup models on Android | Highest correctness value (byte-identical backups), clear fixtures, no UI |
| 2 | `shiori-media-core` | `SkipLogic`, `WatchProgressPolicy`, `EpisodeMapper`, `StreamRanker`, parsers | Already specified by shared `logic-cases.json` |
| 3 | `shiori-sync` | Sync folder merge rules | Needed by desktop M4 and Android folder sync (DESKTOP_PLAN D14) |
| Not planned | JS runtimes, networking, DB, players | stay native | Platform integration (JavaScriptCore, QuickJS-kt, AVPlayer, Media3) beats one abstraction |

**Gate for each step:** the Rust crate passes the same golden fixtures as the native code; the app
ships one release with both (Rust behind a switch) and compares output; then the native code is
deleted. Cost to watch: +1–3 MB per app per crate group, and longer CI (Rust cross-compiles), which
is why it's opt-in per crate.

---

## 6. Tooling

### Build systems and `just`

Each app keeps its native build: XcodeGen + `xcodebuild` (iOS), Gradle (Android), Cargo + pnpm
(desktop, web, core, ui). No Bazel, Nx or Turborepo; they cost more to maintain than one person
saves. `just` gives humans and agents one vocabulary:

| Recipe | Does |
|---|---|
| `just bootstrap` | Checks toolchains (Xcode, xcodegen, JDK, Android SDK, Rust, pnpm), installs JS deps, generates the Xcode project |
| `just gen` | Contract codegen (Swift, Kotlin, Rust, TS, CSS) |
| `just test <ios\|android\|desktop\|web\|core\|contracts\|all>` | Unit tests; `contracts` runs every platform's fixture tests |
| `just build-ios [flavor]` / `just build-android [flavor]` / `just build-desktop` | Release builds into `build-out/` (the commands in today's release docs) |
| `just bump <build> [version]` | Sets the build number (and version) in `project.yml`, `app/build.gradle.kts`, `tauri.conf.json`, `Cargo.toml`, `package.json`, `VERSION` |
| `just upstream-android` | Fetches `upstream` and runs the subtree pull (§8) |
| `just export-public <repo> --dry-run` | Local preview of the public export |

### CI (GitHub Actions, path-filtered)

| Workflow | Triggers on | Runner | Runs |
|---|---|---|---|
| `ios.yml` | `apps/ios/**`, `contracts/**`, `core/**` | macos-15 | Build both flavors, tests, leak guard |
| `android.yml` | `apps/android/**`, `contracts/**`, `core/**` | ubuntu | `assembleRelease` both flavors, unit tests, leak guard |
| `desktop.yml` | `apps/desktop/**`, `core/**`, `packages/ui/**`, `contracts/**` | ubuntu (+ 3-OS matrix on release) | clippy, tests, `svelte-check`, build |
| `web.yml` | `apps/web/**`, `packages/ui/**`, `contracts/design/**` | ubuntu | build, Lighthouse budget, preview deploy |
| `contracts.yml` | `contracts/**` | ubuntu | Schema lint, codegen is up to date (diff fails), **then calls every platform's contract-test job** |
| `backend.yml` | `backend/**` | ubuntu | Migrations against a throwaway Postgres, edge function tests |
| `secrets-scan.yml` | every push | ubuntu | gitleaks |
| `release.yml` | `workflow_dispatch` | per platform | §6 release train |
| `public-export.yml` | `workflow_dispatch` | ubuntu | §2 export |

**Open (O4): macOS minutes.** Private repos on the free plan get 2,000 Actions minutes a month and
macOS minutes count ten times, so about 200 macOS minutes. That's roughly 10–15 iOS CI runs. Options:
run `ios.yml` only on PRs into `main` and on release; a **self-hosted runner on the user's Mac**
(free, fastest, needs the Mac awake); or GitHub Pro. Recommendation: self-hosted runner for iOS
plus a cloud fallback for releases.

### Release train

- **One product version** in `/VERSION` (`0.21.3`), shared by all platforms and shown in every
  About screen and the website.
- **Per-platform build numbers**, always increasing: iOS `CURRENT_PROJECT_VERSION`, Android
  `versionCode` (both 51 today, kept equal while it's easy), desktop uses the version only
  (Tauri's updater compares semver). Desktop's first public release takes the then-current product
  version.
- **Public tags stay exactly as the updaters parse them:** `v<version>-<build>` in `yorin-ios` and
  `yorin-android` (optional `-plain` suffix), `v<version>` in `yorin-desktop`. Private tags in the
  monorepo: `ios/v0.21.3-51`, `android/v0.21.3-51`, `desktop/v0.21.3`.

**`release.yml`** (inputs: platforms, notes, `draft` yes/no):

| Job | Builds | Publishes |
|---|---|---|
| ios | `Shiori.ipa`, `Shiori-Friends.ipa`, `Tachiyomi-Friends.ipa`, unsigned (`CODE_SIGNING_ALLOWED=NO`; SideStore re-signs) | `gh release create v<ver>-<build>` on `yorinapp/yorin-ios` |
| android | `Shiori-arm64.apk`, `Shiori-Friends-arm64.apk`, R8 release signed with the **same** debug keystore | Public export push first, then the release on `yorinapp/yorin-android` (gh tags the remote's current `main`) |
| desktop | tauri-action matrix: NSIS/MSI, DMG (+ `.app.tar.gz`), AppImage/deb/rpm, signed `latest.json` | `yorinapp/yorin-desktop` |
| web | Rebuilds the site so the download page and changelog pick up the new releases | Cloudflare Pages |

Release notes come from one `release-notes/<version>.md` with per-platform sections; each job
publishes its section.

### Secrets

| Secret | Local (today's pattern, kept) | CI |
|---|---|---|
| AniList / tracker client ids, signing config (iOS) | `apps/ios/Secrets.xcconfig` (gitignored) | `IOS_SECRETS_XCCONFIG` written to file at build time |
| Supabase URL + **anon** key (social flavor) | `Config/Friends.local.xcconfig` (iOS), `~/.gradle/gradle.properties` (Android) | `SUPABASE_URL`, `SUPABASE_ANON_KEY` |
| Android signing key (debug keystore, must never change) | `~/.android/debug.keystore` | `ANDROID_KEYSTORE_B64` + passwords. **Changing it forces a reinstall and data loss.** |
| Tauri updater key | password manager | `TAURI_SIGNING_PRIVATE_KEY`, `…_PASSWORD` |
| Release / export tokens | n/a | fine-grained PAT `RELEASE_TOKEN` (contents:write on the three release repos only), per-repo deploy keys for public export |
| Cloudflare | n/a | `CLOUDFLARE_API_TOKEN` (Pages edit only), `CLOUDFLARE_ACCOUNT_ID` |
| Supabase **service_role** | never on a client or in CI for apps; only in the Supabase dashboard and edge-function env | `SUPABASE_ACCESS_TOKEN` for migrations, in a `backend` environment |

Rules: nothing secret in the repo (gitleaks enforces this); release secrets live in a GitHub
**environment** `release` with the user as required reviewer; no job echoes secrets or environment
dumps; public exports never include config files.

---

## 7. Contract governance

| Contract | Format | Source of truth | Codegen / check |
|---|---|---|---|
| Backup (`.tachibk`) | `contracts/backup/shiori_backup.proto` (proto2 syntax, so defaults like `favorite = true` can be stated) + field-plan notes from `media-backup-format.md` | monorepo | Rust: prost; Swift/Kotlin: field-number tables checked by tests against the proto (the encoders stay hand-written until UniFFI step 1) |
| Media host (`mediaApi`) | JSON Schema + `media-prelude.js` | `shiori-extensions` | Pinned copy + sha256; TS/Swift/Kotlin model checks |
| Manga host (API level 2) | `host.ts` | `shiori-extensions` (frozen) | Pinned copy |
| Sync folder (format 3) | Markdown spec + JSON Schema | monorepo | Schema validation in tests |
| Trackers | `trackers.json`: ids (MAL 1, AniList 2, Kitsu 3, Simkl 101, Trakt 7701 for media), score scales, status maps | monorepo | Generated enums |
| Design tokens | DTCG `tokens.json` | monorepo | Style Dictionary → Swift, Kotlin, CSS |
| Social API | SQL migrations + `contracts/social/README.md` | `backend/` | Supabase types for TS; Swift/Kotlin DTO tests |
| Golden fixtures | `contracts/fixtures/**` (today's `docs/media-fixtures`) | monorepo | **Every platform's CI must pass them** |

### Compatibility rules

1. **Stock compatibility is a hard requirement.** A Shiori backup restores manga in stock
   Tachiyomi, J2K and Mihon, and anime in Aniyomi. Shiori imports stock Mihon and Aniyomi backups
   (both layouts). Fields 1/2/101 stay byte-identical to the pre-media encoder.
2. **Field numbers are never reused or renumbered.** 1–6999 belong to upstream formats; 77xx is
   ours. Removed fields go in `reserved`.
3. **Readers ignore unknown fields;** writers write only what the contract lists. Every app accepts
   any `ShioriExtras.appId` string.
4. **Additive by default.** A breaking change needs a new version: `formatVersion` (backup extras),
   `mediaApi` (host), sync `minReader`. Apps support the current and previous version of each.
5. **Fixtures are append-only.** A fixture made by an older build must keep decoding forever.
6. **Backend:** expand → migrate → contract migrations; an `app_config.min_build` row lets the
   server turn away clients too old for a change.

### Deprecation policy

| Stage | Meaning | Minimum duration |
|---|---|---|
| Deprecated | Still written and read; marked in the contract changelog and the parity matrix | 2 releases |
| Write-off | Not written; still read | Forever for backups; 2 releases for host APIs and backend |
| Removed | Not read (host APIs and backend only) | n/a |

Every contract change bumps its `CHANGELOG.md` and links an ADR when it's not purely additive.

### ADR template (`docs/adr/NNNN-title.md`)

```markdown
# NNNN. <Decision title>

Status: proposed | accepted | superseded by NNNN
Date: YYYY-MM-DD
Platforms: iOS · Android · desktop · web · backend · extensions

## Context
What forces the decision (one paragraph, link the plan or issue).

## Decision
What we do, stated so an agent can implement it.

## Options considered
| Option | For | Against |

## Consequences
Compatibility impact, migration, contracts touched, parity matrix rows changed.
```

### Parity matrix template (`docs/PARITY.md`)

Status: ✅ shipped · 🚧 in progress · 📅 planned · ➖ not applicable · ❌ won't do.

| Feature | Contract | iOS | Android | Desktop | Web | Notes |
|---|---|---|---|---|---|---|
| Manga library + reader | backup 1/2/101 | ✅ | ✅ | 📅 M1 | ➖ | |
| Anime / Movies & TV | backup 500–503, 7700 | 🚧 | 🚧 | 📅 M2 | ➖ | |
| Backup import/export | backup | ✅ | ✅ | 📅 M1 | 📅 viewer | |
| Sync folder | sync v3 | ✅ manga | ❌ (D14) | 📅 M4 | ➖ | |
| Trackers (AniList, MAL, Kitsu, Trakt, Simkl) | trackers | | | | | |
| Social (flavor) | social | ✅ Friends | ✅ Friends | 📅 M6a | 📅 phase 3 | |

---

## 8. Migration plan (after media batch 3)

Do it on a quiet day with no open feature branches. Every phase ends with all apps building, so it
can stop at any phase.

### Phase 0. Prepare (0.5 day)

```sh
cd yorin
git checkout main && git pull
for b in $(git for-each-ref --format='%(refname:short)' refs/heads/ | grep -vx 'main\|friends'); do
  git tag "archive/$b" "$b"            # keep every old branch as a tag
done
git push origin --tags                  # user-run
# Give the Android fork a private remote first: today its only copy is the local disk.
gh repo create <maintainer>/shiori-android-src --private   # temporary, deleted after phase 2
cd ../mihon && git push git@github.com:<maintainer>/shiori-android-src.git friends   # user-run
```

### Phase 1. Social flavor on iOS (2–4 days)

The steps in §4. Ends with `friends` merged into `main` and archived.

### Phase 2. Restructure the monorepo (1 day)

```sh
cd yorin       # = yorinapp/yorin
git checkout -b monorepo main

# iOS into apps/ios (git mv keeps history: git log --follow, blame)
mkdir -p apps/ios
git mv App AppTests UITests Packages Resources Config project.yml \
       .swiftformat .swiftlint.yml NOTICE SOURCES.md apps/ios/
git mv scripts apps/ios/scripts                       # app-specific scripts
git mv cards tools/cards                              # card art specs + generators (private)
# backend/ and tools/card-admin are already at the root after phase 1;
# the stray root supabase/ folder (CLI temp files only) is deleted.
mkdir -p contracts && git mv docs/media-fixtures contracts/fixtures
git commit -m "Monorepo: move the iOS app to apps/ios, fixtures to contracts/"

# Android with its full history
git remote add android-src git@github.com:<maintainer>/shiori-android-src.git
git fetch android-src friends
git subtree add --prefix=apps/android android-src friends
git remote add upstream https://github.com/mihonapp/mihon.git
git fetch upstream main
git remote remove android-src
```

Then fix paths: `project.yml` relative paths, `.gitignore` entries (`apps/ios/Secrets.xcconfig`,
`apps/android/local.properties`, `build-out/`), and the copy scripts (`sync-media-prelude.sh`,
`sync-media-sources.sh`) now point at `contracts/`. Add the `justfile` and root `CLAUDE.md` (see
below). Merge `monorepo` into `main` with `--no-ff`.

**Pulling upstream Mihon later** (`just upstream-android`):

```sh
git fetch upstream main
git subtree pull --prefix=apps/android upstream main -m "Android: merge upstream Mihon $(date +%F)"
# equivalent and faster on big histories:
# git merge -s recursive -X subtree=apps/android upstream/main
```

Conflicts are resolved inside `apps/android` only. Our Android changes stay in their own modules
where possible (`data-media`, `feature-social`) to keep these merges small, as today.

### Phase 3. Contracts and CI (3–5 days)

1. Create `contracts/` (§7): write `shiori_backup.proto` from `BackupFieldPlan.swift`,
   `tokens.json` from `AppTheme.swift`, `trackers.json`; pin host contracts from
   `shiori-extensions`.
2. Codegen in `tools/codegen`; first output must equal today's hand-written values (tests prove it).
3. Add the workflows (§6), path filters first, release and export last.
4. Retire `sync-media-prelude.sh` copies in favour of `contracts/media-host`.

### Phase 4. Release and export cutover (3–5 days)

1. Run `release.yml` with `draft: true` and compare the assets to a manual build (names, sizes,
   installs over the current app on a device; Android must update in place).
2. Run `public-export.yml --dry-run`; diff against today's `shiori-public`. Then a real export.
3. Retire the manual steps in `RELEASING-IOS.md` and `RELEASING-SHIORI.md` (keep them as the
   fallback section).
4. Delete `shiori-android-src`; archive the local `mihon` folder (don't delete it for a month).

### Phase 5. New apps

`apps/desktop` (desktop M0) and `apps/web` (website phase 1) start here.

### Agent and worktree workflow

- Root `CLAUDE.md` routes agents: which folder for which task, the house rules (no co-author
  trailers, no pushes, lean testing), and "contracts change → run `just test contracts`".
  `apps/android/AGENTS.md`/`CLAUDE.md` stay as they are.
- One worktree per task under `.claude/worktrees/`, branch named `<area>/<topic>` (`ios/…`,
  `android/…`, `contracts/…`). Worktrees share one object store, so Android's history costs disk
  only once.
- Agents scoped to one app may use `git sparse-checkout set apps/ios contracts core` to keep
  searches and indexing small.
- A change spanning platforms is one branch with one commit per platform, so a revert can be
  partial.

### Effort

| Phase | Effort |
|---|---|
| 0 Prepare | 0.5 day |
| 1 Social flavor (iOS) | 2–4 days |
| 2 Restructure + Android subtree | 1 day |
| 3 Contracts + CI | 3–5 days |
| 4 Release + export cutover | 3–5 days |
| **Total** | **~2–3 weeks** (agent-assisted, tests at the end of each phase) |

### Risks and rollback

| Risk | Impact | Mitigation | Rollback |
|---|---|---|---|
| Social code leaks into a public build or export | Private feature goes public | Leak guard on binaries, export builds plain from the stripped tree, path allowlist | Delete the public commit/release; re-export |
| Work email in public history | Permanent exposure | Export rewrites authorship; email check + `FORBIDDEN_PATTERNS` scan fail the job | Force-push the public repo before anyone forks (user-run) |
| Android signing key changes in CI | Users must reinstall, lose data | Keystore fingerprint check in `release.yml` | Rebuild with the right key; never publish an APK that fails the check |
| iOS bundle id or asset name changes | Updater stops offering updates | Asset-name table tested in CI | Re-upload with correct names |
| Upstream Mihon merges get harder | Slower upstream pulls | Subtree keeps history; changes isolated in modules | `git merge --abort`; worst case reset `apps/android` to the pre-merge commit |
| Repo size (Mihon history) | Slower fresh clones | Shared object store in worktrees; `--filter=blob:none` clones | n/a |
| Phase 2 breaks builds | Lost day | Done on `monorepo` branch | Don't merge; `main` untouched |
| macOS CI minutes run out | Releases blocked | O4 | Build locally with `just build-ios`, publish with `gh` as today |

---

## 9. Open questions for the user

| # | Question | Recommendation |
|---|---|---|
| O1 | Desktop starts in the monorepo (`apps/desktop`) or in `shiori-desktop-src` first? | Monorepo, if the migration happens before desktop M0 |
| O2 | When to migrate? | Right after media batch 3, before desktop M0 |
| O3 | Strip social code from the public Android source? | Yes, via a `feature-social` module |
| O4 | iOS CI runner | Self-hosted on the user's Mac, cloud fallback |
| O5 | Keep publishing Friends assets (`Shiori-Friends.ipa`, `Shiori-Friends-arm64.apk`) in the public release repos? | Yes for now (the installed Friends apps update from there); the website never links them. Revisit if social goes public. |
| O6 | Keep iOS and Android build numbers equal forever? | Equal while it's free; allow them to drift if one platform needs a hotfix |
| O7 | Rust on mobile at all? | Yes, but only after UniFFI step 1 proves byte-identical backups in one release |
