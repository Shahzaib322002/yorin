<script lang="ts">
  import { enhance } from '$app/forms';

  let { data, form } = $props();
  const u = $derived(data.user);
  const banned = $derived(!!u.banned_until && new Date(u.banned_until).getTime() > Date.now());
  const when = (s: string | null) => (s ? new Date(s).toLocaleString() : '—');
</script>

<a href="/users" class="back">← Users</a>
<h1>
  {u.display_name || u.email}
  {#if banned}<span class="tag">banned</span>{/if}
</h1>
{#if form?.message}<p class="notice">{form.message}</p>{/if}

<dl class="facts">
  <dt>Email</dt>
  <dd>{u.email}</dd>
  <dt>Signed in with</dt>
  <dd>{u.provider}</dd>
  <dt>Friend code</dt>
  <dd><code>{u.friend_code}</code></dd>
  <dt>Joined</dt>
  <dd>{when(u.created_at)}</dd>
  <dt>Last sign-in</dt>
  <dd>{when(u.last_sign_in_at)}</dd>
  <dt>Last sync</dt>
  <dd>{when(u.last_seen)}</dd>
  <dt>Library</dt>
  <dd>{u.library_items} items · {u.progress_rows} progress rows</dd>
  <dt>Beta</dt>
  <dd>
    {u.beta_status}{#if u.beta_via}
      · {u.beta_via}{/if}{#if u.beta_invite_code}
      · <code>{u.beta_invite_code}</code>{/if}{#if u.beta_decided_at}
      · {when(u.beta_decided_at)}{/if}
  </dd>
  <dt>Friends</dt>
  <dd>{u.friends}</dd>
  <dt>User id</dt>
  <dd><code>{u.id}</code></dd>
</dl>

<h2>Devices</h2>
<table>
  <thead><tr><th>Name</th><th>Platform</th><th>Version</th><th>Last seen</th></tr></thead>
  <tbody>
    {#each data.devices as d (d.id)}
      <tr>
        <td>{d.name || '—'}</td><td>{d.platform}</td><td>{d.app_version}</td><td>{when(d.last_seen)}</td>
      </tr>
    {:else}
      <tr><td colspan="4" class="empty">No devices.</td></tr>
    {/each}
  </tbody>
</table>

<h2>Actions</h2>
<div class="actions">
  {#if u.beta_status !== 'approved'}
    <form method="POST" action="?/approve" use:enhance><button>Approve for the beta</button></form>
  {/if}
  {#if u.beta_status !== 'blocked'}
    <form method="POST" action="?/deny" use:enhance><button class="warn">Deny sync</button></form>
  {/if}
  {#if banned}
    <form method="POST" action="?/unban" use:enhance><button>Unban</button></form>
  {:else}
    <form method="POST" action="?/ban" use:enhance>
      <input name="reason" placeholder="Reason (kept in the audit log)" />
      <button class="warn">Ban</button>
    </form>
  {/if}
  <form method="POST" action="?/delete" use:enhance>
    <input name="confirm" placeholder="Type DELETE" autocomplete="off" />
    <button class="danger">Delete account and all data</button>
  </form>
</div>

<h2>Audit</h2>
<table>
  <thead><tr><th>When</th><th>Who</th><th>Action</th></tr></thead>
  <tbody>
    {#each data.audit as a (a.id)}
      <tr><td>{when(a.created_at)}</td><td>{a.actor}</td><td>{a.action}</td></tr>
    {:else}
      <tr><td colspan="3" class="empty">Nothing yet.</td></tr>
    {/each}
  </tbody>
</table>
