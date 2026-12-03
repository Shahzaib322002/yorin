<script lang="ts">
  import Seo from '$lib/components/Seo.svelte';
</script>

<Seo
  title="Privacy"
  path="/privacy"
  description="Yorin's apps for iPhone, Android, Mac, Windows and Linux have no analytics, and the website has no tracking or cookies. Your library stays on your device unless you turn on an optional Yorin account."
/>

<div class="container page">
  <header class="head">
    <p class="eyebrow">Privacy</p>
    <h1>Your nights are your own.</h1>
    <p class="lede">
      The short version: no analytics, no ads. Your library stays on your device, unless you choose to sign in
      to an optional Yorin account to sync it.
    </p>
    <p class="updated">Last updated 3 December 2026</p>
  </header>

  <div class="prose">
    <h2>This website</h2>
    <ul>
      <li>
        <strong>No analytics, no cookies, no trackers.</strong> The site does not count visitors or follow you around.
      </li>
      <li>
        <strong>No third-party requests.</strong> Fonts, images and scripts are served from yorin.app itself.
      </li>
      <li>
        <strong>One thing is stored in your browser:</strong> if you use the light/dark button, your choice is saved
        in this browser’s local storage so the site remembers it. It never leaves your device.
      </li>
      <li>
        <strong>Hosting.</strong> The site is served by Cloudflare. Like any web host, Cloudflare processes technical
        request data (such as your IP address) to deliver the page and protect it from abuse. We don’t use it to
        identify you.
      </li>
      <li>
        <strong>Downloads.</strong> Download buttons link to GitHub releases, so GitHub’s privacy policy applies
        once you follow them.
      </li>
    </ul>

    <h2>The Yorin apps</h2>
    <h3>What stays on your device</h3>
    <p>
      Your library, categories, reading and watching history, progress, settings, downloads and backups are
      stored locally in the app. Without an account, no Yorin server receives them.
    </p>
    <p>
      <strong>No analytics.</strong> The iPhone, Android and desktop apps contain no ads, analytics, telemetry or
      crash reporting. Nobody counts your installs or watches how you use the app.
    </p>
    <h3>Yorin account (optional)</h3>
    <p>
      You can use every app without an account; it stays off until you turn it on. If you sign in with Google
      or Discord (or approve a new device from your phone with a QR code), Yorin stores:
    </p>
    <ul>
      <li>
        <strong>Your account:</strong> the email address and name your Google or Discord account shares, a profile
        picture link, and a friend code.
      </li>
      <li>
        <strong>Your library, to sync it:</strong> titles, covers, sources, categories, and what you've read or
        watched with your position, so your other devices can pick up where you left off.
      </li>
      <li><strong>Your devices:</strong> each device's name, type, app version and when it last synced.</li>
      <li>
        <strong>Friends, if you use them:</strong> who you're friends with, the recommendations you send and receive,
        and, only if you turn on sharing, a feed of what you added or finished.
      </li>
    </ul>
    <p>
      Yorin never stores your tracker logins, add-on links, source settings, downloads or app settings: they
      stay on your device. The data is kept in the EU (Frankfurt) by Supabase, which runs our database and
      sign-in. Google or Discord only confirm who you are; they don't receive your library.
    </p>
    <p>
      You can download everything Yorin stores about you, or delete your account, at any time in the app's
      account settings. Deleting removes your data from our database right away; backups roll over within 30
      days. Deleted items you removed from your library are forgotten after 90 days.
    </p>
    <h3>Sync and backups</h3>
    <p>
      Backups are files you create and keep. Sync on iPhone writes to a folder you choose; only you and the
      storage provider you picked (for example iCloud Drive) can see it.
    </p>
    <h3>Services you turn on</h3>
    <ul>
      <li>
        <strong>Trackers are opt-in.</strong> If you sign in to AniList, MyAnimeList, Kitsu, Trakt or Simkl, Yorin
        sends them your progress for the titles you track, directly from your device. Their own privacy policies
        apply. Sign-in tokens are stored on your device.
      </li>
      <li>
        <strong>Sources and add-ons</strong> are third-party services you add yourself. When you browse, read or
        watch, your device talks to them directly, and they see what any website would see.
      </li>
      <li>
        <strong>Discover and subtitles</strong> ask public services (such as AniList, Trakt, Stremio add-ons and
        OpenSubtitles) for listings and subtitle files.
      </li>
      <li>
        <strong>Updates.</strong> The apps check GitHub for new releases. GitHub sees that request like any other
        download.
      </li>
    </ul>

    <h2>Questions</h2>
    <p>
      Yorin is made by the Yorin contributors. If something here is unclear, ask on
      <a href="https://discord.gg/T8rUAeHfu2" rel="noopener">Discord</a> or through
      <a href="https://github.com/yorinapp" rel="noopener">GitHub</a>, or email
      <a href="mailto:contact@yorin.app">contact@yorin.app</a>.
    </p>
  </div>
</div>

<style>
  .page {
    padding-top: clamp(32px, 6vw, 72px);
  }
  .head {
    display: grid;
    gap: var(--space-4);
    max-width: 720px;
    margin-bottom: var(--space-6);
  }
  h1 {
    font-size: clamp(38px, 5.6vw, 60px);
    letter-spacing: -0.035em;
  }
  .updated {
    font-size: 14px;
    color: var(--color-text-3);
  }
</style>
