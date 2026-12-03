import { goto } from '$app/navigation';
import type { ModeId } from '$lib/ds/tokens/tokens.ts';
import { downloads } from '$lib/downloads/store.svelte';
import { backupUi, library, mangaHref, updateJob } from '$lib/manga/stores.svelte';
import { kindStyle, mediaHref } from '$lib/media/format';
import { mediaLibrary } from '$lib/media/library.svelte';
import { leavesOnModeSwitch, modes, sections, subsections } from '$lib/nav';
import { settings } from '$lib/settings/settings.svelte';
import { ui } from '$lib/stores/ui.svelte';
import { updater } from '$lib/updater/updater.svelte';
import { libraryTitle } from '$lib/tracking/titles';

/** Everything the command palette can do (plan §1.3). Groups: Navigate, Library, Actions. */
export type Command = {
  id: string;
  group: 'Navigate' | 'Library' | 'Actions' | 'Settings';
  label: string;
  hint?: string;
  icon: string;
  shortcut?: string;
  keywords?: string;
  /** Library items show their real cover (null = none yet). */
  thumb?: string | null;
  run: (ctx: { goto: (href: string) => unknown }) => void;
};

export const settingsPages = [
  { id: 'general', label: 'General', icon: 'settings', color: 'gray' },
  { id: 'appearance', label: 'Appearance', icon: 'palette', color: 'indigo' },
  { id: 'library', label: 'Library', icon: 'library', color: 'green' },
  { id: 'reader', label: 'Reader', icon: 'manga', color: 'orange' },
  { id: 'player', label: 'Anime, Movies & TV', icon: 'play', color: 'pink' },
  { id: 'tracking', label: 'Tracking', icon: 'refresh', color: 'teal' },
  { id: 'downloads', label: 'Downloads', icon: 'downloads', color: 'blue' },
  { id: 'notifications', label: 'Notifications', icon: 'updates', color: 'red' },
  { id: 'account', label: 'Yorin account', icon: 'user', color: 'blue' },
  { id: 'sync', label: 'Sync & Backup', icon: 'cloud', color: 'cyan' },
  { id: 'keyboard', label: 'Keyboard', icon: 'keyboard', color: 'gray' },
  { id: 'advanced', label: 'Advanced', icon: 'sliders', color: 'brown' },
  { id: 'about', label: 'About Yorin', icon: 'info', color: 'purple' },
] as const;

export type SettingsPageId = (typeof settingsPages)[number]['id'];

export function setMode(mode: ModeId) {
  if (!settings.value.enabledModes[mode]) {
    ui.toast({
      title: `${modes.find((m) => m.id === mode)?.label} is turned off`,
      detail: 'Turn it on in Settings › General.',
    });
    return;
  }
  const changed = settings.value.mode !== mode;
  settings.set('mode', mode);
  // A title or a source belongs to the old mode: leave it for the new mode's library.
  if (changed && leavesOnModeSwitch(location.pathname)) void goto('/library');
}

export function buildCommands(): Command[] {
  const nav: Command[] = sections.map((s, i) => ({
    id: `go-${s.id}`,
    group: 'Navigate',
    label: s.label,
    icon: s.icon,
    shortcut: `Mod+${i + 1}`,
    run: ({ goto }) => goto(s.href),
  }));
  for (const sub of subsections) {
    nav.push({
      id: `go-${sub.id}`,
      group: 'Navigate',
      label: sub.label,
      icon: sub.icon,
      shortcut: sub.shortcut || undefined,
      keywords: sub.id === 'sources' ? 'browse catalogue' : 'recent read',
      run: ({ goto }) => goto(sub.href),
    });
  }
  nav.push(
    {
      id: 'go-extensions',
      group: 'Navigate',
      label: 'Extensions',
      hint: 'Sources',
      icon: 'puzzle',
      keywords: 'install update plugins',
      run: ({ goto }) => goto('/sources?tab=extensions'),
    },
    {
      id: 'go-repos',
      group: 'Navigate',
      label: 'Repos',
      hint: 'Sources',
      icon: 'globe',
      keywords: 'repositories extension repo',
      run: ({ goto }) => goto('/sources?tab=repos'),
    },
  );
  nav.push({
    id: 'go-settings',
    group: 'Navigate',
    label: 'Settings',
    icon: 'settings',
    shortcut: 'Mod+,',
    run: ({ goto }) => goto('/settings'),
  });
  const modeCmds: Command[] = modes
    .filter((m) => settings.value.enabledModes[m.id])
    .map((m, i) => ({
      id: `mode-${m.id}`,
      group: 'Navigate',
      label: `Switch to ${m.label}`,
      icon: m.id,
      shortcut: `Alt+${i + 1}`,
      keywords: 'mode',
      run: () => setMode(m.id),
    }));
  const settingCmds: Command[] = settingsPages.map((p) => ({
    id: `settings-${p.id}`,
    group: 'Settings',
    label: p.label,
    hint: 'Settings',
    icon: p.icon,
    run: ({ goto }) => goto(`/settings/${p.id}`),
  }));
  settingCmds.push(
    {
      id: 'settings-subs',
      group: 'Settings',
      label: 'Subtitle style',
      hint: 'Settings › Anime, Movies & TV',
      icon: 'sliders',
      run: ({ goto }) => goto('/settings/player'),
    },
    {
      id: 'settings-trackers',
      group: 'Settings',
      label: 'Trackers',
      hint: 'Settings › Tracking',
      icon: 'refresh',
      run: ({ goto }) => goto('/settings/tracking'),
    },
    {
      id: 'settings-theme',
      group: 'Settings',
      label: 'Theme and palette',
      hint: 'Settings › Appearance',
      icon: 'palette',
      run: ({ goto }) => goto('/settings/appearance'),
    },
  );
  const mangaLib: Command[] = library.entries.map((e) => ({
    id: `manga-${e.id}`,
    group: 'Library',
    label: libraryTitle(e.title, 'manga'),
    hint: 'Manga',
    icon: 'manga',
    // The other name (original or English) and the author still find it.
    keywords: [e.title, e.author].filter(Boolean).join(' '),
    thumb: e.thumbnailUrl,
    run: ({ goto }) => goto(mangaHref(e.id)),
  }));
  const mediaLib: Command[] = [...mediaLibrary.anime, ...mediaLibrary.movies].map((e) => ({
    id: `media-${e.id}`,
    group: 'Library',
    label: e.title,
    hint: e.kind === 'anime' ? 'Anime' : e.kind === 'tv' ? 'TV' : 'Movie',
    icon: kindStyle[e.kind].icon,
    keywords: e.year ? String(e.year) : undefined,
    thumb: e.thumbnailUrl,
    run: ({ goto }) => goto(mediaHref(e.kind, e.id)),
  }));
  const actions: Command[] = [
    {
      id: 'act-theme',
      group: 'Actions',
      label: settings.scheme === 'dark' ? 'Switch to light appearance' : 'Switch to dark appearance',
      icon: settings.scheme === 'dark' ? 'sun' : 'moon',
      shortcut: 'Shift+Mod+L',
      run: () => settings.set('themeMode', settings.scheme === 'dark' ? 'light' : 'dark'),
    },
    {
      id: 'act-update-lib',
      group: 'Actions',
      label: 'Update library',
      hint: updateJob.running ? 'Running' : undefined,
      icon: 'refresh',
      shortcut: 'Mod+R',
      keywords: 'check new chapters',
      run: () => {
        ui.toast({ title: 'Checking your library for new chapters…' });
        void updateJob.start();
      },
    },
    {
      id: 'act-update-everything',
      group: 'Actions',
      label: 'Update everything',
      hint: updateJob.running ? 'Running' : undefined,
      icon: 'refresh',
      keywords: 'check new chapters all force library update every title',
      run: () => {
        ui.toast({ title: 'Checking every title for new chapters…' });
        void updateJob.start(null, true);
      },
    },
    {
      id: 'act-backup',
      group: 'Actions',
      label: 'Create backup…',
      icon: 'archive',
      keywords: 'back up export tachibk',
      run: () => backupUi.openCreate(),
    },
    {
      id: 'act-backup-now',
      group: 'Actions',
      label: 'Back up now',
      icon: 'archive',
      keywords: 'automatic backup tachibk',
      run: () => void downloads.backUpNow(),
    },
    {
      id: 'act-sync-now',
      group: 'Actions',
      label: 'Sync now',
      icon: 'cloud',
      keywords: 'sync folder icloud phone',
      run: () => void downloads.syncNow(),
    },
    {
      id: 'act-import',
      group: 'Actions',
      label: 'Restore backup…',
      icon: 'upload',
      keywords: 'import tachibk mihon',
      run: () => void backupUi.openRestore(),
    },
    {
      id: 'act-add-repo',
      group: 'Actions',
      label: 'Add extension repo…',
      icon: 'globe',
      keywords: 'repository extensions sources',
      run: ({ goto }) => goto('/sources?tab=repos&add=1'),
    },
    {
      id: 'act-pause-dl',
      group: 'Actions',
      label: 'Pause downloads',
      icon: 'pause',
      run: () => {
        void downloads.pauseAll(true);
        ui.toast({
          title: 'Downloads paused',
          action: { label: 'Resume', run: () => void downloads.pauseAll(false) },
        });
      },
    },
    {
      id: 'act-whatsnew',
      group: 'Actions',
      label: "What's new in Yorin",
      icon: 'sparkles',
      run: () => (ui.whatsNewOpen = true),
    },
    {
      id: 'act-check-update',
      group: 'Actions',
      label: 'Check for updates',
      icon: 'download',
      run: () => {
        ui.updateOpen = true;
        void updater.check();
      },
    },
    {
      id: 'act-welcome',
      group: 'Actions',
      label: 'Show the welcome screens',
      icon: 'rocket',
      run: ({ goto }) => goto('/welcome'),
    },
    {
      id: 'act-shortcuts',
      group: 'Actions',
      label: 'Keyboard shortcuts',
      icon: 'keyboard',
      shortcut: 'Shift+Mod+/',
      run: () => (ui.shortcutsOpen = true),
    },
    {
      id: 'act-ds',
      group: 'Actions',
      label: 'Design system',
      hint: 'Developer',
      icon: 'palette',
      run: ({ goto }) => goto('/dev/ds'),
    },
    {
      id: 'act-sidebar',
      group: 'Actions',
      label: 'Toggle sidebar',
      icon: 'sidebar',
      shortcut: 'Mod+\\',
      run: () => settings.set('sidebarCollapsed', !settings.value.sidebarCollapsed),
    },
  ];
  return [...nav, ...modeCmds, ...mangaLib, ...mediaLib, ...actions, ...settingCmds];
}
