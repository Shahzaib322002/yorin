<script lang="ts">
  let { data } = $props();
  const banned = (until: string | null) => !!until && new Date(until).getTime() > Date.now();
</script>

<h1>Users <span class="count">{data.count}</span></h1>
<form method="GET" class="search">
  <input name="q" value={data.q} placeholder="Email, name or friend code" autocomplete="off" />
  <button>Search</button>
</form>
<table>
  <thead>
    <tr>
      <th>Name</th><th>Email</th><th>Via</th><th>Devices</th><th>Library</th><th>Last seen</th><th>Joined</th>
    </tr>
  </thead>
  <tbody>
    {#each data.users as u (u.id)}
      <tr class:banned={banned(u.banned_until)}>
        <td>
          <a href="/users/{u.id}">{u.display_name || '—'}</a>{#if banned(u.banned_until)}
            <span class="tag">banned</span>{/if}
        </td>
        <td>{u.email}</td>
        <td>{u.provider}</td>
        <td>{u.devices}</td>
        <td>{u.library_items}</td>
        <td>{u.last_seen ? new Date(u.last_seen).toLocaleString() : '—'}</td>
        <td>{new Date(u.created_at).toLocaleDateString()}</td>
      </tr>
    {:else}
      <tr><td colspan="7" class="empty">Nobody matches.</td></tr>
    {/each}
  </tbody>
</table>
{#if data.pages > 1}
  <div class="pager">
    {#if data.p > 0}<a href="?q={encodeURIComponent(data.q)}&p={data.p - 1}">← Newer</a>{/if}
    <span>Page {data.p + 1} of {data.pages}</span>
    {#if data.p + 1 < data.pages}<a href="?q={encodeURIComponent(data.q)}&p={data.p + 1}">Older →</a>{/if}
  </div>
{/if}
