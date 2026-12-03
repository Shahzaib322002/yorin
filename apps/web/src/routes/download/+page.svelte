<script lang="ts">
  import CopyField from '$lib/components/CopyField.svelte';
  import Icon from '$lib/components/Icon.svelte';
  import PhoneFrame from '$lib/components/PhoneFrame.svelte';
  import Seo from '$lib/components/Seo.svelte';
  import Shot, { type ShotName } from '$lib/components/Shot.svelte';
  import WindowFrame from '$lib/components/WindowFrame.svelte';
  import shotManifest from '$lib/shots.json';
  import { formatDate, formatSize, hasLinux, versionLabel } from '$lib/releases.ts';
  import {
    links,
    obtainiumAdd,
    obtainiumFilter,
    obtainiumFilterTv,
    platformLabels,
    sideStoreAddSource,
    sideStoreInstall,
  } from '$lib/site.ts';

  let { data } = $props();

  // Progressive enhancement: point out the visitor's own platform. The page is complete without it.
  let detected = $state<'ios' | 'android' | 'desktop' | null>(null);
  $effect(() => {
    const ua = navigator.userAgent;
    const iPadOS = /Macintosh/.test(ua) && navigator.maxTouchPoints > 1;
    detected = /iPhone|iPad|iPod/.test(ua) || iPadOS ? 'ios' : /Android/.test(ua) ? 'android' : 'desktop';
  });

  let desktopOs = $state<'mac' | 'windows' | 'linux' | null>(null);
  $effect(() => {
    const ua = navigator.userAgent;
    desktopOs = /Windows/.test(ua)
      ? 'windows'
      : /Macintosh|Mac OS X/.test(ua)
        ? 'mac'
        : /Linux|X11/.test(ua)
          ? 'linux'
          : null;
  });

  const desktopButtons = $derived.by(() => {
    const d = data.desktop;
    const all = [
      { label: 'Mac (Apple silicon)', a: d?.macArm, os: 'mac' as const },
      { label: 'Mac (Intel)', a: d?.macIntel, os: 'mac' as const },
      { label: 'Windows', a: d?.windows, os: 'windows' as const },
      { label: 'Linux AppImage', a: d?.appImage, os: 'linux' as const },
      { label: 'Linux .deb', a: d?.deb, os: 'linux' as const },
      { label: 'Linux .rpm', a: d?.rpm, os: 'linux' as const },
    ]
      .filter((x) => x.a)
      .map((x) => ({ label: x.label, href: x.a!.url, size: x.a!.size, os: x.os }));
    // The visitor's own system first; the first of those is the primary button.
    const mine = all.filter((b) => b.os === desktopOs);
    const rest = all.filter((b) => b.os !== desktopOs);
    return [...mine, ...rest].map((b, i) => ({ ...b, primary: i === 0 }));
  });

  const desktopSub = $derived(
    [
      data.desktop ? `Version ${data.desktop.version}` : 'Latest release',
      data.desktop?.date ? formatDate(data.desktop.date) : null,
      'macOS 12+, Windows 10/11, Linux',
    ]
      .filter(Boolean)
      .join(' · '),
  );

  // Linux packages come from a separate CI job; when the newest release has none, say so instead of hiding Linux.
  const linuxReady = $derived(hasLinux(data.desktop));

  // Phone or TV: the two Android APKs. Without build-time data, the release page has both files.
  const androidChoices = $derived([
    {
      id: 'phone',
      icon: 'phone' as const,
      name: 'Phone or tablet',
      detail: '64-bit · arm64',
      asset: data.android?.asset ?? null,
    },
    {
      id: 'tv',
      icon: 'tv' as const,
      name: 'TV or TV box',
      detail: '32-bit · armeabi-v7a',
      asset: data.android?.tvAsset ?? null,
    },
  ]);

  const platformLabel = { ios: 'iPhone', android: 'Android', desktop: 'Desktop' } as const;
  const platforms = ['ios', 'android', 'desktop'] as const;

  // iPhone screenshots appear once `pnpm shots` has built them (README: "iPhone screenshots").
  const iosShots = (['ios-library', 'ios-reader'] as const).filter(
    (n): n is ShotName & typeof n => n in shotManifest,
  );
  const androidShots: ShotName[] = ['android-manga', 'android-reader-paged'];
</script>

<Seo
  title="Download"
  path="/download"
  description="Download Yorin for iPhone (SideStore), Android phones and TVs (APK, Obtainium), Mac, Windows and Linux. Free, no account needed."
/>

<div class="container page">
  <header class="head">
    <p class="eyebrow">Download</p>
    <h1>Get Yorin</h1>
    <p class="lede">Free, with no account. Pick your device; the app keeps itself up to date after that.</p>
    <nav class="jump" aria-label="Platforms">
      {#each platforms as p (p)}
        <a href="#{p}" class="chip" class:here={detected === p}>
          {platformLabel[p]}{#if detected === p}<span class="you">Your device</span>{/if}
        </a>
      {/each}
    </nav>
  </header>

  <aside id="reinstall" class="card reinstall" aria-labelledby="reinstall-h">
    <span class="ri-icon"><Icon name="refresh" size={20} /></span>
    <div class="ri-body">
      <h2 id="reinstall-h">Had Yorin or Shiori before? Reinstall once.</h2>
      <p>
        In December 2026 the apps moved to new app IDs (<code>app.yorin.ios</code> on iPhone,
        <code>app.yorin</code> on Android). The new version installs as a separate app instead of updating the old
        one, so this one time you install it fresh. After that, updates work as before.
      </p>
      <ul>
        <li>
          <Icon name="cloud" size={16} />
          <span>
            <strong>Signed in to a Yorin account?</strong> Sign in again in the new app and your library and progress
            sync back.
          </span>
        </li>
        <li>
          <Icon name="archive" size={16} />
          <span>
            <strong>Not signed in?</strong> Create a backup in the old app first, then restore it in the new one.
          </span>
        </li>
      </ul>
      <p class="ri-after">When everything is there, delete the old app.</p>
    </div>
  </aside>

  <!-- iPhone -->
  <section id="ios" class="card platform" class:here={detected === 'ios'}>
    <div class="main">
      <div class="title">
        <span class="pf-icon"><Icon name="phone" size={22} /></span>
        <div>
          <h2>iPhone</h2>
          <p class="sub">
            {#if data.ios}Version {versionLabel(data.ios)} · {formatDate(data.ios.date)}{:else}Latest release{/if}
            · iOS 17 or later
          </p>
        </div>
      </div>
      <p>
        Yorin installs with <a href={links.sideStore} rel="noopener">SideStore</a>, which signs apps with your
        own Apple ID. Once it is set up, installing Yorin is one tap on your iPhone.
      </p>
      <div class="actions">
        <a class="btn btn-primary" href={sideStoreInstall}>
          <Icon name="download" size={19} /> Install with SideStore
        </a>
        <a class="btn btn-ghost" href={sideStoreAddSource}>
          <Icon name="plus" size={18} /> Add to SideStore
        </a>
        <a class="btn btn-ghost" href={data.ios?.asset.url ?? links.iosIpa}>
          Download IPA{#if data.ios}&nbsp;<span class="size">
              {formatSize(data.ios.asset.size)}
            </span>{/if}
        </a>
      </div>
      <div class="source">
        <p class="label">
          <em>Add to SideStore</em> adds the Yorin source, so updates also show up in SideStore. To add it by hand,
          use this URL:
        </p>
        <CopyField value={links.iosSource} label="SideStore source URL" />
      </div>
      {#if iosShots.length}
        <div class="shots">
          {#each iosShots as n (n)}<PhoneFrame><Shot name={n} sizes="160px" /></PhoneFrame>{/each}
        </div>
      {/if}
    </div>
    <ol class="steps">
      <li>
        <strong>Set up SideStore</strong>
        <span>
          Follow the <a href={links.sideStoreDocs} rel="noopener">SideStore guide</a> once, on a computer and your
          iPhone.
        </span>
      </li>
      <li>
        <strong>Install Yorin</strong>
        <span>On your iPhone, tap <em>Install with SideStore</em> above, or open the IPA in SideStore.</span>
      </li>
      <li>
        <strong>Stay current</strong>
        <span>Yorin checks for updates itself (Settings › About) and installs them through SideStore.</span>
      </li>
      <li class="note">
        <Icon name="info" size={16} />
        <span>
          With a free Apple ID, SideStore re-signs apps every 7 days. Keep SideStore refreshed and Yorin keeps
          working.
        </span>
      </li>
    </ol>
  </section>

  <!-- Android -->
  <section id="android" class="card platform" class:here={detected === 'android'}>
    <div class="main">
      <div class="title">
        <span class="pf-icon"><Icon name="phone" size={22} /></span>
        <div>
          <h2>Android</h2>
          <p class="sub">
            {#if data.android}Version {versionLabel(data.android)} · {formatDate(
                data.android.date,
              )}{:else}Latest release{/if}
            · Android 8.0 or later
          </p>
        </div>
      </div>
      <p>
        One APK from GitHub, for phones, tablets and TVs. Pick the one for your device; after installing,
        Yorin updates itself from inside the app.
      </p>
      <ul class="apk-choice" aria-label="Choose your APK">
        {#each androidChoices as c, i (c.id)}
          <li>
            <a
              class="apk"
              class:primary={i === 0}
              href={c.asset?.url ?? links.androidLatest}
              rel={c.asset ? undefined : 'noopener'}
            >
              <span class="apk-icon"><Icon name={c.icon} size={22} /></span>
              <span class="apk-text">
                <strong>{c.name}</strong>
                <span>{c.detail}</span>
              </span>
              <span class="apk-dl">
                <Icon name={c.asset ? 'download' : 'external'} size={18} />
                {#if c.asset}<span class="size">{formatSize(c.asset.size)}</span>{/if}
              </span>
              <span class="visually-hidden">
                {c.asset ? `, download ${c.asset.name}` : ', open the latest release on GitHub'}
              </span>
            </a>
          </li>
        {/each}
      </ul>
      <p class="hint">
        Not sure? Phones from the last few years are 64-bit. Most Android TVs and TV boxes need the 32-bit TV
        APK, which also runs on older phones.
      </p>
      <div class="source">
        <p class="label">
          Prefer <a href={links.obtainium} rel="noopener">Obtainium</a>? It installs and updates Yorin from
          GitHub.
        </p>
        <div class="actions">
          <a class="btn btn-ghost btn-sm" href={obtainiumAdd}>
            <Icon name="plus" size={16} /> Add to Obtainium
          </a>
          <a class="btn btn-ghost btn-sm" href={links.androidLatest} rel="noopener">
            Release on GitHub <Icon name="external" size={15} />
          </a>
        </div>
        <p class="label">Then set the APK filter so it picks the right file, for a phone or for a TV:</p>
        <CopyField value={obtainiumFilter} label="Obtainium APK filter for phones" />
        <CopyField value={obtainiumFilterTv} label="Obtainium APK filter for TVs" />
      </div>
      <div class="shots">
        {#each androidShots as n (n)}<PhoneFrame><Shot name={n} sizes="160px" /></PhoneFrame>{/each}
      </div>
    </div>
    <ol class="steps">
      <li>
        <strong>Download the APK</strong>
        <span>
          <code>Yorin-arm64.apk</code> for phones, <code>Yorin-armeabi-v7a.apk</code> for TVs. Releases up to
          0.22.5 call them <code>Shiori-…</code>; never take a file with <em>Friends</em> in its name.
        </span>
      </li>
      <li>
        <strong>Open it</strong>
        <span>If Android asks, allow your browser or file manager to install apps.</span>
      </li>
      <li>
        <strong>Install</strong>
        <span>
          Play Protect may warn about an app from outside Google Play; you can choose to install anyway.
        </span>
      </li>
      <li class="note">
        <Icon name="tv" size={16} />
        <span>
          On a TV, the easiest way in is a downloader app or a USB stick; then open the APK with a file
          manager.
        </span>
      </li>
    </ol>
  </section>

  <!-- Desktop -->
  <section id="desktop" class="card platform" class:here={detected === 'desktop'}>
    <div class="main">
      <div class="title">
        <span class="pf-icon"><Icon name="monitor" size={22} /></span>
        <div>
          <h2>Mac, Windows &amp; Linux</h2>
          <p class="sub">{desktopSub}</p>
        </div>
      </div>
      <p>
        The same library, modes and trackers on a big screen, with keyboard shortcuts, a command palette, a
        mini player and sync with your phone. It updates itself.
      </p>
      <div class="actions">
        {#each desktopButtons as b (b.label)}
          <a class={b.primary ? 'btn btn-primary' : 'btn btn-ghost'} href={b.href}>
            <Icon name="download" size={19} />
            {b.label}{#if b.size}&nbsp;<span class="size">{formatSize(b.size)}</span>{/if}
          </a>
        {/each}
        <a class="btn btn-ghost" href={data.desktop?.url ?? links.desktopLatest} rel="noopener">
          All downloads <Icon name="external" size={16} />
        </a>
      </div>
      {#if data.desktop && !linuxReady}
        <p class="linux-soon" class:mine={desktopOs === 'linux'}>
          <Icon name="clock" size={16} />
          <span>
            <strong>Linux:</strong> the AppImage and .deb are coming with the next desktop release. Older
            builds are on the <a href={links.desktopReleases} rel="noopener">releases page</a>.
          </span>
        </p>
      {/if}
      <div class="desk-shot">
        <WindowFrame label="Yorin">
          <Shot name="desktop-manga" sizes="(max-width: 860px) 90vw, 460px" />
        </WindowFrame>
      </div>
    </div>
    <ol class="steps">
      <li>
        <strong>Mac</strong>
        <span>
          macOS 12 or later. Open the .dmg and drag Yorin to Applications. The app isn't signed by Apple yet,
          so macOS blocks the first launch: right-click Yorin › <em>Open</em> (macOS 14 and earlier), or open
          it once, then System Settings › Privacy &amp; Security › <em>Open Anyway</em> (macOS 15 and later).
        </span>
      </li>
      <li>
        <strong>Windows</strong>
        <span>
          Windows 10 or 11, 64-bit. Run the installer; it needs no admin rights. If SmartScreen warns, choose
          <em>More info › Run anyway</em>.
        </span>
      </li>
      <li>
        <strong>Linux</strong>
        <span>
          Make the AppImage executable and run it, or install the .deb. Video plays through GStreamer.
        </span>
      </li>
    </ol>
  </section>

  {#if data.whatsNew}
    <section class="card whats-new" aria-labelledby="new-h">
      <div class="wn-head">
        <h2 id="new-h">What’s new</h2>
        <p class="sub">
          {platformLabels[data.whatsNew.release.platform]}
          {versionLabel(data.whatsNew.release)} · {formatDate(data.whatsNew.release.date)}
        </p>
      </div>
      <div class="notes">
        <!-- eslint-disable-next-line svelte/no-at-html-tags -- escaped by renderMarkdown -->
        {@html data.whatsNew.html}
      </div>
      <a class="text-link" href="/changelog">Full changelog <Icon name="arrowRight" size={15} /></a>
    </section>
  {/if}

  <p class="fine">
    Every download comes from the project’s GitHub releases:
    <a href={links.iosReleases} rel="noopener">iOS</a> ·
    <a href={links.androidReleases} rel="noopener">Android</a> ·
    <a href={links.desktopReleases} rel="noopener">Desktop</a>. Yorin is not on the App Store or Google Play,
    and the apps come with no sources: you add your own.
  </p>
</div>

<style>
  .page {
    padding-top: clamp(32px, 6vw, 72px);
    display: grid;
    gap: var(--space-6);
  }
  .head {
    display: grid;
    gap: var(--space-4);
    margin-bottom: var(--space-5);
  }
  h1 {
    font-size: clamp(42px, 6vw, 68px);
    letter-spacing: -0.035em;
  }
  .lede {
    max-width: 560px;
  }
  .jump {
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-2);
    margin-top: var(--space-2);
  }
  .jump .chip {
    height: 36px;
    padding: 0 14px;
    transition: background-color var(--dur-base);
  }
  .jump .chip:hover {
    background: var(--color-fill-2);
  }
  .jump .here {
    border-color: color-mix(in srgb, var(--color-primary) 50%, transparent);
  }
  .you {
    font-size: 11px;
    font-weight: 600;
    letter-spacing: 0.06em;
    text-transform: uppercase;
    color: var(--color-accent-text);
  }

  .shots {
    display: flex;
    gap: var(--space-4);
    margin-top: var(--space-2);
  }
  .shots :global(.phone) {
    width: 150px;
  }
  .desk-shot {
    align-self: center;
  }
  .platform {
    display: grid;
    grid-template-columns: 1.15fr 1fr;
    gap: var(--space-8);
    padding: clamp(24px, 4vw, 44px);
    scroll-margin-top: calc(var(--header-h) + 16px);
    transition: border-color var(--dur-slow);
  }
  .platform.here {
    border-color: color-mix(in srgb, var(--color-primary) 40%, transparent);
  }
  .main {
    display: grid;
    gap: var(--space-5);
    align-content: start;
    min-width: 0;
  }
  .main > p {
    color: var(--color-text-2);
    max-width: 560px;
  }
  .main a:not(.btn),
  .steps a,
  .fine a {
    color: var(--color-accent-text);
  }
  .title {
    display: flex;
    align-items: center;
    gap: var(--space-4);
  }
  .pf-icon {
    display: grid;
    place-items: center;
    width: 48px;
    height: 48px;
    border-radius: 15px;
    background: var(--color-primary-soft);
    color: var(--color-accent-text);
    flex: none;
  }
  h2 {
    font-size: var(--text-title2);
  }
  .sub {
    font-size: 14px;
    color: var(--color-text-3);
    margin-top: 2px;
  }
  .actions {
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-3);
  }
  .size {
    font-weight: 500;
    opacity: 0.7;
  }
  .source {
    display: grid;
    gap: var(--space-2);
    max-width: 520px;
  }
  .label {
    font-size: 14px;
    color: var(--color-text-2);
  }
  .text-link {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    font-size: 14px;
    font-weight: 600;
    color: var(--color-accent-text);
  }
  .steps {
    list-style: none;
    counter-reset: step;
    display: grid;
    gap: var(--space-5);
    align-content: start;
    padding: var(--space-6);
    border-radius: var(--radius-lg);
    background: var(--color-fill);
  }
  .steps li {
    counter-increment: step;
    display: grid;
    grid-template-columns: 28px 1fr;
    column-gap: var(--space-3);
    row-gap: 2px;
  }
  .steps li::before {
    content: counter(step);
    grid-row: span 2;
    display: grid;
    place-items: center;
    width: 28px;
    height: 28px;
    border-radius: 50%;
    background: var(--color-primary-soft);
    color: var(--color-accent-text);
    font-size: 14px;
    font-weight: 700;
  }
  .steps span {
    font-size: 15px;
    color: var(--color-text-2);
  }
  .steps .note {
    counter-increment: none;
    display: flex;
    gap: var(--space-2);
    padding-top: var(--space-4);
    border-top: 1px solid var(--color-separator);
    color: var(--color-text-3);
  }
  .steps .note::before {
    display: none;
  }
  .steps .note span {
    font-size: 14px;
    color: var(--color-text-3);
  }
  .steps .note :global(svg) {
    margin-top: 3px;
  }

  /* Reinstall once */
  .reinstall {
    display: flex;
    gap: var(--space-5);
    padding: clamp(20px, 3vw, 32px);
    border-color: color-mix(in srgb, var(--color-primary) 35%, transparent);
    background:
      radial-gradient(80% 120% at 0% 0%, var(--color-primary-soft), transparent 70%), var(--color-card);
    scroll-margin-top: calc(var(--header-h) + 16px);
  }
  .ri-icon {
    display: grid;
    place-items: center;
    flex: none;
    width: 44px;
    height: 44px;
    border-radius: 14px;
    background: var(--color-primary-soft);
    color: var(--color-accent-text);
  }
  .ri-body {
    display: grid;
    gap: var(--space-3);
    min-width: 0;
  }
  .ri-body h2 {
    font-size: var(--text-title3);
  }
  .ri-body p,
  .ri-body li {
    color: var(--color-text-2);
    max-width: 760px;
  }
  .ri-body ul {
    list-style: none;
    display: grid;
    gap: var(--space-2);
  }
  .ri-body li {
    display: flex;
    gap: var(--space-2);
  }
  .ri-body li :global(svg) {
    margin-top: 4px;
    color: var(--color-accent-text);
  }
  .ri-body strong {
    color: var(--color-text);
    font-weight: 600;
  }
  .ri-after {
    font-size: 14px;
  }

  /* Android: phone or TV */
  .apk-choice {
    list-style: none;
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: var(--space-3);
    max-width: 620px;
  }
  .apk {
    display: flex;
    align-items: center;
    gap: var(--space-3);
    height: 100%;
    padding: var(--space-4);
    border-radius: var(--radius-lg);
    border: 1px solid var(--color-hairline);
    background: var(--color-fill);
    color: var(--color-text);
    transition:
      background-color var(--dur-base),
      border-color var(--dur-base);
  }
  .main a.apk {
    color: var(--color-text);
  }
  .apk:hover {
    background: var(--color-fill-2);
    border-color: color-mix(in srgb, var(--color-primary) 45%, transparent);
  }
  .apk.primary {
    border-color: color-mix(in srgb, var(--color-primary) 35%, transparent);
  }
  .apk-icon {
    display: grid;
    place-items: center;
    flex: none;
    width: 40px;
    height: 40px;
    border-radius: 12px;
    background: var(--color-primary-soft);
    color: var(--color-accent-text);
  }
  .apk-text {
    display: grid;
    gap: 2px;
    min-width: 0;
  }
  .apk-text strong {
    font-weight: 600;
    line-height: 1.25;
  }
  .apk-text span {
    font-size: 13px;
    color: var(--color-text-3);
  }
  .apk-dl {
    margin-left: auto;
    display: grid;
    justify-items: center;
    gap: 2px;
    flex: none;
    color: var(--color-accent-text);
  }
  .apk-dl .size {
    font-size: 12px;
    color: var(--color-text-3);
  }
  .main > p.hint {
    font-size: 14px;
    color: var(--color-text-3);
  }
  .linux-soon {
    display: flex;
    gap: var(--space-2);
    max-width: 560px;
    padding: var(--space-3) var(--space-4);
    border-radius: var(--radius-md);
    background: var(--color-fill);
    font-size: 14px;
    color: var(--color-text-2);
  }
  .linux-soon.mine {
    box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--color-primary) 45%, transparent);
  }
  .linux-soon :global(svg) {
    margin-top: 3px;
    color: var(--color-text-3);
  }
  .linux-soon strong {
    color: var(--color-text);
    font-weight: 600;
  }

  .whats-new {
    padding: clamp(24px, 4vw, 44px);
    display: grid;
    gap: var(--space-4);
  }
  .wn-head h2 {
    font-size: var(--text-title3);
  }
  .notes {
    color: var(--color-text-2);
    max-width: 760px;
  }
  .notes :global(h3),
  .notes :global(h4) {
    color: var(--color-text);
    font-size: var(--text-headline);
    margin: var(--space-3) 0 var(--space-2);
  }
  .notes :global(ul) {
    padding-left: 1.2em;
    display: grid;
    gap: var(--space-2);
  }
  .notes :global(p) {
    margin-bottom: var(--space-3);
  }
  .notes :global(strong) {
    color: var(--color-text);
    font-weight: 600;
  }
  .fine {
    font-size: 14px;
    color: var(--color-text-3);
    margin-top: var(--space-4);
  }

  @media (max-width: 860px) {
    .platform {
      grid-template-columns: 1fr;
      gap: var(--space-6);
    }
  }
  @media (max-width: 520px) {
    .actions .btn {
      flex: 1 1 100%;
    }
    .apk-choice {
      grid-template-columns: 1fr;
    }
    .reinstall {
      flex-direction: column;
      gap: var(--space-3);
    }
    .steps {
      padding: var(--space-5);
    }
  }
</style>
