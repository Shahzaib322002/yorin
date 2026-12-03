<script lang="ts">
  import { enhance } from '$app/forms';

  let { data, form } = $props();
  const when = (s: string | null) => (s ? new Date(s).toLocaleString() : '—');
</script>

<h1>
  {data.show === 'blocked' ? 'Denied' : 'Waitlist'} <span class="count">{data.users.length}</span>
</h1>
{#if form?.message}<p class="notice">{form.message}</p>{/if}
<p>
  {#if data.show === 'blocked'}
    <a href="/beta">← Waitlist</a>
  {:else}
    Accounts that signed in but can't sync yet. <a href="/beta?show=blocked">Denied accounts</a> ·
    <a href="/invites">Invite codes</a>
  {/if}
</p>

<table>
  <thead>
    <tr><th>Name</th><th>Email</th><th>Via</th><th>Devices</th><th>Signed up</th><th></th></tr>
  </thead>
  <tbody>
    {#each data.users as u (u.id)}
      <tr>
        <td><a href="/users/{u.id}">{u.display_name || '—'}</a></td>
        <td>{u.email}</td>
        <td>{u.provider}</td>
        <td>{u.devices}</td>
        <td>{when(u.created_at)}</td>
        <td>
          <div class="actions">
            <form method="POST" action="?/approve" use:enhance>
              <input type="hidden" name="id" value={u.id} /><button>Approve</button>
            </form>
            {#if data.show === 'blocked'}
              <form method="POST" action="?/waitlist" use:enhance>
                <input type="hidden" name="id" value={u.id} /><button>Back to waitlist</button>
              </form>
            {:else}
              <form method="POST" action="?/deny" use:enhance>
                <input type="hidden" name="id" value={u.id} /><button class="warn">Deny</button>
              </form>
            {/if}
          </div>
        </td>
      </tr>
    {:else}
      <tr><td colspan="6" class="empty">Nobody here.</td></tr>
    {/each}
  </tbody>
</table>

<h2>Settings</h2>
<form method="POST" action="?/settings" use:enhance class="actions">
  <label>
    Auto-approve new sign-ups while fewer than
    <input name="cap" type="number" min="0" value={data.settings.auto_approve_cap ?? ''} placeholder="off" />
    accounts are approved
  </label>
  <label>
    <input name="gate_on" type="checkbox" checked={data.settings.gate_on} />
    Closed beta (off: everyone who isn't denied can sync)
  </label>
  <button>Save</button>
</form>
