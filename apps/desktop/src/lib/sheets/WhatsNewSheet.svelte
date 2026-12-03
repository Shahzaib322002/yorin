<script lang="ts">
  import Artwork from '$lib/ds/components/Artwork.svelte';
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconSquare from '$lib/ds/components/IconSquare.svelte';
  import Kbd from '$lib/ds/components/Kbd.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { reducedMotion, slide } from '$lib/ds/components/motion';
  import CrescentO from '$lib/ds/brand/CrescentO.svelte';
  import Wordmark from '$lib/ds/brand/Wordmark.svelte';
  import { goto } from '$app/navigation';
  import { modes } from '$lib/nav';
  import { settings } from '$lib/settings/settings.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { latestRelease as release } from '$lib/whatsnew/releases';
  import Backdrop from './Backdrop.svelte';
  import PageDots from './PageDots.svelte';

  /**
   * What's new, in the style of the iOS showcase (`MediaShowcaseView` / `BrandShowcaseView`): animated pages
   * over a tinted backdrop, then the highlight list with switches, and Done.
   */
  type Page = 'hero' | 'modes' | 'keys' | 'sync' | 'phone' | 'friends' | 'where' | 'list';
  // The brand tour only on a first install; a big feature gets its own intro; otherwise straight to the list.
  const pages: Page[] =
    release.showcase === 'desktop'
      ? ['hero', 'modes', 'keys', 'list']
      : release.intro === 'accounts'
        ? ['sync', 'phone', 'friends', 'where', 'list']
        : ['list'];
  let index = $state(0);
  let dir = $state(1);
  let tick = $state(0);
  const page = $derived(pages[index]!);
  const tint = $derived(
    page === 'hero'
      ? ['#FFC27A', '#8B8CF0', '#FF7AA8'][tick % 3]!
      : page === 'modes'
        ? ['var(--mode-manga)', 'var(--mode-anime)', 'var(--mode-movies)'][tick % 3]!
        : page === 'keys'
          ? 'var(--sys-purple)'
          : page === 'sync'
            ? ['#7AB8FF', '#8B8CF0', '#5FD4B0'][tick % 3]!
            : page === 'phone'
              ? 'var(--sys-green)'
              : page === 'friends'
                ? 'var(--sys-pink)'
                : page === 'where'
                  ? 'var(--sys-blue)'
                  : 'var(--sys-indigo)',
  );

  $effect(() => {
    if (!ui.whatsNewOpen || reducedMotion()) return;
    const id = setInterval(() => (tick += 1), 1600);
    return () => clearInterval(id);
  });

  $effect(() => {
    if (ui.whatsNewOpen) index = 0;
  });

  function go(i: number) {
    dir = i > index ? 1 : -1;
    index = Math.max(0, Math.min(pages.length - 1, i));
  }

  function done() {
    ui.whatsNewOpen = false;
    settings.set('seenRelease', release.id);
  }

  function setUpAccount() {
    done();
    void goto('/settings/account');
  }

  const settingsRows = [
    { icon: 'settings', label: 'General' },
    { icon: 'palette', label: 'Appearance' },
    { icon: 'refresh', label: 'Tracking' },
    { icon: 'user', label: 'Yorin account' },
    { icon: 'cloud', label: 'Sync & Backup' },
  ];
  const devices = [
    { icon: 'monitor', label: 'Desktop' },
    { icon: 'phone', label: 'Phone' },
    { icon: 'tv', label: 'TV' },
  ];
  // A fixed, QR-looking pattern (not a real code).
  const qr = Array.from({ length: 81 }, (_, i) => {
    const r = Math.floor(i / 9);
    const c = i % 9;
    const finder = (r < 3 && c < 3) || (r < 3 && c > 5) || (r > 5 && c < 3);
    return finder
      ? !(r % 2 === 1 && c % 6 === 1) || (r % 6 === 1 && c % 6 === 1)
      : (r * 7 + c * 13 + r * c) % 3 === 0;
  });

  const query = 'frie';
  const typed = $derived(query.slice(0, (tick % (query.length + 3)) + 1));
</script>

<Sheet bind:open={ui.whatsNewOpen} label="What's new in Yorin" width={600} padded={false} onclose={done}>
  <div class="wn">
    <Backdrop {tint} {tick} />
    <div class="top">
      <span class="label"><Icon name="sparkles" size={14} stroke={2.2} /> What's new</span>
      {#if page !== 'list'}<button type="button" class="skip" onclick={() => go(pages.length - 1)}>
          Skip
        </button>{/if}
    </div>

    <div class="stage">
      {#key page}
        <div class="page" in:slide={{ x: 40 * dir }}>
          {#if page === 'hero'}
            <div class="night">
              <div class="glow"></div>
              <div class="float"><CrescentO size={108} glow /></div>
              <div class="wm"><Wordmark height={34} /></div>
              <span class="jp">夜輪 · YOH-rin</span>
            </div>
            <div class="heading">
              <span class="eyebrow">New · {release.version}</span>
              <h2 class="t-title1">{release.title}</h2>
              <p class="t-2">
                Everything you read and watch after dark, now in one calm window. Your library, themes and
                trackers carry over.
              </p>
            </div>
          {:else if page === 'modes'}
            <div class="fan" aria-hidden="true">
              {#each [0, 1, 2] as i (i)}
                {@const m = modes[(i + tick) % 3]!}
                <div
                  class="fan-card"
                  style:--r="{(i - 1) * 11}deg"
                  style:--x="{(i - 1) * 92}px"
                  style:--y="{i === 1 ? -10 : 14}px"
                  style:z-index={i === 1 ? 2 : 1}
                >
                  <Artwork seed="{m.id}-showcase" title={m.label} caption="Mode" />
                </div>
              {/each}
            </div>
            <div class="heading">
              <h2 class="t-title2">Three modes, one skeleton</h2>
              <p class="t-2">
                Manga, Anime and Movies & TV look alike and never mix. Each has its own colour, so you always
                know where you are.
              </p>
            </div>
            <div class="mode-row">
              {#each modes as m, i (m.id)}
                <span class="mode-pill" class:on={tick % 3 === i} style:--mc="var(--mode-{m.id})">
                  <Icon name={m.id} size={15} stroke={2} />{m.label}<Kbd combo="Alt+{i + 1}" />
                </span>
              {/each}
            </div>
          {:else if page === 'keys'}
            <div class="mock-palette" aria-hidden="true">
              <div class="mp-field">
                <Icon name="search" size={16} stroke={2} /><span>{typed}<i class="caret"></i></span><Kbd
                  combo="Mod+K"
                />
              </div>
              <div class="mp-row on">
                <span class="mp-thumb"><Artwork seed="frieren" /></span>Caminandes<span class="mp-hint">
                  Anime
                </span>
              </div>
              <div class="mp-row">
                <span class="mp-ic"><Icon name="play" size={13} /></span>Resume Caminandes · E2<span
                  class="mp-hint"
                >
                  Action
                </span>
              </div>
              <div class="mp-row">
                <span class="mp-ic"><Icon name="search" size={13} /></span>Search “frie” in all sources<span
                  class="mp-hint"
                >
                  Search
                </span>
              </div>
            </div>
            <div class="heading">
              <h2 class="t-title2">Everything from the keyboard</h2>
              <p class="t-2">
                Press <Kbd combo="Mod+K" /> to open any title, page or setting. Lists move with the arrow keys and
                right-click works everywhere.
              </p>
            </div>
          {:else if page === 'sync'}
            <div class="devices" aria-hidden="true">
              {#each devices as d, i (d.label)}
                <div class="device" class:lit={tick % 3 === i}>
                  <span class="dev-ic"><Icon name={d.icon} size={30} stroke={1.8} /></span>
                  <span class="dev-l">{d.label}</span>
                </div>
                {#if i < devices.length - 1}
                  <span class="wire"><i style:animation-delay="{i * 300}ms"></i></span>
                {/if}
              {/each}
            </div>
            <div class="heading">
              <span class="eyebrow">New · Yorin account (beta)</span>
              <h2 class="t-title1">Your library, everywhere</h2>
              <p class="t-2">
                Sign in with Google or Discord and your library, chapters and episodes stay in sync on your
                computers, phone and TV. Pick up exactly where you stopped.
              </p>
            </div>
          {:else if page === 'phone'}
            <div class="qr-stage" aria-hidden="true">
              <div class="qr">
                {#each qr as on, i (i)}<span class:on></span>{/each}
                <span class="scan" style:animation-play-state={reducedMotion() ? 'paused' : 'running'}></span>
              </div>
              <div class="pair">
                <span class="t-footnote t-3">Code on both screens</span>
                <strong>4 1 4 3</strong>
              </div>
            </div>
            <div class="heading">
              <h2 class="t-title2">Sign in with your phone</h2>
              <p class="t-2">
                No passwords to type: show a QR code here and approve it in Yorin on your phone. It works the
                same way on your TV.
              </p>
            </div>
          {:else if page === 'friends'}
            <div class="friends" aria-hidden="true">
              <div class="avatars">
                {#each ['#FF7AA8', '#8B8CF0', '#FFC27A'] as c, i (c)}
                  <span class="av" style:background={c} style:z-index={3 - i}>{['M', 'K', 'A'][i]}</span>
                {/each}
              </div>
              <div class="rec" class:pop={tick % 2 === 0}>
                <span class="rec-art"><Artwork seed="frieren-rec" /></span>
                <span class="rec-text">
                  <strong>Mika recommends</strong>
                  <span>“You'll love this one, start with E1.”</span>
                </span>
                <Icon name="send" size={16} />
              </div>
            </div>
            <div class="heading">
              <h2 class="t-title2">Friends</h2>
              <p class="t-2">
                Add friends with a short code, recommend titles from any page and see what they are into.
                Sharing what you watch is off unless you turn it on.
              </p>
            </div>
          {:else if page === 'where'}
            <div class="where" aria-hidden="true">
              <div class="w-side">
                {#each settingsRows as r (r.label)}
                  <span class="w-row" class:hit={r.label === 'Yorin account'}>
                    <Icon name={r.icon} size={14} stroke={2} />{r.label}
                  </span>
                {/each}
              </div>
              <div class="w-pane">
                <span class="w-title">Yorin account</span>
                <span class="w-card">
                  <span>Yorin account (beta)</span>
                  <span class="w-switch" class:on={tick % 4 !== 0}><i></i></span>
                </span>
                <span class="w-btn" class:show={tick % 4 !== 0}>
                  <Icon name="user" size={13} /> Sign in with Google
                </span>
                <span class="w-btn alt" class:show={tick % 4 !== 0}>Sign in with Discord</span>
              </div>
            </div>
            <div class="heading">
              <h2 class="t-title2">Where to turn it on</h2>
              <p class="t-2">
                Settings › Yorin account: switch on Yorin account (beta) and sign in. On your phone and TV
                it's in Settings too, right at the top.
              </p>
            </div>
          {:else}
            <div class="list-head">
              <span class="hero-sym"><Icon name="sparkles" size={34} stroke={2} /></span>
              <h2 class="t-title2">What's new in Yorin</h2>
              <span class="t-headline t-2">{release.title}</span>
              <span class="t-footnote t-3">{release.date}</span>
            </div>
            <div class="rows">
              {#each release.highlights as h, i (h.title)}
                <div class="hl" style:animation-delay="{60 * i}ms">
                  <IconSquare icon={h.icon} color={h.color} size={34} />
                  <div>
                    <strong>{h.title}</strong>
                    <p>{h.detail}</p>
                  </div>
                </div>
              {/each}
            </div>
            {#if release.intro === 'accounts'}
              <div class="switches">
                <div class="sw-card">
                  <IconSquare icon="user" color="blue" />
                  <span class="sw-text">
                    <strong>Yorin account (beta)</strong><span>
                      Optional. Tracker logins and add-ons stay here.
                    </span>
                  </span>
                  <Button variant="secondary" onclick={setUpAccount}>Set up</Button>
                </div>
                <span class="t-footnote t-2 foot">Settings › Yorin account, any time.</span>
              </div>
            {:else}
              <div class="switches">
                <span class="t-overline">Turn on or off</span>
                <div class="sw-card">
                  <IconSquare icon="anime" color="pink" />
                  <span class="sw-text">
                    <strong>Anime, Movies & TV</strong><span>Watch next to your manga</span>
                  </span>
                  <Toggle
                    label="Anime, Movies & TV"
                    checked={settings.value.enabledModes.anime || settings.value.enabledModes.movies}
                    onchange={(v) => settings.set('enabledModes', { manga: true, anime: v, movies: v })}
                  />
                </div>
                <span class="t-footnote t-2 foot">You can change this later in Settings.</span>
              </div>
            {/if}
          {/if}
        </div>
      {/key}
    </div>

    <div class="bottom">
      <PageDots count={pages.length} {index} onselect={go} />
      <Button
        variant="primary"
        size="lg"
        full
        onclick={() => (index < pages.length - 1 ? go(index + 1) : done())}
      >
        {index < pages.length - 1 ? 'Continue' : 'Done'}
      </Button>
    </div>
  </div>
</Sheet>

<style>
  .wn {
    position: relative;
    display: flex;
    flex-direction: column;
    height: min(700px, calc(100vh - 80px));
    isolation: isolate;
  }
  .top {
    position: relative;
    display: flex;
    justify-content: space-between;
    align-items: center;
    padding: 18px 22px 0;
  }
  .label {
    display: flex;
    align-items: center;
    gap: 6px;
    font-size: 13px;
    font-weight: 600;
    color: var(--color-text-2);
  }
  .skip {
    border: none;
    background: none;
    color: var(--color-accent-text);
    font-weight: 600;
    font-size: 14px;
    padding: 4px 8px;
    border-radius: 8px;
  }
  .skip:hover {
    background: var(--color-hover);
  }
  .stage {
    position: relative;
    flex: 1;
    overflow: hidden auto;
    display: grid;
  }
  .page {
    grid-area: 1 / 1;
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 22px;
    padding: 14px 40px 8px;
  }
  .heading {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 8px;
    text-align: center;
    max-width: 440px;
  }
  .heading p {
    font-size: 15px;
  }
  .eyebrow {
    font-size: 12px;
    font-weight: 700;
    letter-spacing: 0.08em;
    text-transform: uppercase;
    color: var(--color-accent-text);
  }
  .night {
    position: relative;
    width: 100%;
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 10px;
    padding: 26px 0 22px;
    border-radius: var(--radius-xl);
    background: linear-gradient(180deg, #0f1030, #1e1f55 60%, #2a2b6e);
    color: #f3ead3;
    overflow: hidden;
  }
  .night::before {
    content: '';
    position: absolute;
    inset: 0;
    background-image:
      radial-gradient(1px 1px at 12% 22%, #fff8 50%, transparent 51%),
      radial-gradient(1px 1px at 78% 18%, #fff9 50%, transparent 51%),
      radial-gradient(1.5px 1.5px at 66% 64%, #fff6 50%, transparent 51%),
      radial-gradient(1px 1px at 28% 72%, #fff7 50%, transparent 51%),
      radial-gradient(1px 1px at 90% 80%, #fff5 50%, transparent 51%),
      radial-gradient(1.5px 1.5px at 44% 12%, #fff8 50%, transparent 51%);
  }
  .glow {
    position: absolute;
    top: 0;
    width: 200px;
    height: 200px;
    border-radius: 50%;
    background: radial-gradient(#ffc27a66, transparent 70%);
    animation: breathe 3.2s ease-in-out infinite;
  }
  @keyframes breathe {
    50% {
      transform: scale(1.15);
      opacity: 0.7;
    }
  }
  .float {
    position: relative;
    animation: yorin-float 5.2s ease-in-out infinite;
  }
  .wm {
    position: relative;
    color: #f3ead3;
    margin-top: 6px;
  }
  .jp {
    position: relative;
    font-family: var(--font-jp);
    font-size: 13px;
    letter-spacing: 0.1em;
    opacity: 0.7;
  }
  .fan {
    position: relative;
    height: 250px;
    width: 100%;
    display: grid;
    place-items: center;
    margin-top: 6px;
  }
  .fan-card {
    position: absolute;
    width: 136px;
    border-radius: var(--radius-md);
    box-shadow: var(--shadow-poster);
    transform: translate(var(--x), var(--y)) rotate(var(--r));
    transition: transform 0.6s var(--ease-spring);
  }
  .mode-row {
    display: flex;
    gap: 8px;
    flex-wrap: wrap;
    justify-content: center;
  }
  .mode-pill {
    display: flex;
    align-items: center;
    gap: 7px;
    height: 34px;
    padding: 0 6px 0 12px;
    border-radius: 17px;
    background: var(--color-fill);
    font-size: 13px;
    font-weight: 600;
    color: var(--color-text-2);
    transition: all var(--dur-slow) var(--ease-out);
  }
  .mode-pill.on {
    background: color-mix(in srgb, var(--mc) 16%, var(--color-card));
    color: var(--color-text);
    box-shadow: 0 0 0 1.5px var(--mc);
  }
  .mode-pill.on :global(.yorin-icon) {
    color: var(--mc);
  }
  .mock-palette {
    width: 100%;
    max-width: 440px;
    margin-top: 18px;
    padding: 6px;
    border-radius: 16px;
    background: var(--color-elevated);
    box-shadow:
      var(--shadow-3),
      0 0 0 0.5px var(--color-separator);
    font-size: 13px;
  }
  .mp-field {
    display: flex;
    align-items: center;
    gap: 10px;
    height: 44px;
    padding: 0 10px;
    color: var(--color-text-3);
    border-bottom: 0.5px solid var(--color-separator);
    margin-bottom: 6px;
  }
  .mp-field span {
    flex: 1;
    color: var(--color-text);
    font-size: 15px;
  }
  .caret {
    display: inline-block;
    width: 1.5px;
    height: 17px;
    margin-left: 1px;
    vertical-align: -3px;
    background: var(--color-primary);
    animation: blink 1s steps(1) infinite;
  }
  @keyframes blink {
    50% {
      opacity: 0;
    }
  }
  .mp-row {
    display: flex;
    align-items: center;
    gap: 10px;
    height: 38px;
    padding: 0 10px;
    border-radius: 9px;
  }
  .mp-row.on {
    background: var(--color-primary);
    color: var(--color-on-primary);
  }
  .mp-thumb {
    width: 20px;
    --art-radius: 4px;
  }
  .mp-ic {
    display: grid;
    place-items: center;
    width: 22px;
    height: 22px;
    border-radius: 6px;
    background: var(--color-fill);
  }
  .mp-hint {
    margin-left: auto;
    font-size: 11.5px;
    opacity: 0.6;
  }
  .list-head {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 6px;
    text-align: center;
    padding-top: 4px;
  }
  .hero-sym {
    display: grid;
    place-items: center;
    width: 84px;
    height: 84px;
    margin-bottom: 8px;
    border-radius: 50%;
    color: var(--color-on-primary);
    background: linear-gradient(
      180deg,
      color-mix(in srgb, var(--color-primary) 80%, #fff),
      var(--color-primary)
    );
    box-shadow:
      0 0 0 12px var(--color-primary-soft),
      0 14px 30px -8px color-mix(in srgb, var(--color-primary) 60%, transparent);
  }
  .rows {
    width: 100%;
    display: flex;
    flex-direction: column;
    gap: 10px;
  }
  .hl {
    display: flex;
    gap: 14px;
    align-items: flex-start;
    padding: 12px;
    border-radius: 18px;
    background: var(--color-card);
    animation: yorin-fade-up 0.5s var(--ease-spring) both;
  }
  .hl strong {
    font-size: 15px;
  }
  .hl p {
    font-size: 13.5px;
    color: var(--color-text-2);
    line-height: 1.4;
  }
  .switches {
    width: 100%;
    display: flex;
    flex-direction: column;
    gap: 7px;
  }
  .switches .t-overline,
  .foot {
    padding-left: 16px;
  }
  .sw-card {
    display: flex;
    align-items: center;
    gap: 12px;
    padding: 10px 16px;
    border-radius: 18px;
    background: var(--color-card);
  }
  .sw-text {
    flex: 1;
    display: flex;
    flex-direction: column;
    font-size: 14px;
  }
  .sw-text span {
    font-size: 12px;
    color: var(--color-text-2);
  }
  .bottom {
    position: relative;
    display: flex;
    flex-direction: column;
    gap: 14px;
    padding: 12px 40px 22px;
  }
  .devices {
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 10px;
    padding: 30px 0 6px;
  }
  .device {
    display: grid;
    justify-items: center;
    gap: 8px;
    transition: transform var(--dur-slow, 400ms) ease;
  }
  .device.lit {
    transform: translateY(-6px);
  }
  .dev-ic {
    display: grid;
    place-items: center;
    width: 84px;
    height: 84px;
    border-radius: 24px;
    background: rgb(255 255 255 / 0.1);
    box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.16);
    color: white;
    transition:
      background var(--dur-slow, 400ms) ease,
      box-shadow var(--dur-slow, 400ms) ease;
  }
  .device.lit .dev-ic {
    background: rgb(255 255 255 / 0.22);
    box-shadow:
      inset 0 0 0 1px rgb(255 255 255 / 0.3),
      0 14px 40px -12px rgb(255 255 255 / 0.5);
  }
  .dev-l {
    font-size: 13px;
    font-weight: 600;
    color: rgb(255 255 255 / 0.85);
  }
  .wire {
    position: relative;
    width: 54px;
    height: 2px;
    margin-bottom: 26px;
    background: rgb(255 255 255 / 0.18);
    overflow: hidden;
    border-radius: 2px;
  }
  .wire i {
    position: absolute;
    inset: 0 auto 0 -40%;
    width: 40%;
    background: linear-gradient(90deg, transparent, white, transparent);
    animation: wire 1.6s ease-in-out infinite;
  }
  @keyframes wire {
    to {
      left: 100%;
    }
  }
  .qr-stage {
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 28px;
    padding: 26px 0 6px;
  }
  .qr {
    position: relative;
    display: grid;
    grid-template-columns: repeat(9, 12px);
    gap: 2px;
    padding: 12px;
    border-radius: 16px;
    background: white;
    overflow: hidden;
  }
  .qr span:not(.scan) {
    width: 12px;
    height: 12px;
    border-radius: 2px;
  }
  .qr span.on {
    background: #15163a;
  }
  .scan {
    position: absolute;
    left: 0;
    right: 0;
    top: 0;
    height: 3px;
    background: var(--sys-green);
    box-shadow: 0 0 14px var(--sys-green);
    animation: scan 2.2s ease-in-out infinite alternate;
  }
  @keyframes scan {
    to {
      top: calc(100% - 3px);
    }
  }
  .pair {
    display: grid;
    gap: 6px;
    color: white;
  }
  .pair strong {
    font-size: 30px;
    letter-spacing: 0.08em;
  }
  .friends {
    display: grid;
    justify-items: center;
    gap: 16px;
    padding: 26px 0 6px;
  }
  .avatars {
    display: flex;
  }
  .av {
    display: grid;
    place-items: center;
    width: 52px;
    height: 52px;
    margin-left: -12px;
    border-radius: 50%;
    border: 3px solid rgb(0 0 0 / 0.25);
    color: white;
    font-weight: 800;
    font-size: 20px;
  }
  .av:first-child {
    margin-left: 0;
  }
  .rec {
    display: flex;
    align-items: center;
    gap: 12px;
    width: 340px;
    padding: 10px 14px 10px 10px;
    border-radius: 16px;
    background: rgb(255 255 255 / 0.12);
    box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.16);
    color: white;
    transition: transform var(--dur-slow, 400ms) cubic-bezier(0.2, 0.8, 0.2, 1.2);
  }
  .rec.pop {
    transform: scale(1.03);
  }
  .rec-art {
    width: 42px;
    flex: none;
    border-radius: 8px;
    overflow: hidden;
  }
  .rec-text {
    display: grid;
    flex: 1;
    min-width: 0;
    font-size: 13px;
  }
  .rec-text span {
    opacity: 0.8;
  }
  @media (prefers-reduced-motion: reduce) {
    .wire i,
    .scan {
      animation: none;
    }
  }
  .where {
    display: flex;
    gap: 12px;
    width: 420px;
    margin: 24px auto 4px;
    padding: 12px;
    border-radius: 18px;
    background: rgb(0 0 0 / 0.25);
    box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.12);
    color: white;
    font-size: 12.5px;
  }
  .w-side {
    display: grid;
    gap: 2px;
    width: 150px;
    flex: none;
  }
  .w-row {
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 7px 9px;
    border-radius: 9px;
    opacity: 0.65;
  }
  .w-row.hit {
    opacity: 1;
    font-weight: 700;
    background: rgb(255 255 255 / 0.16);
    box-shadow: 0 0 0 2px var(--sys-blue);
    animation: hit 1.6s ease-in-out infinite;
  }
  @keyframes hit {
    50% {
      box-shadow: 0 0 0 4px rgb(10 132 255 / 0.45);
    }
  }
  .w-pane {
    display: grid;
    align-content: start;
    gap: 8px;
    flex: 1;
    min-width: 0;
  }
  .w-title {
    font-weight: 800;
    font-size: 15px;
  }
  .w-card {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    padding: 9px 10px;
    border-radius: 10px;
    background: rgb(255 255 255 / 0.1);
  }
  .w-switch {
    position: relative;
    width: 32px;
    height: 19px;
    flex: none;
    border-radius: 10px;
    background: rgb(255 255 255 / 0.25);
    transition: background 300ms ease;
  }
  .w-switch i {
    position: absolute;
    top: 2px;
    left: 2px;
    width: 15px;
    height: 15px;
    border-radius: 50%;
    background: white;
    transition: transform 300ms ease;
  }
  .w-switch.on {
    background: var(--sys-green);
  }
  .w-switch.on i {
    transform: translateX(13px);
  }
  .w-btn {
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 6px;
    padding: 8px;
    border-radius: 10px;
    background: white;
    color: #15163a;
    font-weight: 700;
    opacity: 0;
    transform: translateY(6px);
    transition:
      opacity 300ms ease,
      transform 300ms ease;
  }
  .w-btn.alt {
    background: #5865f2;
    color: white;
  }
  .w-btn.show {
    opacity: 1;
    transform: none;
  }
  @media (prefers-reduced-motion: reduce) {
    .w-row.hit {
      animation: none;
    }
  }
</style>
