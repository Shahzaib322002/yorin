import { goto } from '$app/navigation';
import { errorText } from '$lib/api';
import { isTauri, platform } from '$lib/platform';
import { settings } from '$lib/settings/settings.svelte';
import { ui } from '$lib/stores/ui.svelte';
import { remoteImg } from './format';
import { accountApi } from './index';
import type { AccountStatus, Activity, Friend, Recommendation, SharedItem } from './types';

/** The account as the UI sees it: status, and the friends, inbox and feed while signed in. */
class AccountStore {
  status = $state<AccountStatus | null>(null);
  friends = $state<Friend[]>([]);
  inbox = $state<Recommendation[]>([]);
  feed = $state<Activity[]>([]);
  socialLoading = $state(false);
  socialError = $state<string | null>(null);
  /** A `yorin://login` code waiting for the user to approve or decline. */
  approveCode = $state<string | null>(null);
  #started = false;

  /** Signed in with the beta switch on: the Friends page and "Recommend to a friend" show. */
  get active(): boolean {
    return !!this.status?.enabled && !!this.status?.signedIn;
  }

  get incomingRequests(): number {
    return this.friends.filter((f) => f.status === 'pending' && f.incoming).length;
  }

  get unseen(): number {
    return this.inbox.filter((r) => !r.seen).length;
  }

  get acceptedFriends(): Friend[] {
    return this.friends.filter((f) => f.status === 'accepted');
  }

  start() {
    if (this.#started) return;
    this.#started = true;
    void this.refresh().then(() => {
      if (this.active) void this.refreshSocial();
    });
    void accountApi.onChanged(() => {
      const wasActive = this.active;
      void this.refresh().then(() => {
        if (this.active && !wasActive) void this.refreshSocial();
        if (!this.active) {
          this.friends = [];
          this.inbox = [];
          this.feed = [];
        }
      });
    });
    void accountApi.onApprove((code) => (this.approveCode = code));
    void accountApi.onError((message) =>
      ui.toast({ title: "Couldn't sign in", detail: message, tone: 'danger' }),
    );
  }

  async refresh() {
    try {
      this.status = await accountApi.status();
    } catch {
      /* the core isn't up yet; the next event refreshes */
    }
  }

  async refreshSocial() {
    if (!this.active) return;
    this.socialLoading = true;
    try {
      const [friends, inbox, feed] = await Promise.all([
        accountApi.friends(),
        accountApi.inbox(),
        accountApi.feed(),
      ]);
      this.friends = friends;
      this.inbox = inbox;
      this.feed = feed;
      this.socialError = null;
    } catch (e) {
      this.socialError = errorText(e);
    } finally {
      this.socialLoading = false;
    }
  }

  async run<T>(work: () => Promise<T>, failure: string): Promise<T | undefined> {
    try {
      return await work();
    } catch (e) {
      ui.toast({ title: failure, detail: errorText(e), tone: 'danger' });
      return undefined;
    }
  }

  img(url: string | null | undefined): string | null {
    return remoteImg(url, isTauri, platform === 'windows');
  }

  /** Opens a shared title: its page when it's here or its source is installed, else a search in the right mode. */
  async open(kind: string, item: SharedItem) {
    const target = await this.run(() => accountApi.openItem(kind, item), "Couldn't open this title");
    if (!target) return;
    if (target.type === 'manga') {
      if (settings.value.mode !== 'manga' && settings.value.enabledModes.manga) settings.set('mode', 'manga');
      return void goto(`/manga/${target.id}`);
    }
    if (target.type === 'media') {
      const mode = target.kind === 'anime' ? 'anime' : 'movies';
      if (settings.value.mode !== mode && settings.value.enabledModes[mode]) settings.set('mode', mode);
      return void goto(`/title/${target.kind}/${target.id}`);
    }
    const mode = target.mode as 'manga' | 'anime' | 'movies';
    if (settings.value.mode !== mode && settings.value.enabledModes[mode]) settings.set('mode', mode);
    void goto(`/search?q=${encodeURIComponent(target.query)}`);
  }
}

export const account = new AccountStore();
