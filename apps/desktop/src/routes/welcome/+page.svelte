<script lang="ts">
  import { goto } from '$app/navigation';
  import CrescentO from '$lib/ds/brand/CrescentO.svelte';
  import Wordmark from '$lib/ds/brand/Wordmark.svelte';
  import Artwork from '$lib/ds/components/Artwork.svelte';
  import Button from '$lib/ds/components/Button.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import IconSquare from '$lib/ds/components/IconSquare.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import { reducedMotion, slide } from '$lib/ds/components/motion';
  import { palettes } from '$lib/ds/tokens/palettes.ts';
  import Choice from '$lib/components/Choice.svelte';
  import FindRepositories from '$lib/components/FindRepositories.svelte';
  import { keys } from '$lib/keys/scopes.svelte';
  import { modes } from '$lib/nav';
  import { isMac, platform } from '$lib/platform';
  import PaletteCard from '$lib/settings/PaletteCard.svelte';
  import { settings } from '$lib/settings/settings.svelte';
  import Backdrop from '$lib/sheets/Backdrop.svelte';
  import PageDots from '$lib/sheets/PageDots.svelte';
  import WindowControls from '$lib/shell/WindowControls.svelte';
  import { ui } from '$lib/stores/ui.svelte';
  import { latestRelease } from '$lib/whatsnew/releases';
  import { api } from '$lib/api';
  import type { RestoreSummary } from '$lib/api/types';
  import RestoreFlow from '$lib/manga/RestoreFlow.svelte';
  import { plural } from '$lib/manga/format';
  import TrackerLogin from '$lib/tracking/TrackerLogin.svelte';
  import TrackerMark from '$lib/tracking/TrackerMark.svelte';
  import { trackingApi, type TrackerInfo } from '$lib/tracking';

  /**
   * First run (plan §1.9), in the style of the iOS onboarding and showcase: welcome, modes, look, library,
   * trackers, done. Every step is skippable; choices apply live.
   */
  const steps = ['welcome', 'modes', 'look', 'library', 'sources', 'track', 'done'] as const;
  let index = $state(0);
  let dir = $state(1);
  let tick = $state(0);
  let source = $state<'backup' | 'folder' | 'fresh' | ''>('');
  // Real tracker accounts and logins (the same sheet as Settings › Tracking).
  let accounts = $state<TrackerInfo[]>([]);
  let loggingIn = $state<TrackerInfo | null>(null);
  const loadAccounts = async () => {
    accounts = await trackingApi.accounts().catch(() => []);
  };
  $effect(() => {
    void loadAccounts();
    const offs = [
      trackingApi.onChanged(() => void loadAccounts()),
      trackingApi.onLogin(() => void loadAccounts()),
    ];
    return () => offs.forEach((o) => void o.then((f) => f()));
  });
  const connected = $derived(accounts.filter((a) => a.loggedIn).map((a) => a.tracker));
  let importPath = $state<string | null>(null);
  let restored = $state<RestoreSummary | null>(null);
  let repoCount = $state(0);

  $effect(() => {
    void api
      .repos()
      .then((r) => (repoCount = r.length))
      .catch(() => {});
  });

  async function pickBackup() {
    const p = await api.pickFile('Restore from backup', ['tachibk', 'gz']);
    if (p) importPath = p;
  }

  const step = $derived(steps[index]!);
  const tints: Record<(typeof steps)[number], string> = {
    welcome: '#FFC27A',
    modes: 'var(--mode-anime)',
    look: 'var(--color-primary)',
    library: 'var(--sys-green)',
    sources: 'var(--mode-manga)',
    track: 'var(--sys-teal)',
    done: '#FFC27A',
  };

  $effect(() => {
    if (reducedMotion()) return;
    const id = setInterval(() => (tick += 1), 1800);
    return () => clearInterval(id);
  });

  function go(i: number) {
    dir = i > index ? 1 : -1;
    index = Math.max(0, Math.min(steps.length - 1, i));
  }

  function finish(to = '/') {
    settings.update({ onboarded: true, seenRelease: latestRelease.id });
    void goto(to, { replaceState: true });
  }

  $effect(() =>
    keys.push(
      'welcome',
      importPath
        ? []
        : [
            { combo: 'Enter', run: () => (index < steps.length - 1 ? go(index + 1) : finish()) },
            { combo: 'ArrowRight', run: () => go(index + 1) },
            { combo: 'ArrowLeft', run: () => go(index - 1) },
          ],
    ),
  );

  function toggleMode(id: (typeof modes)[number]['id']) {
    const next = { ...settings.value.enabledModes, [id]: !settings.value.enabledModes[id] };
    if (!Object.values(next).some(Boolean)) return;
    settings.set('enabledModes', next);
  }

  const features = [
    {
      icon: 'layers',
      color: 'indigo',
      title: 'Manga, anime, movies & TV',
      detail: 'Three modes that share one calm layout.',
    },
    {
      icon: 'refresh',
      color: 'teal',
      title: 'Tracking that keeps up',
      detail: 'AniList, MyAnimeList, Trakt and Simkl, two-way.',
    },
    {
      icon: 'cloud',
      color: 'green',
      title: 'Brings your phone along',
      detail: 'Backups and the sync folder you already use.',
    },
  ];
  // The browser-login trackers first; the rest are one tap away in Settings › Tracking.
  const featured = ['anilist', 'mal', 'trakt', 'simkl'];
  const trackers = $derived(
    featured.map((id) => accounts.find((a) => a.tracker === id)).filter((a): a is TrackerInfo => !!a),
  );
  const kindsLine = (t: TrackerInfo) =>
    [
      t.kinds.includes('manga') ? 'Manga' : null,
      t.kinds.includes('anime') ? 'Anime' : null,
      t.kinds.includes('tv') ? 'Movies & TV' : null,
    ]
      .filter(Boolean)
      .join(', ');
  const quickPalettes = palettes.filter((p) =>
    ['yorin', 'tachiyomi', 'springAndDusk', 'tokyoNight', 'tako', 'lime'].includes(p.id),
  );
</script>

<div class="welcome" style:--tint={tints[step]}>
  <Backdrop tint={tints[step]} {tick} intensity={step === 'welcome' || step === 'done' ? 1.2 : 0.9} />

  <header class="top" data-tauri-drag-region class:mac={isMac}>
    {#if index > 0 && step !== 'done'}
      <button type="button" class="link" onclick={() => go(index - 1)}>
        <Icon name="back" size={15} stroke={2.4} /> Back
      </button>
    {/if}
    <span class="spacer" data-tauri-drag-region></span>
    {#if index > 0 && step !== 'done'}
      <button type="button" class="link" onclick={() => finish()}>Skip setup</button>
    {/if}
    {#if platform !== 'macos'}<WindowControls />{/if}
  </header>

  <main class="stage">
    {#key step}
      <div class="step" in:slide={{ x: 48 * dir }}>
        {#if step === 'welcome'}
          <div class="art" aria-hidden="true">
            {#each [-2, -1, 1, 2] as s, i (s)}
              <div
                class="fan"
                style:--a="{s * 9 + (tick % 2 ? 1.5 : -1.5) * Math.sign(s)}deg"
                style:--x="{s * 74}px"
                style:--y="{Math.abs(s) * 16 + 10}px"
                style:--d="{i * 70}ms"
              >
                <Artwork seed={['dungeon-meshi', 'frieren', 'perfect-days', 'witch-hat'][i]!} />
              </div>
            {/each}
            <div class="mark"><CrescentO size={124} glow /></div>
          </div>
          <div class="hello">
            <span class="t-title3 t-2">Welcome to</span>
            <span class="wm"><Wordmark height={52} /></span>
            <span class="tag">Your nights, in one ring.</span>
            <span class="jp">夜輪 · YOH-rin</span>
          </div>
          <ul class="features">
            {#each features as f, i (f.title)}
              <li style:animation-delay="{350 + i * 120}ms">
                <IconSquare icon={f.icon} color={f.color} size={36} />
                <div><strong>{f.title}</strong><span>{f.detail}</span></div>
              </li>
            {/each}
          </ul>
        {:else if step === 'modes'}
          <div class="head">
            <span class="hero-sym" style:--c="var(--mode-anime)">
              <Icon name="layers" size={36} stroke={2} />
            </span>
            <h1 class="t-title1">What do you want here?</h1>
            <p class="t-2">Pick the modes you use. You can change this any time in Settings.</p>
          </div>
          <div class="choices">
            {#each modes as m (m.id)}
              <Choice
                title={m.label}
                detail={m.id === 'manga'
                  ? 'Read from your sources, offline too'
                  : m.id === 'anime'
                    ? 'Episodes, schedules and skip intro'
                    : 'Shows and films through Stremio add-ons'}
                icon={m.id}
                color="var(--mode-{m.id})"
                accessory={settings.value.enabledModes[m.id] ? 'checked' : 'unchecked'}
                onclick={() => toggleMode(m.id)}
              />
            {/each}
          </div>
        {:else if step === 'look'}
          <div class="head">
            <span class="hero-sym"><Icon name="palette" size={36} stroke={2} /></span>
            <h1 class="t-title1">Make it yours</h1>
            <p class="t-2">
              Every palette from the phone apps came along. This is a preview; it changes as you pick.
            </p>
          </div>
          <Segmented
            label="Theme"
            value={settings.value.themeMode}
            onchange={(v) => settings.set('themeMode', v)}
            options={[
              { value: 'system', label: 'System', icon: 'monitor' },
              { value: 'light', label: 'Light', icon: 'sun' },
              { value: 'dark', label: 'Dark', icon: 'moon' },
            ]}
          />
          <div class="pgrid">
            {#each quickPalettes as def (def.id)}
              <PaletteCard
                {def}
                scheme={settings.scheme}
                selected={(settings.scheme === 'dark'
                  ? settings.value.darkPalette
                  : settings.value.lightPalette) === def.id}
                onselect={() => settings.update({ lightPalette: def.id, darkPalette: def.id })}
              />
            {/each}
          </div>
          <p class="t-footnote t-3">Seven more in Settings › Appearance.</p>
        {:else if step === 'library'}
          <div class="head">
            {#if !importPath}
              <span class="hero-sym" style:--c="var(--sys-green)">
                <Icon name="library" size={36} stroke={2} />
              </span>
            {/if}
            <h1 class="t-title1">Bring your library</h1>
            <p class="t-2">Pick up where your phone left off, or start with a clean shelf.</p>
          </div>
          {#if importPath}
            <div class="restore">
              <RestoreFlow
                compact
                path={importPath}
                oncancel={() => (importPath = null)}
                onpick={pickBackup}
                ondone={(sum) => {
                  importPath = null;
                  restored = sum;
                  source = 'backup';
                  go(index + 1);
                }}
              />
            </div>
          {:else}
            <div class="choices">
              <Choice
                title="Import a backup"
                detail={restored
                  ? `Restored ${plural(restored.mangas, 'title')}`
                  : 'A .tachibk from Yorin, Mihon or Aniyomi'}
                icon="upload"
                color="var(--sys-blue)"
                accessory={source === 'backup' ? 'checked' : 'chevron'}
                onclick={pickBackup}
              />
              <Choice
                title="Use a sync folder"
                detail="iCloud Drive, Dropbox, OneDrive or Syncthing"
                icon="cloud"
                color="var(--sys-cyan)"
                accessory={source === 'folder' ? 'checked' : 'chevron'}
                onclick={() => {
                  source = 'folder';
                  ui.toast({
                    title: 'Sync folder after setup',
                    detail: 'Pick it in Settings › Sync & Backup; your phones sync through it.',
                  });
                }}
              />
              <Choice
                title="Start fresh"
                detail="Add titles from Discover and your sources"
                icon="sparkles"
                color="var(--sys-orange)"
                accessory={source === 'fresh' ? 'checked' : 'chevron'}
                onclick={() => {
                  source = 'fresh';
                  go(index + 1);
                }}
              />
            </div>
          {/if}
        {:else if step === 'sources'}
          <div class="head">
            <span class="hero-sym" style:--c="var(--mode-manga)">
              <Icon name="puzzle" size={36} stroke={2} />
            </span>
            <h1 class="t-title1">Add some sources</h1>
            <p class="t-2">
              Manga comes from extensions. Yorin installs only the ones you pick, and checks each one before
              it runs.
            </p>
          </div>
          <div class="choices">
            <Choice
              title="Add a repository"
              detail={repoCount
                ? `${repoCount} added. Install sources any time from Library › Sources`
                : 'No extension repositories yet. Add one by pasting its URL.'}
              icon="globe"
              color="var(--mode-manga)"
              accessory="chevron"
              onclick={() => finish('/sources?tab=repos&add=1')}
            />
            {#if !repoCount}<FindRepositories />{/if}
            <Choice
              title="Later"
              detail="Add one any time in Library › Sources › Repos"
              icon="forward"
              color="var(--sys-indigo)"
              accessory="chevron"
              onclick={() => go(index + 1)}
            />
          </div>
        {:else if step === 'track'}
          <div class="head">
            <span class="hero-sym" style:--c="var(--sys-teal)">
              <Icon name="refresh" size={36} stroke={2} />
            </span>
            <h1 class="t-title1">Keep your trackers in step</h1>
            <p class="t-2">Optional. Yorin only moves progress forward, and asks when a tracker is ahead.</p>
          </div>
          <div class="trackers">
            {#each trackers as t (t.tracker)}
              <div class="tracker">
                <TrackerMark tracker={t.tracker} short={t.short} color={t.color} size={38} />
                <span class="tt"><strong>{t.name}</strong><span>{kindsLine(t)}</span></span>
                {#if t.loggedIn}
                  <span class="ok">
                    <Icon name="check" size={14} stroke={3} />
                    {t.username ?? 'Connected'}
                  </span>
                {:else}
                  <Button
                    size="sm"
                    variant="secondary"
                    disabled={!t.configured}
                    onclick={() => (loggingIn = t)}
                  >
                    Connect
                  </Button>
                {/if}
              </div>
            {/each}
          </div>
          <p class="t-footnote t-3">
            Sign-ins open in your browser and come back to Yorin by themselves. Tokens stay in the system
            keychain. Kitsu and MangaUpdates are in Settings › Tracking.
          </p>
        {:else}
          <div class="done">
            <span class="seal"><Icon name="verified" size={44} stroke={1.8} /></span>
            <h1 class="t-title1">You're all set</h1>
            <p class="t-2">
              Press <kbd>{isMac ? '⌘' : 'Ctrl'} K</kbd> any time to jump to a title, a page or a setting.
            </p>
            <div class="summary">
              {#each modes.filter((m) => settings.value.enabledModes[m.id]) as m (m.id)}
                <span class="pill" style:--c="var(--mode-{m.id})">
                  <Icon name={m.id} size={14} stroke={2.2} />
                  {m.label}
                </span>
              {/each}
            </div>
          </div>
        {/if}
      </div>
    {/key}
  </main>

  <footer class="bottom">
    <PageDots count={steps.length} {index} onselect={go} />
    {#if step === 'welcome'}
      <Button variant="primary" size="lg" onclick={() => go(1)}>Get started</Button>
    {:else if step === 'done'}
      <Button variant="primary" size="lg" icon="rocket" onclick={() => finish()}>Start using Yorin</Button>
    {:else if step === 'track' && connected.length === 0}
      <Button variant="primary" size="lg" onclick={() => go(index + 1)}>Skip for now</Button>
    {:else}
      <Button variant="primary" size="lg" onclick={() => go(index + 1)}>Continue</Button>
    {/if}
  </footer>
</div>

<TrackerLogin tracker={loggingIn} onclose={() => (loggingIn = null)} onloggedin={() => void loadAccounts()} />

<style>
  .welcome {
    position: relative;
    height: 100vh;
    display: flex;
    flex-direction: column;
    background: var(--color-bg);
    overflow: hidden;
    isolation: isolate;
  }
  .top {
    position: relative;
    height: var(--layout-titlebar);
    flex: none;
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 0 20px;
    --page-x-bar: 0px;
  }
  .top.mac {
    padding-left: 88px;
  }
  .spacer {
    flex: 1;
    align-self: stretch;
  }
  .link {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    height: 30px;
    padding: 0 10px;
    border: none;
    border-radius: 8px;
    background: none;
    color: var(--color-text-2);
    font-size: 13.5px;
    font-weight: 600;
  }
  .link:hover {
    background: var(--color-hover);
    color: var(--color-text);
  }
  .stage {
    position: relative;
    flex: 1;
    overflow-y: auto;
    display: grid;
  }
  .step {
    grid-area: 1 / 1;
    width: min(560px, calc(100% - 48px));
    margin: auto;
    padding: 12px 0 24px;
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 24px;
    text-align: center;
  }
  .art {
    position: relative;
    height: 230px;
    width: 100%;
    display: grid;
    place-items: center;
  }
  .fan {
    position: absolute;
    width: 104px;
    border-radius: var(--radius-md);
    box-shadow: var(--shadow-poster);
    transform: translate(var(--x), var(--y)) rotate(var(--a));
    transition: transform 1.8s var(--ease-in-out);
    animation: fan-in 0.9s var(--d) var(--ease-spring) both;
  }
  @keyframes fan-in {
    from {
      transform: translate(0, 30px) rotate(0) scale(0.8);
      opacity: 0;
    }
  }
  .mark {
    position: relative;
    z-index: 1;
    animation: yorin-float 5s ease-in-out infinite;
  }
  .hello {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 6px;
    animation: yorin-fade-up 0.7s 0.15s var(--ease-out) both;
  }
  .wm {
    color: var(--color-text);
    margin: 6px 0 4px;
  }
  .tag {
    font-size: 19px;
    font-weight: 500;
    font-style: italic;
    color: var(--color-accent-text);
  }
  .jp {
    font-family: var(--font-jp);
    font-size: 13px;
    letter-spacing: 0.12em;
    color: var(--color-text-3);
  }
  .features {
    list-style: none;
    margin: 0;
    padding: 0;
    display: flex;
    flex-direction: column;
    gap: 16px;
    text-align: left;
    width: 100%;
    max-width: 420px;
  }
  .features li {
    display: flex;
    gap: 14px;
    align-items: flex-start;
    animation: yorin-fade-up 0.6s var(--ease-spring) both;
  }
  .features div {
    display: flex;
    flex-direction: column;
  }
  .features span {
    font-size: 13.5px;
    color: var(--color-text-2);
  }
  .head {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 10px;
  }
  .hero-sym {
    --c: var(--color-primary);
    display: grid;
    place-items: center;
    width: 92px;
    height: 92px;
    margin: 6px 0 12px;
    border-radius: 50%;
    color: #fff;
    background: linear-gradient(180deg, color-mix(in srgb, var(--c) 78%, #fff), var(--c));
    box-shadow:
      0 0 0 12px color-mix(in srgb, var(--c) 18%, transparent),
      0 16px 32px -10px color-mix(in srgb, var(--c) 60%, transparent);
    animation: bounce 0.8s 0.2s var(--ease-spring) both;
  }
  @keyframes bounce {
    from {
      transform: scale(0.6);
      opacity: 0;
    }
  }
  .restore {
    width: min(540px, 100%);
    padding: 20px 22px;
    text-align: left;
    border-radius: var(--radius-xl);
    background: var(--color-bg);
    box-shadow:
      var(--shadow-2),
      0 0 0 0.5px var(--color-separator);
  }
  .choices,
  .trackers {
    width: 100%;
    display: flex;
    flex-direction: column;
    gap: 10px;
  }
  .pgrid {
    width: 100%;
    display: grid;
    grid-template-columns: repeat(3, 1fr);
    gap: 18px 14px;
    text-align: left;
  }
  .tracker {
    display: flex;
    align-items: center;
    gap: 14px;
    padding: 12px 14px;
    border-radius: 16px;
    background: var(--color-card);
    text-align: left;
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .tt {
    flex: 1;
    display: flex;
    flex-direction: column;
  }
  .tt span {
    font-size: 13px;
    color: var(--color-text-2);
  }
  .ok {
    display: flex;
    align-items: center;
    gap: 5px;
    color: var(--color-success);
    font-size: 13px;
    font-weight: 600;
  }
  .done {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 12px;
  }
  .seal {
    display: grid;
    place-items: center;
    width: 96px;
    height: 96px;
    margin-bottom: 10px;
    border-radius: 50%;
    background: #1e1f55;
    color: #ffc27a;
    box-shadow: 0 20px 40px -12px rgb(30 31 85 / 0.6);
    animation: bounce 0.8s var(--ease-spring) both;
  }
  kbd {
    font-family: inherit;
    font-weight: 700;
    padding: 1px 7px;
    border-radius: 6px;
    background: var(--color-fill);
  }
  .summary {
    display: flex;
    gap: 8px;
    margin-top: 8px;
  }
  .pill {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    height: 32px;
    padding: 0 12px;
    border-radius: 16px;
    background: color-mix(in srgb, var(--c) 14%, var(--color-card));
    color: var(--color-text);
    font-size: 13px;
    font-weight: 600;
  }
  .pill :global(.yorin-icon) {
    color: var(--c);
  }
  .bottom {
    position: relative;
    flex: none;
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 16px;
    padding: 12px 24px 32px;
  }
  .bottom :global(.btn) {
    min-width: 280px;
  }
</style>
