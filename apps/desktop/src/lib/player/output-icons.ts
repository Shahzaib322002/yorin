import Headphones from '@lucide/svelte/icons/headphones';
import Speaker from '@lucide/svelte/icons/speaker';
import Tv from '@lucide/svelte/icons/tv';
import Volume2 from '@lucide/svelte/icons/volume-2';
import type { OutputRow } from './output.svelte';

/** The glyph of each kind of output in the player's pickers (Settings uses the design-system icons). */
export const outputIcons: Record<OutputRow['kind'], typeof Speaker> = {
  default: Volume2,
  tv: Tv,
  headphones: Headphones,
  speaker: Speaker,
};
