<script lang="ts">
  import Badge from '$lib/ds/components/Badge.svelte';
  import Button from '$lib/ds/components/Button.svelte';
  import Card from '$lib/ds/components/Card.svelte';
  import Chip from '$lib/ds/components/Chip.svelte';
  import EmptyState from '$lib/ds/components/EmptyState.svelte';
  import Group from '$lib/ds/components/Group.svelte';
  import Icon, { icons } from '$lib/ds/components/Icon.svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import IconSquare from '$lib/ds/components/IconSquare.svelte';
  import Kbd from '$lib/ds/components/Kbd.svelte';
  import ListRow from '$lib/ds/components/ListRow.svelte';
  import ProgressBar from '$lib/ds/components/ProgressBar.svelte';
  import ProgressRing from '$lib/ds/components/ProgressRing.svelte';
  import SearchField from '$lib/ds/components/SearchField.svelte';
  import Segmented from '$lib/ds/components/Segmented.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import Slider from '$lib/ds/components/Slider.svelte';
  import Tabs from '$lib/ds/components/Tabs.svelte';
  import TextField from '$lib/ds/components/TextField.svelte';
  import Toggle from '$lib/ds/components/Toggle.svelte';
  import { contextMenu } from '$lib/ds/components/contextmenu.svelte';
  import { tooltip } from '$lib/ds/components/tooltip.svelte';
  import CrescentO from '$lib/ds/brand/CrescentO.svelte';
  import Wordmark from '$lib/ds/brand/Wordmark.svelte';
  import { palettes } from '$lib/ds/tokens/palettes.ts';
  import { radius, shadow, space, system, type } from '$lib/ds/tokens/tokens.ts';
  import ContinueCard from '$lib/components/ContinueCard.svelte';
  import Page from '$lib/components/Page.svelte';
  import PosterCard from '$lib/components/PosterCard.svelte';
  import { keys } from '$lib/keys/scopes.svelte';
  import { findTitle } from '$lib/mock/data';
  import PaletteCard from '$lib/settings/PaletteCard.svelte';
  import { settings } from '$lib/settings/settings.svelte';
  import { ui } from '$lib/stores/ui.svelte';

  /** Every design-system piece in the current theme (plan §2.11). Debug builds and `vite dev` only. */
  const enabled = import.meta.env.DEV || import.meta.env.TAURI_ENV_DEBUG === 'true';
  let seg = $state('one');
  let tab = $state('a');
  let on = $state(true);
  let level = $state(0.6);
  let text = $state('');
  let q = $state('');
  let sheet = $state(false);
</script>

{#if !enabled}
  <Page title="Design system">
    <EmptyState
      icon="lock"
      title="Debug builds only"
      message="The design system page is hidden in release builds."
    />
  </Page>
{:else}
  <Page
    title="Design system"
    eyebrow="Developer"
    subtitle="Tokens and primitives in the current theme. Switch theme and palette in the toolbar or Settings."
  >
    {#snippet actions()}
      <Segmented
        label="Theme"
        size="sm"
        value={settings.value.themeMode}
        onchange={(v) => settings.set('themeMode', v)}
        options={[
          { value: 'light', label: 'Light' },
          { value: 'dark', label: 'Dark' },
          { value: 'system', label: 'System' },
        ]}
      />
    {/snippet}

    <section class="sec">
      <h2 class="t-title3">Brand</h2>
      <div class="row">
        <CrescentO size={72} />
        <CrescentO size={72} tile={false} moon="var(--color-text)" />
        <span style:color="var(--color-text)"><Wordmark height={36} /></span>
      </div>
    </section>

    <section class="sec">
      <h2 class="t-title3">Palettes</h2>
      <div class="pal">
        {#each palettes as def (def.id)}
          <div class="pair">
            <PaletteCard
              {def}
              scheme="light"
              selected={settings.value.lightPalette === def.id}
              onselect={() => settings.set('lightPalette', def.id)}
            />
            <PaletteCard
              {def}
              scheme="dark"
              selected={settings.value.darkPalette === def.id}
              onselect={() => settings.set('darkPalette', def.id)}
            />
          </div>
        {/each}
      </div>
      <div class="row">
        {#each ['manga', 'anime', 'movies'] as m (m)}
          <span class="swatch" style:background="var(--mode-{m})">{m}</span>
        {/each}
        {#each Object.keys(system) as c (c)}
          <span class="dot" style:background="var(--sys-{c})" use:tooltip={c}></span>
        {/each}
      </div>
    </section>

    <section class="sec">
      <h2 class="t-title3">Type</h2>
      {#each Object.entries(type) as [name, [size, , weight]] (name)}
        <div class="type">
          <span class="t-caption t-3">{name} · {size}/{weight}</span><span class="t-{name}">
            Your nights, in one ring 夜輪
          </span>
        </div>
      {/each}
    </section>

    <section class="sec two">
      <div>
        <h2 class="t-title3">Space</h2>
        {#each Object.entries(space).slice(1) as [k, v] (k)}
          <div class="space"><span class="t-caption t-3">{k} · {v}px</span><i style:width="{v}px"></i></div>
        {/each}
      </div>
      <div>
        <h2 class="t-title3">Radius and elevation</h2>
        <div class="row wrap">
          {#each Object.entries(radius) as [k, v] (k)}
            <div class="rad" style:border-radius="{Math.min(v, 40)}px"><span>{k}</span></div>
          {/each}
        </div>
        <div class="row wrap">
          {#each Object.keys(shadow) as k (k)}
            <div class="elev" style:box-shadow="var(--shadow-{k})"><span>{k}</span></div>
          {/each}
        </div>
      </div>
    </section>

    <section class="sec">
      <h2 class="t-title3">Controls</h2>
      <div class="row wrap">
        <Button variant="primary" icon="play">Primary</Button>
        <Button variant="mode" icon="play">Mode</Button>
        <Button>Secondary</Button>
        <Button variant="ghost">Ghost</Button>
        <Button variant="danger" icon="trash">Danger</Button>
        <Button variant="primary" loading>Loading</Button>
        <Button variant="primary" disabled>Disabled</Button>
        <Button size="sm">Small</Button>
        <Button size="lg" variant="primary">Large</Button>
      </div>
      <div class="row wrap">
        <IconButton icon="search" label="Search" shortcut="Mod+F" />
        <IconButton icon="bookmark" label="Bookmark" active />
        <IconButton icon="download" label="Downloads" badge={3} />
        <IconButton icon="updates" label="Updates" badge />
        <IconButton icon="more" label="More" variant="filled" />
        <Segmented
          label="Demo"
          bind:value={seg}
          options={[
            { value: 'one', label: 'Grid', icon: 'grid' },
            { value: 'two', label: 'List', icon: 'list' },
            { value: 'three', label: 'Compact' },
          ]}
        />
        <Toggle label="Demo" bind:checked={on} />
        <div style:width="200px">
          <Slider label="Demo" bind:value={level} format={(v) => `${Math.round(v * 100)}%`} />
        </div>
      </div>
      <div class="row wrap">
        <Chip selected>Selected</Chip>
        <Chip onclick={() => {}}>Action</Chip>
        <Chip icon="clock">Static</Chip>
        <Badge>3 new</Badge>
        <Badge tone="mode">Airing</Badge>
        <Badge tone="neutral">Finished</Badge>
        <Badge tone="success">Synced</Badge>
        <Badge tone="danger">Failed</Badge>
        <Kbd combo="Mod+K" />
        <Kbd combo="Shift+Mod+P" />
      </div>
      <div class="grid3">
        <TextField
          label="Add-on URL"
          placeholder="https://…/manifest.json"
          hint="Stremio add-on manifest"
          bind:value={text}
        />
        <div><span class="t-footnote t-2">Search</span><SearchField bind:value={q} /></div>
        <div>
          <span class="t-footnote t-2">Progress</span><ProgressBar value={level} />
          <div class="row">
            <ProgressRing value={level} /><ProgressRing value={0} indeterminate size={24} stroke={2.5} />
          </div>
        </div>
      </div>
      <Tabs
        label="Demo"
        bind:value={tab}
        tabs={[
          { value: 'a', label: 'Episodes', count: 28 },
          { value: 'b', label: 'Cast' },
          { value: 'c', label: 'Relations' },
          { value: 'd', label: 'Details' },
        ]}
      />
    </section>

    <section class="sec">
      <h2 class="t-title3">Surfaces and overlays</h2>
      <div class="row wrap">
        <Button onclick={() => (sheet = true)}>Open sheet</Button>
        <Button
          onclick={() =>
            ui.toast({
              title: 'Marked watched',
              detail: 'Caminandes · E2',
              tone: 'success',
              action: { label: 'Undo', run: () => {} },
            })}
        >
          Toast
        </Button>
        <Button onclick={() => (ui.whatsNewOpen = true)}>What's new</Button>
        <Button onclick={() => (ui.updateOpen = true)}>Update sheet</Button>
        <Button onclick={() => ui.openPalette()}>Command palette</Button>
        <span
          class="ctx"
          use:contextMenu={[
            { label: 'Open', icon: 'forward', run: () => {} },
            { label: 'Copy link', icon: 'link', shortcut: 'Mod+C', run: () => {} },
            { separator: true },
            { label: 'Remove', icon: 'trash', danger: true, run: () => {} },
          ]}
        >
          Right-click me
        </span>
      </div>
      <div class="grid3">
        <Card>
          <strong>Card</strong>
          <p class="t-footnote t-2">The theme's card colour, 18 px corners.</p>
        </Card>
        <Card interactive>
          <strong>Interactive card</strong>
          <p class="t-footnote t-2">Lifts on hover.</p>
        </Card>
        <Card padding={12}>
          <div class="sk">
            <Skeleton ratio="16 / 9" radius="12px" /><Skeleton width="70%" /><Skeleton
              width="40%"
              height="11px"
            />
          </div>
        </Card>
      </div>
      <div class="grid3">
        <Group header="Grouped list" footer="A footer explains the group.">
          <ListRow title="Appearance" icon="palette" color="indigo" chevron href="/settings/appearance" />
          <ListRow title="Notifications" subtitle="New chapters and episodes" icon="updates" color="red">
            {#snippet trailing()}<Toggle label="n" checked />{/snippet}
          </ListRow>
          <ListRow title="Storage" icon="storage" color="gray">
            {#snippet trailing()}28.4 GB{/snippet}
          </ListRow>
        </Group>
        <div class="row" style:align-items="flex-start">
          <PosterCard item={findTitle('witch-hat')!} width={150} subtitle="Ch. 75 of 78" showProgress />
          <ContinueCard item={findTitle('frieren')!} width={260} />
        </div>
      </div>
      <Card>
        <EmptyState icon="popcorn" title="Empty state" message="Every empty state offers a next step.">
          {#snippet actions()}<Button variant="primary">Next step</Button>{/snippet}
        </EmptyState>
      </Card>
    </section>

    <section class="sec">
      <h2 class="t-title3">Icon squares and icons</h2>
      <div class="row wrap">
        {#each Object.keys(system) as c (c)}<IconSquare icon="star" color={c} />{/each}
      </div>
      <div class="icons">
        {#each Object.keys(icons) as name (name)}
          <span class="ic" use:tooltip={name}><Icon {name} size={20} /></span>
        {/each}
      </div>
      <p class="t-footnote t-3">Active key scopes: {keys.active.join(' › ')}</p>
    </section>
  </Page>

  <Sheet bind:open={sheet} label="Demo sheet">
    <h2 class="t-title3">A sheet</h2>
    <p class="t-2" style:margin="8px 0 20px">Escape or a click outside closes it. Focus stays inside.</p>
    <div class="row" style:justify-content="flex-end">
      <Button variant="ghost" onclick={() => (sheet = false)}>Cancel</Button><Button
        variant="primary"
        onclick={() => (sheet = false)}
      >
        Done
      </Button>
    </div>
  </Sheet>
{/if}

<style>
  .sec {
    display: flex;
    flex-direction: column;
    gap: 16px;
    padding-bottom: 28px;
    border-bottom: 0.5px solid var(--color-separator);
  }
  .two {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 32px;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 12px;
  }
  .wrap {
    flex-wrap: wrap;
  }
  .pal {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(250px, 1fr));
    gap: 18px;
  }
  .pair {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 10px;
  }
  .swatch {
    padding: 6px 12px;
    border-radius: 8px;
    color: #fff;
    font-size: 12px;
    font-weight: 700;
    text-transform: capitalize;
  }
  .dot {
    width: 22px;
    height: 22px;
    border-radius: 50%;
  }
  .type {
    display: grid;
    grid-template-columns: 140px 1fr;
    align-items: baseline;
    gap: 12px;
  }
  .space {
    display: grid;
    grid-template-columns: 80px 1fr;
    align-items: center;
    gap: 12px;
    height: 20px;
  }
  .space i {
    height: 8px;
    border-radius: 2px;
    background: var(--color-primary);
  }
  .rad,
  .elev {
    display: grid;
    place-items: end start;
    width: 72px;
    height: 56px;
    padding: 6px 8px;
    background: var(--color-card);
    box-shadow: 0 0 0 0.5px var(--color-separator);
    font-size: 11px;
    color: var(--color-text-2);
  }
  .elev {
    border-radius: 12px;
    margin: 6px 0;
  }
  .grid3 {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(260px, 1fr));
    gap: 16px;
  }
  .sk {
    display: flex;
    flex-direction: column;
    gap: 8px;
  }
  .ctx {
    padding: 8px 14px;
    border-radius: 10px;
    border: 1px dashed var(--color-separator);
    font-size: 13px;
    color: var(--color-text-2);
  }
  .icons {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
  }
  .ic {
    display: grid;
    place-items: center;
    width: 36px;
    height: 36px;
    border-radius: 8px;
    background: var(--color-fill);
  }
</style>
