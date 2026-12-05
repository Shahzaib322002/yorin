<script lang="ts">
  import TrackingSettings from '$lib/tracking/TrackingSettings.svelte';
  import AccountSettings from '$lib/account/AccountSettings.svelte';
  import DownloadSettings from '$lib/downloads/DownloadSettings.svelte';
  import CategorySettings from '$lib/manga/CategorySettings.svelte';
  import MediaCategorySettings from '$lib/media/MediaCategorySettings.svelte';
  import { categoryLayouts } from '$lib/library/layout';
  import LibraryUpdateSettings from '$lib/manga/LibraryUpdateSettings.svelte';
  import NotificationSettings from '$lib/downloads/NotificationSettings.svelte';
  import SyncSettings from '$lib/downloads/SyncSettings.svelte';
  import TorBoxSettings from '$lib/media/TorBoxSettings.svelte';
  import TorrentSettings from '$lib/media/TorrentSettings.svelte';
  import { goto } from '$app/navigation';
  import { platform } from '$lib/platform';
  import CrescentO from '$lib/ds/brand/CrescentO.svelte';
  import Wordmark from '$lib/ds/brand/Wordmark.svelte';
  import Button from '$lib/ds/components/Button.svelte';
  import Group from '$lib/ds/components/Group.svelte';
  import IconSquare from '$lib/ds/components/IconSquare.svelte';
  import Kbd from '$lib/ds/components/Kbd.svelte';
  import ListRow from '$lib/ds/components/ListRow.svelte';
  import SearchField from '$lib/ds/components/SearchField.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Slider from '$lib/ds/components/Slider.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { palettes } from '$lib/ds/tokens/palettes.ts';
  import { settingsPages, type SettingsPageId } from '$lib/commands';
  import { api } from '$lib/api';
  import { appInfo, type AppInfo } from '$lib/ipc';
  import { searchSettings } from './search';
  import { modes } from '$lib/nav';
  import { ui } from '$lib/stores/ui.svelte';
  import { updater } from '$lib/updater/updater.svelte';
  import { backupUi } from '$lib/manga/stores.svelte';
  import AudioOutputSettings from './AudioOutputSettings.svelte';
  import AudioSettings from './AudioSettings.svelte';
  import SubtitlePreview from '$lib/player/SubtitlePreview.svelte';
  import SubtitleStyleControls from '$lib/player/SubtitleStyleControls.svelte';
  import PaletteCard from './PaletteCard.svelte';
  import { settings } from './settings.svelte';

  /** Settings as on iOS: grouped sections with coloured icons on the left, the section on the right. */
  let { section }: { section: SettingsPageId } = $props();
  const current = $derived(settingsPages.find((p) => p.id === section)!);
  let editing = $state<'light' | 'dark'>(settings.scheme);
  let find = $state('');
  let info = $state<AppInfo | null>(null);
  const hits = $derived(find.trim() ? searchSettings(settingsPages, find) : []);

  $effect(() => {
    if (section === 'about' && !info) void appInfo().then((i) => (info = i));
  });

  const playbackRows = [
    ['autoplay', 'Autoplay the next episode', 'play'],
    ['skipFiller', 'Skip filler when autoplaying', 'forward'],
    ['incognito', 'Incognito (no progress or history)', 'eye-off'],
  ] as const;
  const skipRows = [
    ['autoSkipOpening', 'Openings'],
    ['autoSkipEnding', 'Endings'],
    ['autoSkipRecap', 'Recaps'],
  ] as const;

  const groups: SettingsPageId[][] = [
    ['general', 'appearance'],
    ['library', 'reader', 'player', 'tracking'],
    ['downloads', 'notifications', 'account', 'sync'],
    ['keyboard', 'advanced', 'about'],
  ];

  const later: Partial<Record<SettingsPageId, { milestone: string; rows: [string, string][] }>> = {
    reader: {
      milestone: 'M1',
      rows: [
        ['Reading mode', 'Paged, right to left'],
        ['Page layout', 'Single'],
        ['Preload', '3 pages'],
      ],
    },
    advanced: {
      milestone: 'later',
      rows: [
        ['Network logs', 'Off'],
        ['Clear cover cache', '412 MB'],
        ['Reset onboarding', ''],
      ],
    },
  };
</script>

<div class="settings">
  <aside>
    <h1 class="t-title2">Settings</h1>
    <SearchField bind:value={find} placeholder="Find a setting" />
    <nav aria-label="Settings sections">
      {#if find.trim()}
        <ul>
          {#each hits as h (h.id)}
            {@const p = settingsPages.find((x) => x.id === h.id)!}
            <li>
              <a
                href="/settings/{p.id}{h.anchor ? `#${h.anchor}` : ''}"
                class:active={p.id === section}
                aria-current={p.id === section ? 'page' : undefined}
              >
                <IconSquare icon={p.icon} color={p.color} size={24} />
                <span class="hit">
                  <span>{p.label}</span>
                  {#if h.match}<small>{h.match}</small>{/if}
                </span>
              </a>
            </li>
          {:else}
            <li class="none t-footnote t-3">No setting matches “{find.trim()}”</li>
          {/each}
        </ul>
      {:else}
        {#each groups as group, gi (gi)}
          <ul>
            {#each group as id (id)}
              {@const p = settingsPages.find((x) => x.id === id)!}
              <li>
                <a
                  href="/settings/{p.id}"
                  class:active={p.id === section}
                  aria-current={p.id === section ? 'page' : undefined}
                >
                  <IconSquare icon={p.icon} color={p.color} size={24} />
                  <span>{p.label}</span>
                </a>
              </li>
            {/each}
          </ul>
        {/each}
      {/if}
    </nav>
  </aside>

  <section class="detail">
    <h2 class="t-title2">{current.label}</h2>

    {#if section === 'general'}
      <Group header="Modes" footer="Turning a mode off hides it everywhere. Your library stays.">
        {#each modes as m (m.id)}
          <ListRow title={m.label} icon={m.id} color="var(--mode-{m.id})">
            {#snippet trailing()}
              <Toggle
                label={m.label}
                checked={settings.value.enabledModes[m.id]}
                onchange={(v) => settings.set('enabledModes', { ...settings.value.enabledModes, [m.id]: v })}
              />
            {/snippet}
          </ListRow>
        {/each}
      </Group>
      <Group header="Language" footer="Only English ships until the strings settle (after M3).">
        <ListRow title="App language" icon="language" color="blue">
          {#snippet trailing()}
            <Segmented
              label="Language"
              size="sm"
              value={settings.value.language}
              onchange={(v) => settings.set('language', v)}
              options={[
                { value: 'system', label: 'System' },
                { value: 'en', label: 'English' },
              ]}
            />
          {/snippet}
        </ListRow>
      </Group>
      <Group header="Updates">
        <ListRow
          title="Check for updates automatically"
          subtitle="At launch and every 6 hours"
          icon="download"
          color="green"
        >
          {#snippet trailing()}<Toggle
              label="Check for updates"
              checked={settings.value.checkUpdates}
              onchange={(v) => settings.set('checkUpdates', v)}
            />{/snippet}
        </ListRow>
      </Group>
    {:else if section === 'appearance'}
      <Group header="Appearance">
        <ListRow title="Theme" icon="monitor" color="indigo">
          {#snippet trailing()}
            <Segmented
              label="Theme"
              size="sm"
              value={settings.value.themeMode}
              onchange={(v) => settings.set('themeMode', v)}
              options={[
                { value: 'system', label: 'System', icon: 'monitor' },
                { value: 'light', label: 'Light', icon: 'sun' },
                { value: 'dark', label: 'Dark', icon: 'moon' },
              ]}
            />
          {/snippet}
        </ListRow>
        <ListRow title="Pure black in dark mode" subtitle="For OLED screens" icon="moon" color="gray">
          {#snippet trailing()}<Toggle
              label="Pure black"
              checked={settings.value.pureBlack}
              onchange={(v) => settings.set('pureBlack', v)}
            />{/snippet}
        </ListRow>
        {#if platform === 'windows'}
          <ListRow title="Translucent sidebar" subtitle="Mica on Windows 11" icon="sidebar" color="cyan">
            {#snippet trailing()}<Toggle
                label="Translucent sidebar"
                checked={settings.value.translucency}
                onchange={(v) => settings.set('translucency', v)}
              />{/snippet}
          </ListRow>
        {/if}
      </Group>

      <section class="palettes">
        <div class="ph">
          <h3 class="t-overline">Palette</h3>
          <Segmented
            label="Editing"
            size="sm"
            bind:value={editing}
            options={[
              { value: 'light', label: 'Light', icon: 'sun' },
              { value: 'dark', label: 'Dark', icon: 'moon' },
            ]}
          />
        </div>
        <div class="pgrid">
          {#each palettes as def (def.id)}
            <PaletteCard
              {def}
              scheme={editing}
              black={editing === 'dark' && settings.value.pureBlack}
              selected={(editing === 'dark' ? settings.value.darkPalette : settings.value.lightPalette) ===
                def.id}
              onselect={() => settings.set(editing === 'dark' ? 'darkPalette' : 'lightPalette', def.id)}
            />
          {/each}
        </div>
        <p class="t-footnote t-2 pfoot">
          The twelve palettes from the phone apps, plus Moonlit / Night ring, the Yorin look. Light and dark
          can differ.
        </p>
      </section>

      <Group header="Text and layout">
        <ListRow title="Text size" icon="tag" color="orange">
          {#snippet trailing()}
            <div class="slider">
              <Slider
                label="Text size"
                min={0.9}
                max={1.3}
                step={0.05}
                value={settings.value.textScale}
                format={(v) => `${Math.round(v * 100)}%`}
                onchange={(v) => settings.set('textScale', v)}
              />
            </div>
          {/snippet}
        </ListRow>
        <ListRow title="Density" subtitle="Cover sizes in grids" icon="grid" color="teal">
          {#snippet trailing()}
            <Segmented
              label="Density"
              size="sm"
              value={settings.value.density}
              onchange={(v) => settings.set('density', v)}
              options={[
                { value: 'comfortable', label: 'Comfortable' },
                { value: 'cozy', label: 'Cozy' },
                { value: 'compact', label: 'Compact' },
              ]}
            />
          {/snippet}
        </ListRow>
        <ListRow
          title="Reduce motion"
          subtitle="Follows the system unless set here"
          icon="sparkles"
          color="purple"
        >
          {#snippet trailing()}
            <Segmented
              label="Reduce motion"
              size="sm"
              value={settings.value.reduceMotion}
              onchange={(v) => settings.set('reduceMotion', v)}
              options={[
                { value: 'system', label: 'System' },
                { value: 'on', label: 'Always' },
              ]}
            />
          {/snippet}
        </ListRow>
      </Group>
    {:else if section === 'tracking'}
      <TrackingSettings />
    {:else if section === 'downloads'}
      <DownloadSettings />
    {:else if section === 'notifications'}
      <NotificationSettings />
    {:else if section === 'account'}
      <AccountSettings />
    {:else if section === 'sync'}
      <Group
        header="Backup"
        footer="Backups are .tachibk files, the same format as Yorin on your phone, Mihon and Aniyomi. You can also drop one on the window."
      >
        <ListRow
          title="Restore from backup…"
          subtitle="Bring a library over from another device or app"
          icon="upload"
          color="blue"
        >
          {#snippet trailing()}
            <Button size="sm" variant="secondary" onclick={() => backupUi.openRestore()}>Choose file…</Button>
          {/snippet}
        </ListRow>
        <ListRow title="Create backup…" subtitle="Save your library to a file" icon="archive" color="cyan">
          {#snippet trailing()}
            <Button size="sm" variant="secondary" onclick={() => backupUi.openCreate()}>Create…</Button>
          {/snippet}
        </ListRow>
      </Group>
      <SyncSettings />
    {:else if section === 'keyboard'}
      <Group header="Shortcuts" footer="Remapping arrives later; every shortcut will be editable here.">
        {#each [['Search or jump to', 'Mod+K'], ['Home … Downloads', 'Mod+1'], ['Switch mode', 'Alt+1'], ['Settings', 'Mod+,'], ['Toggle sidebar', 'Mod+\\'], ['Light / dark', 'Shift+Mod+L'], ['All shortcuts', 'Shift+Mod+/']] as [label, combo] (label)}
          <ListRow title={label!}>{#snippet trailing()}<Kbd combo={combo!} />{/snippet}</ListRow>
        {/each}
      </Group>
    {:else if section === 'about'}
      <div class="about">
        <CrescentO size={96} glow />
        <div class="wm"><Wordmark height={30} /></div>
        <p class="t-2">Your nights, in one ring.</p>
        <p class="t-footnote t-3 tabular">
          Version {info?.version ?? '…'} · {info?.os ?? ''}
          {info?.arch ?? ''}{info?.debug ? ' · debug' : ''}
        </p>
      </div>
      <Group header="Updates">
        <ListRow
          title="Software update"
          subtitle={updater.state.kind === 'available'
            ? `Yorin ${updater.state.version} is available`
            : updater.state.kind === 'current'
              ? 'Yorin is up to date'
              : updater.state.kind === 'error'
                ? 'Last check failed'
                : 'Checks at launch and every 6 hours'}
          icon="download"
          color="green"
        >
          {#snippet trailing()}
            <Button
              size="sm"
              variant={updater.state.kind === 'available' ? 'primary' : 'secondary'}
              loading={updater.state.kind === 'checking'}
              onclick={() => {
                ui.updateOpen = true;
                if (updater.state.kind !== 'available') void updater.check();
              }}
            >
              {updater.state.kind === 'available' ? 'Update' : 'Check now'}
            </Button>
          {/snippet}
        </ListRow>
        <ListRow
          title="Channel"
          subtitle="Test builds come from the test release"
          icon="layers"
          color="indigo"
        >
          {#snippet trailing()}
            <Segmented
              label="Update channel"
              size="sm"
              value={settings.value.updateChannel}
              onchange={(v) => settings.set('updateChannel', v)}
              options={[
                { value: 'stable', label: 'Stable' },
                { value: 'beta', label: 'Beta' },
                { value: 'test', label: 'Test' },
              ]}
            />
          {/snippet}
        </ListRow>
        <ListRow
          title="What's new"
          icon="sparkles"
          color="pink"
          chevron
          onclick={() => (ui.whatsNewOpen = true)}
        />
        <ListRow
          title="Welcome screens"
          subtitle="See the first-run tour again"
          icon="rocket"
          color="orange"
          chevron
          onclick={() => goto('/welcome')}
        />
      </Group>
      <Group header="Community">
        <ListRow
          title="Discord"
          subtitle="Chat, help and news"
          icon="users"
          color="indigo"
          chevron
          onclick={() => void api.openExternal('https://discord.gg/T8rUAeHfu2')}
        />
        <ListRow
          title="GitHub"
          subtitle="Releases and source"
          icon="external"
          color="gray"
          chevron
          onclick={() => void api.openExternal('https://github.com/yorinapp/yorin')}
        />
      </Group>
      <Group
        header="Legal"
        footer="Yorin bundles Outfit and Zen Kaku Gothic New (SIL OFL 1.1) and Lucide icons (ISC). The full list is in THIRD_PARTY.md."
      >
        <ListRow
          title="Acknowledgements"
          icon="info"
          color="gray"
          chevron
          onclick={() =>
            ui.toast({
              title: 'Acknowledgements',
              detail: 'Fonts: OFL 1.1 · Icons: ISC · Tauri, Svelte: MIT/Apache-2.0',
            })}
        />
        <ListRow
          title="Reset all settings"
          icon="retry"
          color="red"
          onclick={() => {
            settings.reset();
            settings.set('onboarded', true);
            ui.toast({ title: 'Settings reset', tone: 'success' });
          }}
        />
      </Group>
    {:else if section === 'player'}
      <Group header="Playback" footer="Autoplay and its countdown apply to episodes only, never to movies.">
        {#each playbackRows as [key, title, icon] (key)}
          <ListRow {title} {icon} color="pink">
            {#snippet trailing()}<Toggle
                label={title}
                checked={settings.value.player[key]}
                onchange={(v) => settings.set('player', { ...settings.value.player, [key]: v })}
              />{/snippet}
          </ListRow>
        {/each}
      </Group>
      <AudioOutputSettings />
      <Group
        header="Skip automatically"
        footer="AniSkip and the source's own markers. The Skip pill shows either way."
      >
        {#each skipRows as [key, title] (key)}
          <ListRow {title} icon="forward" color="purple">
            {#snippet trailing()}<Toggle
                label={title}
                checked={settings.value.player[key]}
                onchange={(v) => settings.set('player', { ...settings.value.player, [key]: v })}
              />{/snippet}
          </ListRow>
        {/each}
      </Group>
      <Group
        header="Subtitle style"
        footer="Both players use it: drawn over the video for web playback, mpv's own renderer otherwise. The delay is set per playback in Audio & Subtitles."
      >
        <div class="subtitle-style">
          <SubtitlePreview style={settings.value.player.subtitles} />
          <SubtitleStyleControls
            style={settings.value.player.subtitles}
            onchange={(next) => settings.set('player', { ...settings.value.player, subtitles: next })}
          />
        </div>
      </Group>
      <AudioSettings />
      <TorrentSettings />
      <TorBoxSettings />
    {:else}
      {#if section === 'library'}
        <!-- The one switch on every platform (docs/english-titles.md): the library, title pages, history, updates,
             downloads, notifications, the reader and player, and AniList's cards. -->
        <Group
          header="Titles"
          footer="Anime and manga show their English name when AniList or MyAnimeList has one."
        >
          <ListRow title="English titles" icon="language" color="indigo">
            {#snippet trailing()}<Toggle
                label="English titles"
                checked={settings.value.englishTitles}
                onchange={(v) => settings.set('englishTitles', v)}
              />{/snippet}
          </ListRow>
        </Group>
        <Group
          header="Category layout"
          footer="Tabs: a row of tabs. Sections: every category one under the other, each one folds. Title only: just the category's name, with ← → or a two-finger swipe to switch. For all three libraries."
        >
          <ListRow title="Category layout" icon="layers" color="blue">
            {#snippet trailing()}<Segmented
                label="Category layout"
                size="sm"
                value={settings.value.categoryLayout}
                onchange={(v) => settings.set('categoryLayout', v)}
                options={categoryLayouts}
              />{/snippet}
          </ListRow>
        </Group>
        <CategorySettings />
        {#if settings.value.enabledModes.anime}<MediaCategorySettings section="anime" />{/if}
        {#if settings.value.enabledModes.movies}<MediaCategorySettings section="movies" />{/if}
        <LibraryUpdateSettings />
      {/if}
      {@const l = later[section]}
      {#if l}
        <Group
          header={current.label}
          footer="Arrives in {l.milestone}. Shown here so the layout can be judged."
        >
          {#each l.rows as [title, value] (title)}
            <ListRow {title} chevron>{#snippet trailing()}<span>{value}</span>{/snippet}</ListRow>
          {/each}
        </Group>
      {/if}
    {/if}
  </section>
</div>

<style>
  .subtitle-style {
    display: grid;
    gap: 18px;
    max-width: 560px;
    padding: 16px;
  }
  .settings {
    display: grid;
    grid-template-columns: 280px 1fr;
    min-height: 100vh;
  }
  aside {
    position: sticky;
    top: 0;
    align-self: start;
    height: 100vh;
    overflow-y: auto;
    display: flex;
    flex-direction: column;
    gap: 14px;
    padding: calc(var(--layout-titlebar) + 18px) 16px 24px var(--page-x);
    border-right: 0.5px solid var(--color-separator);
  }
  nav {
    display: flex;
    flex-direction: column;
    gap: 14px;
  }
  ul {
    list-style: none;
    margin: 0;
    padding: 0;
    display: flex;
    flex-direction: column;
    gap: 1px;
  }
  nav a {
    display: flex;
    align-items: center;
    gap: 11px;
    height: 36px;
    padding: 0 8px;
    border-radius: 9px;
    font-size: 14px;
    font-weight: 500;
    transition: background var(--dur-fast);
  }
  nav a:hover {
    background: var(--color-hover);
  }
  nav a.active {
    background: var(--color-primary);
    color: var(--color-on-primary);
  }
  .detail {
    padding: calc(var(--layout-titlebar) + 18px) var(--page-x) 64px;
    max-width: 820px;
    width: 100%;
    display: flex;
    flex-direction: column;
    gap: 28px;
    animation: yorin-fade-up var(--dur-page) var(--ease-out);
  }
  .palettes {
    display: flex;
    flex-direction: column;
    gap: 12px;
  }
  .ph {
    display: flex;
    justify-content: space-between;
    align-items: center;
    padding-left: 16px;
  }
  .pgrid {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(124px, 1fr));
    gap: 18px 14px;
    padding: 16px;
    border-radius: var(--radius-lg);
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-hairline);
  }
  .pfoot {
    padding-left: 16px;
  }
  .slider {
    width: 220px;
  }
  .about {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 8px;
    padding: 12px 0 4px;
    text-align: center;
  }
  .wm {
    color: var(--color-text);
    margin-top: 10px;
  }
  @media (max-width: 1100px) {
    .settings {
      grid-template-columns: 220px 1fr;
    }
  }
  .hit {
    display: flex;
    flex-direction: column;
    line-height: 1.2;
  }
  .hit small {
    font-size: 12px;
    color: var(--color-text-3);
  }
  .none {
    padding: 8px 10px;
  }
</style>
