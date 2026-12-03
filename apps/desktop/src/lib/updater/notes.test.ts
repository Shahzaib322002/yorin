import { describe, expect, it } from 'vitest';
import { boldSegments, releaseNotes } from './updater.svelte';

describe('releaseNotes', () => {
  it("keeps only the What's new bullets, without Markdown links or code", () => {
    const body =
      "Yorin 0.1.3\n\n## What's new\n\n- **Faster:** see [docs](https://x) and `code`\n- Second\n\n## Install\n\n- **macOS** stuff";
    expect(releaseNotes(body)).toEqual(['**Faster:** see docs and code', 'Second']);
  });
  it('falls back for releases without the section', () => {
    expect(releaseNotes('## Install\n- x')).toEqual(['Fixes and improvements.']);
  });
  it('splits bold segments', () => {
    expect(boldSegments('**A:** b')).toEqual([
      { text: 'A:', bold: true },
      { text: ' b', bold: false },
    ]);
  });
});
