# Self-hosted runners for desktop releases (fallback)

Releases now build on GitHub-hosted runners in the public `yorinapp/yorin` (`.github/workflows/release-*.yml`,
`docs/RELEASING.md` section 0); the public repo never uses these machines. The self-hosted workflows below stay
working in `yorinapp/yorin-private` as the fallback.

Fallback desktop releases build on your own Mac (`yorin-mac`) and Windows PC (`yorin-win`) instead of GitHub's paid runners:
faster (warm caches) and free. The machine must be on and awake while a release builds.

## Mac (about 5 minutes)

1. Open **Terminal** (not an editor's built-in terminal) and go to the repo:
   `cd` into your clone of the monorepo
2. Run: `zsh apps/desktop/scripts/mac-runner-setup.sh`
3. When it asks for the token: on github.com open **yorinapp/yorin-private › Settings › Actions › Runners › New
   self-hosted runner › macOS**. In the "Configure" box, copy only the value after `--token` and paste it (it stays hidden).
4. Wait for "Done". On the Runners page the Mac shows **Idle** with the label `yorin-mac`.

## Windows (about 30–45 minutes, mostly waiting)

1. Get the script onto the PC: on github.com open `apps/desktop/scripts/windows-runner-setup.ps1`, click **Raw**,
   save it (e.g. to Downloads).
2. Start **PowerShell as Administrator** (Start menu › PowerShell › Run as administrator) and go to that folder:
   `cd $HOME\Downloads`
3. Run: `Set-ExecutionPolicy -Scope Process Bypass; .\windows-runner-setup.ps1`
4. It installs Visual Studio Build Tools (C++), Rust, Node, Git and 7-Zip. If Windows asks to restart, restart and
   run the same command again (it skips what's already installed).
5. When it asks for the token: **yorinapp/yorin-private › Settings › Actions › Runners › New self-hosted runner ›
   Windows**,
   copy only the value after `--token`, paste it.
6. Wait for "Done". The PC shows **Idle** with the label `yorin-win`.

## After both show Idle

Tell Claude; the release and CI workflows then switch their macOS jobs to `[self-hosted, yorin-mac]` and the Windows
job to `[self-hosted, yorin-win]`. Linux stays paused until the first full release.

## Fork pull requests never reach these machines

Once the repo takes outside contributions, code from a fork must never run on `yorin-mac` or `yorin-win`:

- Jobs on `[self-hosted, …]` run only on `push` of a tag or `workflow_dispatch`, never on `pull_request` or
  `pull_request_target`, and carry `if: github.repository == 'yorinapp/yorin-private'` (so forks that copy the workflows
  skip them).
- Pull requests are checked by `.github/workflows/pr-checks.yml` on GitHub-hosted runners only, with a read-only
  token and no secrets.
- Repo settings (user-set): Settings › Actions › General › "Require approval for all external contributors" (fork
  pull request workflows); and if the runners join a runner group, leave "Allow public repositories" off.
- Never add a self-hosted label to a job a pull request can trigger.

## Removing a runner

- Mac: `cd ~/actions-runner-yorin && ./svc.sh uninstall && ./config.sh remove`
- Windows (admin PowerShell): `cd C:\actions-runner-yorin; .\config.cmd remove`
- Then delete it on the Runners page if it is still listed.

## If the Mac runner shows Offline

macOS sometimes doesn't start the service on its own (the Mac's name contains an apostrophe). Start it with:
`launchctl kickstart -k "gui/$(id -u)/$(basename ~/Library/LaunchAgents/actions.runner.*-yorin*.plist .plist)"`
