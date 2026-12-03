# Security policy

## Reporting a vulnerability

Report security problems **privately** through GitHub: open the repository's **Security** tab and choose
**Report a vulnerability** (a private security advisory). Please don't open a public issue, pull request or
discussion for a security problem.

Include what you found, which app and version (iOS, Android, desktop, website or backend), how to reproduce it, and
what an attacker could do with it. You'll get a reply within a week. Please give us a reasonable time to ship a fix
before you disclose it.

## Scope

- The iOS, Android and desktop apps in `apps/`, and the website in `apps/web`.
- The backend code in `backend/` (migrations, row-level security, edge functions).
- The build and release workflows in `.github/workflows`.

Out of scope: third-party extension repositories and the sites they read (report those to their owners), and
vulnerabilities in upstream projects such as Mihon, Tauri or mpv unless Yorin's use of them makes things worse
(report the rest upstream).

Never test against other people's accounts or data, and never run load or denial-of-service tests against the
project's backend.

## Supported versions

Only the latest release of each app gets security fixes.
