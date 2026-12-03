<script lang="ts">
  import CrescentO from '$lib/brand/CrescentO.svelte';
  import Icon, { type IconName } from '$lib/components/Icon.svelte';
  import PhoneFrame from '$lib/components/PhoneFrame.svelte';
  import Seo from '$lib/components/Seo.svelte';
  import Shot, { type ShotName } from '$lib/components/Shot.svelte';
  import WindowFrame from '$lib/components/WindowFrame.svelte';
  import { links, site } from '$lib/site.ts';

  let { data } = $props();

  const modes: {
    id: 'manga' | 'anime' | 'movies';
    name: string;
    jp: string;
    icon: IconName;
    lead: string;
    points: string[];
    shot: ShotName;
    frame: 'phone' | 'window';
  }[] = [
    {
      id: 'manga',
      name: 'Manga',
      jp: '漫画',
      icon: 'book',
      lead: 'A reader that gets out of the way, for the sources you choose to add.',
      points: [
        'Paged, webtoon and long-strip reading',
        'New chapters gathered for you',
        'Downloads for offline',
      ],
      shot: 'android-reader-strip',
      frame: 'phone',
    },
    {
      id: 'anime',
      name: 'Anime',
      jp: 'アニメ',
      icon: 'play',
      lead: 'Episodes, the airing schedule and a player made for watching at night.',
      points: [
        'Discover: trending, this season, airing today',
        'Airing times with reminders',
        'Subtitles styled your way',
      ],
      shot: 'desktop-anime',
      frame: 'window',
    },
    {
      id: 'movies',
      name: 'Movies & TV',
      jp: '映画・ドラマ',
      icon: 'film',
      lead: 'Films and series through Stremio add-ons, with seasons, episodes and one Play button.',
      points: ['Popular, top rated and new', 'Trakt picks made for you', 'Tracked with Trakt or Simkl'],
      shot: 'android-movie',
      frame: 'phone',
    },
  ];

  const trackers = ['AniList', 'MyAnimeList', 'Kitsu', 'Trakt', 'Simkl'];

  const accountPoints: { icon: IconName; title: string; text: string }[] = [
    {
      icon: 'cloud',
      title: 'Backup and sync',
      text: 'Your library and progress, backed up and in step on your phone, TV and computer.',
    },
    {
      icon: 'qr',
      title: 'Sign in with your phone',
      text: 'A new device shows a QR code; approve it in Yorin on your phone. No password to type on a TV.',
    },
    {
      icon: 'users',
      title: 'Friends',
      text: 'Add friends with a code, send each other recommendations, and see their activity if they share it.',
    },
    {
      icon: 'lock',
      title: 'Optional and private',
      text: 'Sign in with Google or Discord, or never. Export or delete everything at any time.',
    },
  ];

  // Stable public JSON-LD for search engines; no user data.
  const jsonLd = JSON.stringify({
    '@context': 'https://schema.org',
    '@type': 'SoftwareApplication',
    name: site.name,
    alternateName: site.kana,
    description: site.description,
    url: site.origin,
    applicationCategory: 'MultimediaApplication',
    operatingSystem: 'iOS 17+, Android 8.0+, Android TV, macOS 12+, Windows 10, Windows 11, Linux',
    offers: { '@type': 'Offer', price: '0', priceCurrency: 'USD' },
    license: 'https://www.apache.org/licenses/LICENSE-2.0',
    image: `${site.origin}/og.png`,
  }).replace(/</g, '\\u003c');

  const faqs: { q: string; a: string; link?: { href: string; label: string } }[] = [
    {
      q: 'Is Yorin free?',
      a: 'Yes. No price, no ads, no subscription and no account to create. Yorin is open source under the Apache 2.0 licence.',
    },
    {
      q: 'Does Yorin come with manga, anime or movies?',
      a: 'No. Yorin hosts and ships no content. You add sources and Stremio add-ons yourself; they are run by third parties, and Yorin is only the app you read and watch them in.',
    },
    {
      q: 'Where do I find sources?',
      a: 'Sources come from extension repositories that their communities maintain. A community page collects the repository URLs that work with Yorin’s formats (manga, anime, Aidoku source lists and Android APK repos): copy one and paste it into Yorin’s repository settings.',
      link: { href: links.sourcesHub, label: 'Repository list' },
    },
    {
      q: 'Why isn’t it on the App Store or Google Play?',
      a: 'Yorin is distributed outside the stores. On iPhone you install it with SideStore; on Android and Android TV you install the APK from GitHub (or let Obtainium do it); on Mac, Windows and Linux you run the installer. The download page walks you through each.',
    },
    {
      q: 'How do updates work?',
      a: 'The apps check GitHub for new releases themselves. On iPhone the update installs through SideStore; on Android the app downloads the new APK for you; the desktop app updates itself in place.',
    },
    {
      q: 'Do I need an account?',
      a: 'No. Your library lives on your device. A Yorin account (Google or Discord sign-in) is optional: it backs up your library and syncs it between your devices, and adds friends. Signing in to AniList, MyAnimeList, Kitsu, Trakt or Simkl is optional too, and only needed for tracking.',
    },
    {
      q: 'Can I bring my library from another app?',
      a: 'Yes. Yorin restores Mihon and Aniyomi backups, and its own backups move between iPhone and Android.',
    },
    {
      q: 'Is there a desktop app?',
      a: 'Yes: Yorin for Mac (macOS 12 or later), Windows 10 and 11, and Linux, with the same library, modes and trackers. It updates itself. Get it on the download page.',
    },
    {
      q: 'Does it work on Android TV?',
      a: 'Yes. Install the TV APK (armeabi-v7a), which is what most TVs and TV boxes need; Android 8.0 or later. With a Yorin account you can sign in on the TV by scanning a QR code with your phone.',
    },
    {
      q: 'I had Yorin (or Shiori) before. Why do I need to reinstall?',
      a: 'In December 2026 the apps moved to new app IDs, so the new version installs next to the old one instead of updating it. Sign in to your Yorin account in the new app, or restore a backup from the old one, then delete the old app. It only happens once.',
    },
  ];
</script>

<Seo
  path="/"
  description="Yorin is one calm, free app for manga, anime, movies and TV, with tracking, recommendations and optional sync. On iPhone, Android, Android TV, Mac, Windows and Linux. Open source."
/>

<svelte:head>
  <!-- eslint-disable-next-line svelte/no-at-html-tags -- static JSON built above, `<` escaped -->
  {@html `<script type="application/ld+json">${jsonLd}</script>`}
</svelte:head>

<!-- Hero -->
<section class="hero">
  <div class="container hero-grid">
    <div class="hero-copy">
      <p class="eyebrow">
        <span class="jp" lang="ja">{site.kana}</span><span class="dot"></span>{site.pronunciation}
      </p>
      <h1>Your nights,<br />in one ring.</h1>
      <p class="lede">
        One calm app for manga, anime, movies and TV, with your trackers and recommendations built in. On
        iPhone, Android, Android TV, Mac, Windows and Linux.
      </p>
      <div class="ctas">
        <a class="btn btn-primary" href="/download"><Icon name="download" size={19} /> Download Yorin</a>
        <a class="btn btn-ghost" href="#modes">See what’s inside</a>
      </div>
      <p class="meta">
        Free · Open source · No account needed{#if data.version}&nbsp;· v{data.version}{/if}
      </p>
    </div>
    <div class="hero-visual">
      <div class="hv-window">
        <WindowFrame label="Yorin">
          <Shot name="desktop-home" sizes="(max-width: 960px) 85vw, 600px" eager />
        </WindowFrame>
      </div>
      <div class="hv-phone">
        <PhoneFrame>
          <Shot name="android-library-manga" sizes="(max-width: 960px) 30vw, 180px" eager />
        </PhoneFrame>
      </div>
    </div>
  </div>
</section>

<!-- Modes -->
<section class="section" id="modes">
  <div class="container">
    <div class="section-head" data-reveal>
      <p class="eyebrow">Three modes</p>
      <h2>Everything you read and watch, one library.</h2>
      <p>
        Switch between Manga, Anime and Movies &amp; TV. Each mode has its own colour and its own tools, and
        they all share your library, history and trackers.
      </p>
    </div>
    <div class="modes">
      {#each modes as m, i (m.id)}
        <article
          class="card mode"
          style:--c="var(--mode-{m.id})"
          data-reveal
          style:--reveal-delay="{i * 90}ms"
        >
          <div class="visual" class:wide={m.frame === 'window'}>
            {#if m.frame === 'phone'}
              <PhoneFrame peek><Shot name={m.shot} sizes="220px" /></PhoneFrame>
            {:else}
              <div class="strip"><Shot name={m.shot} sizes="(max-width: 960px) 90vw, 330px" /></div>
            {/if}
          </div>
          <div class="mode-body">
            <div class="mode-title">
              <span class="badge"><Icon name={m.icon} size={18} /></span>
              <h3>{m.name}</h3>
              <span class="jp mode-jp" lang="ja">{m.jp}</span>
            </div>
            <p>{m.lead}</p>
            <ul>
              {#each m.points as pt (pt)}
                <li><Icon name="check" size={16} stroke={2.2} />{pt}</li>
              {/each}
            </ul>
          </div>
        </article>
      {/each}
    </div>
  </div>
</section>

<!-- Features -->
<section class="section features" id="features">
  <div class="container">
    <div class="section-head" data-reveal>
      <p class="eyebrow">Built in</p>
      <h2>The parts around the watching, done properly.</h2>
    </div>
    <div class="bento">
      <article class="card tile t-track" data-reveal>
        <span class="tile-icon"><Icon name="listCheck" /></span>
        <h3>Tracking that keeps up</h3>
        <p>
          Finish a chapter or an episode and your lists update, with Undo. AniList, MyAnimeList and Kitsu for
          manga and anime; Trakt and Simkl for movies and TV.
        </p>
        <ul class="chips" aria-label="Supported trackers">
          {#each trackers as t (t)}<li class="chip">{t}</li>{/each}
        </ul>
        <div class="tile-shot"><Shot name="android-tracking" sizes="(max-width: 960px) 80vw, 380px" /></div>
      </article>

      <article class="card tile t-discover" data-reveal style:--reveal-delay="80ms">
        <span class="tile-icon"><Icon name="compass" /></span>
        <h3>Discover &amp; recommendations</h3>
        <p>
          Trending, this season, airing today and “Because you watched”, with Trakt picks for films and shows.
        </p>
        <div class="tile-shot wide-shot">
          <Shot name="desktop-continue" sizes="(max-width: 960px) 90vw, 500px" />
        </div>
      </article>

      <article class="card tile t-player" data-reveal>
        <div class="player">
          <PhoneFrame landscape>
            <Shot name="android-player" sizes="(max-width: 960px) 90vw, 720px" />
          </PhoneFrame>
        </div>
        <div class="player-copy">
          <span class="tile-icon"><Icon name="play" /></span>
          <h3>A player worth staying up for</h3>
          <p>
            Clean controls with episode previews, subtitle styles with a live preview, two-tap subtitle sync,
            OpenSubtitles built in, a sleep timer and the next episode ready before you need it.
          </p>
        </div>
      </article>

      <article class="card tile t-addons" data-reveal style:--reveal-delay="80ms">
        <span class="tile-icon"><Icon name="puzzle" /></span>
        <h3>Stremio add-ons</h3>
        <p>
          Add any add-on by link, then reorder, switch off or configure it. Play gathers streams from all of
          them, and Yorin remembers your choice per title.
        </p>
        <div class="tile-shot"><Shot name="android-addons" sizes="(max-width: 960px) 80vw, 300px" /></div>
      </article>

      <article class="card tile t-backup" data-reveal>
        <span class="tile-icon"><Icon name="archive" /></span>
        <h3>Backups &amp; sync</h3>
        <p>
          Full backups that move between iPhone and Android and open Mihon and Aniyomi backups. Sync through
          an optional Yorin account, or on iPhone through a folder you control.
        </p>
        <div class="tile-shot"><Shot name="android-backups" sizes="(max-width: 960px) 80vw, 380px" /></div>
      </article>

      <article class="card tile t-private" data-reveal style:--reveal-delay="80ms">
        <span class="tile-icon"><Icon name="shield" /></span>
        <h3>Private by default</h3>
        <p>
          No ads, no analytics, and no account needed. Your library stays on your device unless you turn on
          sync, and trackers only hear from Yorin if you sign in to them.
        </p>
        <ul class="nos" aria-label="What Yorin never does">
          <li><b>0</b><span>accounts needed</span></li>
          <li><b>0</b><span>ads</span></li>
          <li><b>0</b><span>analytics or trackers</span></li>
        </ul>
      </article>
    </div>
  </div>
</section>

<!-- Yorin account -->
<section class="section account" id="account">
  <div class="container account-grid">
    <div class="account-copy" data-reveal>
      <p class="eyebrow">Yorin account · optional</p>
      <h2>Pick up on any screen.</h2>
      <p class="account-lede">
        Sign in once and your library follows you: start on the phone, finish on the TV, keep going on the
        computer. Yorin works fully without it, and it stays off until you turn it on.
      </p>
      <ul class="account-points">
        {#each accountPoints as pt (pt.title)}
          <li>
            <span class="ap-icon"><Icon name={pt.icon} size={19} /></span>
            <span>
              <strong>{pt.title}</strong>
              <span>{pt.text}</span>
            </span>
          </li>
        {/each}
      </ul>
      <a class="text-link" href="/privacy">What the account stores <Icon name="arrowRight" size={15} /></a>
    </div>
    <div class="devices" aria-hidden="true" data-reveal style:--reveal-delay="100ms">
      <div class="ring"></div>
      <div class="ring r2"></div>
      <div class="hub"><CrescentO size={56} label="" /></div>
      <span class="dev d-phone"><Icon name="phone" size={22} /><small>Phone</small></span>
      <span class="dev d-tv"><Icon name="tv" size={22} /><small>TV</small></span>
      <span class="dev d-desk"><Icon name="monitor" size={22} /><small>Desktop</small></span>
      <span class="dev d-qr"><Icon name="qr" size={22} /><small>QR sign-in</small></span>
    </div>
  </div>
</section>

<!-- Platforms -->
<section class="section" id="platforms">
  <div class="container">
    <div class="section-head" data-reveal>
      <p class="eyebrow">Get Yorin</p>
      <h2>On your phone. On your desk.</h2>
    </div>
    <div class="platforms">
      <article class="card platform" data-reveal>
        <div class="pf-head">
          <span class="pf-icon"><Icon name="phone" size={22} /></span>
          <span class="status ok">Available</span>
        </div>
        <h3>iPhone</h3>
        <p>Installs with SideStore. iOS 17 or later.</p>
        <p class="ver">{data.iosVersion ? `Version ${data.iosVersion}` : 'Latest release on GitHub'}</p>
        <a class="btn btn-ghost btn-sm" href="/download#ios">
          Install on iPhone <Icon name="arrowRight" size={16} />
        </a>
      </article>
      <article class="card platform" data-reveal style:--reveal-delay="80ms">
        <div class="pf-head">
          <span class="pf-icon"><Icon name="phone" size={22} /></span>
          <span class="status ok">Available</span>
        </div>
        <h3>Android &amp; Android TV</h3>
        <p>One APK for phones and tablets, one for TVs. Android 8.0 or later, with updates in the app.</p>
        <p class="ver">
          {data.androidVersion ? `Version ${data.androidVersion}` : 'Latest release on GitHub'}
        </p>
        <a class="btn btn-ghost btn-sm" href="/download#android">
          Get the APK <Icon name="arrowRight" size={16} />
        </a>
      </article>
      <article class="card platform" data-reveal style:--reveal-delay="160ms">
        <div class="pf-head">
          <span class="pf-icon"><Icon name="monitor" size={22} /></span>
          <span class="status ok">Available</span>
        </div>
        <h3>Mac, Windows &amp; Linux</h3>
        <p>macOS 12+, Windows 10/11 and Linux, with a mini player, sync and updates in the app.</p>
        <p class="ver">
          {data.desktopVersion ? `Version ${data.desktopVersion}` : 'Latest release on GitHub'}
        </p>
        <a class="btn btn-ghost btn-sm" href="/download#desktop">
          Download <Icon name="arrowRight" size={16} />
        </a>
      </article>
    </div>
  </div>
</section>

<!-- Open source -->
<section class="section" id="open-source">
  <div class="container">
    <div class="card oss" data-reveal>
      <div class="oss-copy">
        <p class="eyebrow">Open source</p>
        <h2>Made in the open.</h2>
        <p>
          Yorin is free software under the Apache 2.0 licence: the iPhone, Android and desktop apps live in
          one repository on GitHub. The Android app builds on <a href="https://mihon.app" rel="noopener">
            Mihon
          </a>. Report a bug, suggest a feature, send a pull request, or just come and say hi.
        </p>
        <div class="oss-actions">
          <a class="btn btn-primary" href={links.source} rel="noopener">
            <Icon name="github" size={18} /> Yorin on GitHub
          </a>
          <a class="btn btn-ghost" href={links.discord} rel="noopener">
            <Icon name="discord" size={18} /> Join the Discord
          </a>
        </div>
      </div>
      <ul class="oss-facts">
        <li>
          <Icon name="scale" size={20} />
          <span><strong>Apache 2.0</strong><span>Use it, study it, change it</span></span>
        </li>
        <li>
          <Icon name="code" size={20} />
          <span><strong>Swift, Kotlin, Rust</strong><span>SwiftUI, Compose, Tauri and Svelte</span></span>
        </li>
        <li>
          <Icon name="pullRequest" size={20} />
          <span><strong>Contributions welcome</strong><span>Issues and pull requests on GitHub</span></span>
        </li>
        <li>
          <Icon name="message" size={20} />
          <span><strong>Community</strong><span>Help, ideas and release news on Discord</span></span>
        </li>
      </ul>
    </div>
  </div>
</section>

<!-- FAQ -->
<section class="section" id="faq">
  <div class="container faq-grid">
    <div class="section-head" data-reveal>
      <p class="eyebrow">FAQ</p>
      <h2>Questions, answered.</h2>
      <p>
        Anything else? Ask on <a href={links.discord} rel="noopener">Discord</a> or open an issue on
        <a href={links.issues} rel="noopener">GitHub</a>.
      </p>
    </div>
    <div class="faq" data-reveal>
      {#each faqs as f (f.q)}
        <details>
          <summary>{f.q}<span class="plus"><Icon name="plus" size={18} /></span></summary>
          <p>
            {f.a}
            {#if f.link}<a href={f.link.href} rel="noopener">
                {f.link.label}
                <Icon name="arrowRight" size={14} />
              </a>{/if}
          </p>
        </details>
      {/each}
    </div>
  </div>
</section>

<!-- Closing CTA -->
<section class="container">
  <div class="cta card" data-reveal>
    <CrescentO size={72} label="" />
    <h2>{site.tagline}</h2>
    <p>Free on iPhone, Android, Android TV, Mac, Windows and Linux.</p>
    <a class="btn btn-primary" href="/download"><Icon name="download" size={19} /> Download Yorin</a>
  </div>
</section>

<style>
  .jp {
    font-family: var(--font-jp);
    letter-spacing: 0.04em;
  }

  /* Hero */
  .hero {
    padding-top: clamp(24px, 6vw, 72px);
  }
  .hero-grid {
    display: grid;
    grid-template-columns: 0.9fr 1.1fr;
    align-items: center;
    gap: var(--space-8);
  }
  .eyebrow .dot {
    width: 4px;
    height: 4px;
    border-radius: 50%;
    background: currentColor;
    opacity: 0.6;
  }
  .eyebrow .jp {
    letter-spacing: 0.2em;
  }
  h1 {
    margin: var(--space-5) 0 var(--space-6);
    font-size: clamp(46px, 7.4vw, 92px);
    font-weight: 650;
    line-height: 0.98;
    letter-spacing: -0.04em;
  }
  .hero .lede {
    max-width: 520px;
  }
  .ctas {
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-3);
    margin-top: var(--space-8);
  }
  .meta {
    margin-top: var(--space-5);
    font-size: 14px;
    color: var(--color-text-3);
  }
  .hero-visual {
    position: relative;
    padding: var(--space-6) var(--space-9) var(--space-10) 0;
  }
  .hv-phone {
    position: absolute;
    right: 0;
    bottom: 0;
    width: 30%;
    max-width: 200px;
  }
  @media (prefers-reduced-motion: no-preference) {
    .hero-copy > :global(*) {
      animation: rise 900ms var(--ease-out) both;
    }
    .hero-copy > :global(:nth-child(2)) {
      animation-delay: 60ms;
    }
    .hero-copy > :global(:nth-child(3)) {
      animation-delay: 120ms;
    }
    .hero-copy > :global(:nth-child(4)) {
      animation-delay: 180ms;
    }
    .hero-copy > :global(:nth-child(5)) {
      animation-delay: 240ms;
    }
    .hero-visual {
      animation: fade 1400ms var(--ease-out) 150ms both;
    }
  }
  @keyframes rise {
    from {
      opacity: 0;
      transform: translateY(16px);
    }
  }
  @keyframes fade {
    from {
      opacity: 0;
      transform: scale(0.96);
    }
  }

  /* Modes */
  .modes {
    display: grid;
    grid-template-columns: repeat(3, 1fr);
    gap: var(--space-5);
  }
  .mode {
    overflow: hidden;
    display: flex;
    flex-direction: column;
  }
  .mode::before {
    content: '';
    position: absolute;
    inset: 0 0 auto 0;
    height: 220px;
    background: radial-gradient(
      70% 90% at 50% 0%,
      color-mix(in srgb, var(--c) 30%, transparent),
      transparent
    );
    pointer-events: none;
  }
  .visual {
    position: relative;
    height: 230px;
    display: flex;
    justify-content: center;
    align-items: flex-end;
    padding: var(--space-7) var(--space-6) 0;
    overflow: hidden;
  }
  .visual :global(.phone) {
    width: 200px;
    transition: transform 500ms var(--ease-out);
  }
  .mode:hover .visual :global(.phone) {
    transform: translateY(-6px);
  }
  .visual.wide {
    align-items: flex-end;
    padding: var(--space-7) var(--space-6) 0;
  }
  .visual.wide .strip {
    border-radius: var(--radius-md) var(--radius-md) 0 0;
  }
  .strip {
    width: 100%;
    overflow: hidden;
    border-radius: var(--radius-md);
    box-shadow: var(--shadow-poster);
  }
  .mode-body {
    padding: var(--space-6) var(--space-6) var(--space-7);
    display: grid;
    gap: var(--space-3);
  }
  .mode-title {
    display: flex;
    align-items: center;
    gap: var(--space-3);
  }
  .badge {
    display: grid;
    place-items: center;
    width: 34px;
    height: 34px;
    border-radius: 10px;
    background: color-mix(in srgb, var(--c) 18%, transparent);
    color: var(--c);
  }
  .mode h3 {
    font-size: var(--text-title3);
  }
  .mode-jp {
    margin-left: auto;
    font-size: 13px;
    color: var(--color-text-3);
  }
  .mode p {
    color: var(--color-text-2);
  }
  .mode ul {
    list-style: none;
    display: grid;
    gap: var(--space-2);
    margin-top: var(--space-2);
    font-size: 15px;
  }
  .mode li {
    display: flex;
    align-items: center;
    gap: var(--space-2);
  }
  .mode li :global(svg) {
    color: var(--c);
  }

  /* Features */
  .bento {
    display: grid;
    grid-template-columns: repeat(6, 1fr);
    gap: var(--space-5);
  }
  .tile {
    padding: var(--space-7);
    display: flex;
    flex-direction: column;
    gap: var(--space-3);
    overflow: hidden;
  }
  .tile h3 {
    font-size: var(--text-title3);
  }
  .tile p {
    color: var(--color-text-2);
  }
  .tile-icon {
    display: grid;
    place-items: center;
    width: 40px;
    height: 40px;
    border-radius: 12px;
    background: var(--color-primary-soft);
    color: var(--color-accent-text);
    margin-bottom: var(--space-2);
  }
  .t-track,
  .t-discover,
  .t-backup,
  .t-private {
    grid-column: span 3;
  }
  .t-player {
    grid-column: span 4;
    padding: 0;
  }
  .t-addons {
    grid-column: span 2;
  }
  .chips {
    list-style: none;
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-2);
    margin-top: auto;
    padding-top: var(--space-3);
  }
  .nos {
    list-style: none;
    display: grid;
    grid-template-columns: repeat(3, 1fr);
    gap: var(--space-3);
    margin-top: auto;
    padding-top: var(--space-5);
  }
  .nos li {
    display: flex;
    flex-direction: column;
    gap: var(--space-1);
    padding: var(--space-4);
    border-radius: 16px;
    background: color-mix(in srgb, currentColor 5%, transparent);
    box-shadow: 0 0 0 1px var(--color-hairline);
  }
  .nos b {
    font-size: 2.4rem;
    line-height: 1;
    font-weight: 700;
  }
  .nos span {
    font-size: 0.85rem;
    opacity: 0.75;
  }
  .tile-shot {
    display: flex;
    justify-content: center;
    margin: auto 0 calc(var(--space-7) * -1);
    padding-top: var(--space-5);
    max-height: 290px;
    overflow: hidden;
    -webkit-mask-image: linear-gradient(#000 72%, transparent);
    mask-image: linear-gradient(#000 72%, transparent);
  }
  .tile-shot :global(img) {
    width: min(100%, 380px);
    border-radius: 18px 18px 0 0;
    box-shadow:
      0 0 0 1px var(--color-hairline),
      var(--shadow-3);
  }
  .tile-shot.wide-shot {
    max-height: none;
    margin-bottom: 0;
    -webkit-mask-image: none;
    mask-image: none;
  }
  .wide-shot :global(img) {
    width: 100%;
    border-radius: var(--radius-md);
  }
  .player {
    padding: var(--space-7) var(--space-7) 0;
  }
  .player-copy {
    padding: var(--space-6) var(--space-7) var(--space-7);
    display: grid;
    gap: var(--space-3);
  }

  /* Yorin account */
  .account-grid {
    display: grid;
    grid-template-columns: 1.1fr 0.9fr;
    gap: var(--space-9);
    align-items: center;
  }
  .account-copy {
    display: grid;
    gap: var(--space-5);
    justify-items: start;
  }
  .account-copy h2 {
    font-size: clamp(32px, 4.4vw, 52px);
    letter-spacing: -0.03em;
  }
  .account-lede {
    max-width: 560px;
    font-size: var(--text-headline);
    color: var(--color-text-2);
  }
  .account-points {
    list-style: none;
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: var(--space-5) var(--space-6);
    margin-top: var(--space-2);
  }
  .account-points li {
    display: flex;
    gap: var(--space-3);
  }
  .account-points li > span:last-child {
    display: grid;
    gap: 2px;
  }
  .account-points strong {
    font-weight: 600;
  }
  .account-points li > span:last-child > span {
    font-size: 15px;
    color: var(--color-text-2);
  }
  .ap-icon {
    display: grid;
    place-items: center;
    flex: none;
    width: 38px;
    height: 38px;
    border-radius: 12px;
    background: var(--color-primary-soft);
    color: var(--color-accent-text);
  }
  .text-link {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    font-size: 15px;
    font-weight: 600;
    color: var(--color-accent-text);
  }
  .devices {
    position: relative;
    aspect-ratio: 1;
    width: min(100%, 420px);
    justify-self: center;
  }
  .ring {
    position: absolute;
    inset: 12%;
    border-radius: 50%;
    border: 1px solid var(--color-separator);
  }
  .ring.r2 {
    inset: 30%;
    border-style: dashed;
    opacity: 0.7;
  }
  .hub {
    position: absolute;
    inset: 50% auto auto 50%;
    translate: -50% -50%;
    display: grid;
    place-items: center;
    width: 108px;
    height: 108px;
    border-radius: 32px;
    background:
      radial-gradient(
        70% 70% at 50% 30%,
        color-mix(in srgb, var(--brand-star) 22%, transparent),
        transparent
      ),
      var(--color-card);
    box-shadow:
      0 0 0 1px var(--color-hairline),
      var(--shadow-3);
  }
  .dev {
    position: absolute;
    translate: -50% -50%;
    display: grid;
    justify-items: center;
    gap: 6px;
    padding: 14px 16px 10px;
    min-width: 84px;
    border-radius: 18px;
    background: var(--color-card);
    box-shadow:
      0 0 0 1px var(--color-hairline),
      var(--shadow-2, 0 8px 24px rgb(0 0 0 / 0.18));
    color: var(--color-text);
  }
  .dev small {
    font-size: 12px;
    font-weight: 500;
    color: var(--color-text-3);
  }
  .d-phone {
    left: 50%;
    top: 12%;
  }
  .d-tv {
    left: 88%;
    top: 50%;
  }
  .d-desk {
    left: 50%;
    top: 88%;
  }
  .d-qr {
    left: 12%;
    top: 50%;
    color: var(--color-accent-text);
  }
  @media (prefers-reduced-motion: no-preference) {
    .ring.r2 {
      animation: spin 60s linear infinite;
    }
  }
  @keyframes spin {
    to {
      rotate: 360deg;
    }
  }

  /* Open source */
  .oss {
    display: grid;
    grid-template-columns: 1.2fr 1fr;
    gap: var(--space-8);
    padding: clamp(28px, 5vw, 56px);
    overflow: hidden;
    background:
      radial-gradient(
        60% 90% at 100% 0%,
        color-mix(in srgb, var(--mode-anime) 10%, transparent),
        transparent
      ),
      var(--color-card);
  }
  .oss-copy {
    display: grid;
    gap: var(--space-4);
    align-content: start;
  }
  .oss-copy h2 {
    font-size: clamp(30px, 4vw, 46px);
    letter-spacing: -0.03em;
  }
  .oss-copy p:not(.eyebrow) {
    color: var(--color-text-2);
    max-width: 560px;
  }
  .oss-copy p a,
  .faq-grid .section-head a {
    color: var(--color-accent-text);
  }
  .oss-actions {
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-3);
    margin-top: var(--space-3);
  }
  .oss-facts {
    list-style: none;
    display: grid;
    gap: var(--space-3);
    align-content: center;
  }
  .oss-facts li {
    display: flex;
    align-items: center;
    gap: var(--space-4);
    padding: var(--space-4) var(--space-5);
    border-radius: var(--radius-lg);
    background: var(--color-fill);
  }
  .oss-facts li :global(svg) {
    color: var(--color-accent-text);
  }
  .oss-facts li > span {
    display: grid;
  }
  .oss-facts strong {
    font-weight: 600;
  }
  .oss-facts li > span > span {
    font-size: 14px;
    color: var(--color-text-3);
  }

  /* Platforms */
  .platforms {
    display: grid;
    grid-template-columns: repeat(3, 1fr);
    gap: var(--space-5);
  }
  .platform {
    padding: var(--space-7);
    display: flex;
    flex-direction: column;
    gap: var(--space-2);
  }
  .platform .btn {
    margin-top: var(--space-4);
    align-self: flex-start;
  }
  .pf-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    margin-bottom: var(--space-3);
  }
  .pf-icon {
    display: grid;
    place-items: center;
    width: 44px;
    height: 44px;
    border-radius: 14px;
    background: var(--color-fill);
    color: var(--color-text);
  }
  .status {
    font-size: 12px;
    font-weight: 600;
    letter-spacing: 0.06em;
    text-transform: uppercase;
    padding: 5px 10px;
    border-radius: var(--radius-pill);
    background: var(--color-fill);
    color: var(--color-text-2);
  }
  .status.ok {
    background: color-mix(in srgb, #30d158 16%, transparent);
    color: color-mix(in srgb, #30d158 75%, var(--color-text));
  }
  .platform h3 {
    font-size: var(--text-title3);
  }
  .platform p {
    color: var(--color-text-2);
  }
  .platform .ver {
    font-size: 14px;
    color: var(--color-text-3);
  }

  /* FAQ */
  .faq-grid {
    display: grid;
    grid-template-columns: 1fr 1.5fr;
    gap: var(--space-9);
    align-items: start;
  }
  .faq {
    border-top: 1px solid var(--color-separator);
  }
  details {
    border-bottom: 1px solid var(--color-separator);
  }
  summary {
    list-style: none;
    display: flex;
    justify-content: space-between;
    align-items: center;
    gap: var(--space-4);
    padding: var(--space-5) 0;
    font-size: 18px;
    font-weight: 550;
    cursor: pointer;
  }
  summary::-webkit-details-marker {
    display: none;
  }
  .plus {
    display: grid;
    place-items: center;
    flex: none;
    width: 30px;
    height: 30px;
    border-radius: 50%;
    background: var(--color-fill);
    color: var(--color-text-2);
    transition: transform var(--dur-slow) var(--ease-out);
  }
  details[open] .plus {
    transform: rotate(45deg);
  }
  details p {
    padding: 0 var(--space-9) var(--space-5) 0;
    color: var(--color-text-2);
  }
  details p a {
    color: var(--color-accent-text);
    font-weight: 600;
    text-decoration: underline;
    text-underline-offset: 3px;
    white-space: nowrap;
  }
  @media (prefers-reduced-motion: no-preference) {
    details[open] p {
      animation: rise 400ms var(--ease-out);
    }
  }

  /* Closing CTA */
  .cta {
    margin-top: var(--space-10);
    padding: clamp(48px, 8vw, 88px) var(--space-6);
    display: grid;
    justify-items: center;
    text-align: center;
    gap: var(--space-4);
    overflow: hidden;
    background:
      radial-gradient(60% 80% at 50% 0%, color-mix(in srgb, var(--brand-star) 18%, transparent), transparent),
      var(--color-card);
  }
  .cta h2 {
    font-size: clamp(30px, 4.6vw, 48px);
    margin-top: var(--space-3);
  }
  .cta p {
    color: var(--color-text-2);
    margin-bottom: var(--space-3);
  }

  @media (max-width: 960px) {
    .hero-grid {
      grid-template-columns: 1fr;
    }
    .hero-copy {
      text-align: center;
    }
    .hero .lede {
      margin-inline: auto;
    }
    .ctas {
      justify-content: center;
    }
    .modes,
    .platforms {
      grid-template-columns: 1fr;
    }
    .t-track,
    .t-discover,
    .t-backup,
    .t-private,
    .t-player,
    .t-addons {
      grid-column: span 6;
    }
    .faq-grid {
      grid-template-columns: 1fr;
      gap: 0;
    }
    .account-grid,
    .oss {
      grid-template-columns: 1fr;
    }
    .devices {
      width: min(100%, 360px);
    }
  }
  @media (min-width: 640px) and (max-width: 960px) {
    .modes,
    .platforms {
      grid-template-columns: 1fr 1fr;
    }
    .t-addons,
    .t-private {
      grid-column: span 3;
    }
    .t-backup {
      grid-column: span 3;
    }
  }
  @media (max-width: 520px) {
    .ctas .btn {
      flex: 1 1 100%;
    }
    .tile {
      padding: var(--space-6);
    }
    .player-copy {
      padding: var(--space-5) var(--space-6) var(--space-6);
    }
    details p {
      padding-right: 0;
    }
    .player {
      padding: var(--space-5) var(--space-5) 0;
    }
    .account-points {
      grid-template-columns: 1fr;
    }
    .oss-actions .btn {
      flex: 1 1 100%;
    }
    .dev {
      min-width: 72px;
      padding: 10px 12px 8px;
    }
    .hub {
      width: 88px;
      height: 88px;
      border-radius: 26px;
    }
    .tile-shot {
      margin-bottom: calc(var(--space-6) * -1);
    }
  }
</style>
