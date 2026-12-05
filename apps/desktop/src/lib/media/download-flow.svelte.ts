import { errorText } from '$lib/api';
import { downloads } from '$lib/downloads/store.svelte';
import { ui } from '$lib/stores/ui.svelte';
import { downloadSourceLabel } from './download-streams';
import { mediaApi } from './index';
import type { DownloadSource, MediaKind, StreamOption } from './types';

type Ask = { mediaId: number; episodeIds: number[]; heading: string };

/**
 * Downloading a movie or episodes. Movies & TV ask once where to download from ("Download from…", the stream
 * picker in download mode); the pick's source is remembered per title, so later episodes download at once, with
 * "Change source" in the toast and the button's menu. Anime downloads at once as before (its sources are web
 * streams) and gets the chooser when a download fails.
 */
class DownloadFlow {
  /** The open chooser, if any (DownloadChooser renders it). */
  ask = $state<Ask | null>(null);
  /** Download sources by title, as last read. */
  sources = $state<Record<number, DownloadSource | null>>({});

  async source(mediaId: number): Promise<DownloadSource | null> {
    if (mediaId in this.sources) return this.sources[mediaId] ?? null;
    const s = await mediaApi.downloadSource(mediaId).catch(() => null);
    this.sources = { ...this.sources, [mediaId]: s };
    return s;
  }

  /** The Download button: queue at once when the title has a source (or is anime), else ask. */
  async start(mediaId: number, kind: MediaKind, episodeIds: number[], heading: string) {
    downloads.start();
    const src = await this.source(mediaId);
    if (!src && kind !== 'anime') {
      this.choose(mediaId, episodeIds, heading);
      return;
    }
    await this.queue(episodeIds, !!src);
    if (src) {
      ui.toast({
        title: episodeIds.length > 1 ? `${episodeIds.length} downloads queued` : 'Download queued',
        detail: `From ${downloadSourceLabel(src)}`,
        action: { label: 'Change source', run: () => this.choose(mediaId, episodeIds, heading) },
      });
    }
  }

  /** "Download from…" for these episodes (the first one's list). */
  choose(mediaId: number, episodeIds: number[], heading: string) {
    if (episodeIds.length) this.ask = { mediaId, episodeIds, heading };
  }

  /** A stream was picked in the chooser: it downloads the first episode; its source the rest (when remembered). */
  async picked(stream: StreamOption, remember: boolean) {
    const ask = this.ask;
    this.ask = null;
    if (!ask) return;
    const [first] = ask.episodeIds;
    if (first === undefined) return;
    try {
      await mediaApi.pickDownloadStream(first, stream.id, remember);
    } catch (e) {
      ui.toast({ title: "Couldn't use this stream", detail: errorText(e), tone: 'danger' });
      return;
    }
    if (remember) {
      this.sources = {
        ...this.sources,
        [ask.mediaId]: {
          providerId: stream.providerId,
          providerName: stream.providerName,
          quality: stream.quality,
        },
      };
    }
    await this.queue(ask.episodeIds);
  }

  /** "Change source": forget the title's source and ask again for these episodes. */
  async changeSource(mediaId: number, episodeIds: number[], heading: string) {
    await mediaApi.forgetDownloadSource(mediaId).catch(() => {});
    this.sources = { ...this.sources, [mediaId]: null };
    this.choose(mediaId, episodeIds, heading);
  }

  /** New episodes are queued; failed or paused ones start again (with the newly picked stream first). */
  private async queue(episodeIds: number[], quiet = false) {
    const again = episodeIds
      .map((id) => downloads.of('episode', id))
      .filter((d) => !!d && d.state !== 'done');
    const fresh = episodeIds.filter((id) => !downloads.of('episode', id));
    if (again.length) await downloads.resume(again.map((d) => d!.id));
    if (fresh.length) await downloads.enqueue('episode', fresh, quiet);
  }
}

export const downloadFlow = new DownloadFlow();
