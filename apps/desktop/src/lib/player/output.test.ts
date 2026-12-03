import { beforeEach, describe, expect, it } from 'vitest';
import { settings } from '$lib/settings/settings.svelte';
import { audioOutputs, outputKind, splitDeviceName } from './output.svelte';

describe('audio output names', () => {
  it('splits the endpoint from the adapter, brackets inside the adapter included', () => {
    expect(splitDeviceName('Speakers (Realtek(R) Audio)')).toEqual({
      title: 'Speakers',
      detail: 'Realtek(R) Audio',
    });
    expect(splitDeviceName('LG TV SSCR2 (NVIDIA High Definition Audio)')).toEqual({
      title: 'LG TV SSCR2',
      detail: 'NVIDIA High Definition Audio',
    });
    expect(splitDeviceName('MacBook Pro Speakers')).toEqual({ title: 'MacBook Pro Speakers', detail: null });
    expect(splitDeviceName('(Realtek)')).toEqual({ title: '(Realtek)', detail: null });
    expect(splitDeviceName('Odd)')).toEqual({ title: 'Odd)', detail: null });
  });

  it('guesses screens, headphones and speakers for the icon', () => {
    expect(outputKind('LG TV SSCR2 (NVIDIA High Definition Audio)')).toBe('tv');
    expect(outputKind('DELL U2720Q (Intel(R) Display Audio)')).toBe('tv');
    expect(outputKind('Samsung (AMD High Definition Audio Device)')).toBe('tv');
    expect(outputKind('Headphones (WH-1000XM5 Stereo)')).toBe('headphones');
    expect(outputKind('AirPods Pro')).toBe('headphones');
    // Onboard "High Definition Audio" is the PC's own speakers, not a screen.
    expect(outputKind('Speakers (Realtek High Definition Audio)')).toBe('speaker');
    expect(outputKind('MacBook Pro Speakers')).toBe('speaker');
  });
});

describe('audio output rows', () => {
  beforeEach(async () => {
    settings.set('player', { ...settings.value.player, audioOutput: null });
    await audioOutputs.refresh(); // browser mode: the mock list
  });

  it('lists the system default first, chosen by default', () => {
    const rows = audioOutputs.rows;
    expect(rows[0]).toMatchObject({ key: '', title: 'System default', kind: 'default', selected: true });
    expect(rows.length).toBe(audioOutputs.devices.length + 1);
    expect(rows.filter((r) => r.selected)).toHaveLength(1);
  });

  it('saves a pick and marks it', () => {
    const tv = audioOutputs.devices.find((d) => outputKind(d.name) === 'tv')!;
    audioOutputs.pick(tv.id);
    expect(settings.value.player.audioOutput).toEqual({ id: tv.id, name: tv.name });
    expect(audioOutputs.rows.find((r) => r.selected)?.key).toBe(tv.id);
    audioOutputs.pick('');
    expect(settings.value.player.audioOutput).toBeNull();
  });

  it('keeps an unplugged choice visible, unpickable, until it is back', () => {
    settings.set('player', {
      ...settings.value.player,
      audioOutput: { id: 'wasapi/{gone}', name: 'Samsung TV (NVIDIA High Definition Audio)' },
    });
    expect(audioOutputs.missing).toBe(true);
    const last = audioOutputs.rows.at(-1)!;
    expect(last).toMatchObject({
      key: 'wasapi/{gone}',
      title: 'Samsung TV',
      kind: 'tv',
      selected: true,
      missing: true,
    });
    expect(audioOutputs.rows.filter((r) => r.selected)).toHaveLength(1);
    audioOutputs.pick('wasapi/{gone}');
    expect(settings.value.player.audioOutput?.id).toBe('wasapi/{gone}');
  });
});
