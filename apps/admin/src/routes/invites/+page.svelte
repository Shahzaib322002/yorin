<script lang="ts">
  import { enhance } from '$app/forms';

  let { data, form } = $props();
  const when = (s: string | null) => (s ? new Date(s).toLocaleString() : '—');
  const state = (c: {
    revoked_at: string | null;
    expires_at: string | null;
    uses: number;
    max_uses: number;
  }) =>
    c.revoked_at
      ? 'revoked'
      : c.expires_at && new Date(c.expires_at).getTime() <= Date.now()
        ? 'expired'
        : c.uses >= c.max_uses
          ? 'used up'
          : 'active';
</script>

<h1>Invite codes <span class="count">{data.codes.length}</span></h1>
{#if form?.message}<p class="notice">{form.message}</p>{/if}
<p>Someone on the waitlist types a code in the app (Settings › Account) and can sync at once.</p>

<form method="POST" action="?/create" use:enhance class="actions">
  <label>Uses <input name="max_uses" type="number" min="1" max="10000" value="1" /></label>
  <label>Expires in <input name="days" type="number" min="1" max="3650" placeholder="never" /> days</label>
  <input name="note" placeholder="Note (who it's for)" maxlength="200" />
  <button>Create code</button>
</form>

<table>
  <thead>
    <tr><th>Code</th><th>Note</th><th>Used</th><th>Expires</th><th>State</th><th>Created</th><th></th></tr>
  </thead>
  <tbody>
    {#each data.codes as c (c.code)}
      <tr class:banned={state(c) !== 'active'}>
        <td><code>{c.code}</code></td>
        <td>{c.note || '—'}</td>
        <td>{c.uses} / {c.max_uses}</td>
        <td>{when(c.expires_at)}</td>
        <td>{state(c)}</td>
        <td>{when(c.created_at)}</td>
        <td>
          {#if !c.revoked_at}
            <form method="POST" action="?/revoke" use:enhance>
              <input type="hidden" name="code" value={c.code} /><button class="warn">Revoke</button>
            </form>
          {/if}
        </td>
      </tr>
    {:else}
      <tr><td colspan="7" class="empty">No codes yet.</td></tr>
    {/each}
  </tbody>
</table>
