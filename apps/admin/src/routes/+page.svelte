<script lang="ts">
  let { data } = $props();
  const labels: Record<string, string> = {
    users: 'Users',
    waitlist: 'On the waitlist',
    new_7d: 'New this week',
    active_1d: 'Active today',
    active_30d: 'Active this month',
    devices: 'Devices',
    library_items: 'Library items',
    progress_rows: 'Progress rows',
    friendships: 'Friendships',
    recommendations: 'Recommendations',
  };
</script>

<h1>Overview</h1>
<div class="stats">
  {#each Object.entries(labels) as [key, label] (key)}
    <div class="stat">
      <span class="n">{(data.totals as Record<string, number>)[key] ?? 0}</span>
      <span class="l">{label}</span>
    </div>
  {/each}
</div>

<h2>Newest users</h2>
<table>
  <thead><tr><th>Name</th><th>Email</th><th>Via</th><th>Joined</th></tr></thead>
  <tbody>
    {#each data.recent as u (u.id)}
      <tr>
        <td><a href="/users/{u.id}">{u.display_name || '—'}</a></td>
        <td>{u.email}</td>
        <td>{u.provider}</td>
        <td>{new Date(u.created_at).toLocaleDateString()}</td>
      </tr>
    {:else}
      <tr><td colspan="4" class="empty">No users yet.</td></tr>
    {/each}
  </tbody>
</table>
