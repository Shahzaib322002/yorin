<script lang="ts">
  let { data } = $props();
</script>

<h1>Audit log</h1>
<table>
  <thead><tr><th>When</th><th>Who</th><th>Action</th><th>User</th><th>Detail</th></tr></thead>
  <tbody>
    {#each data.rows as a (a.id)}
      <tr>
        <td>{new Date(a.created_at).toLocaleString()}</td>
        <td>{a.actor}</td>
        <td>{a.action}</td>
        <td>
          {#if a.target}<a href="/users/{a.target}"><code>{a.target.slice(0, 8)}</code></a>{/if}
        </td>
        <td><code>{JSON.stringify(a.detail)}</code></td>
      </tr>
    {:else}
      <tr><td colspan="5" class="empty">Nothing yet.</td></tr>
    {/each}
  </tbody>
</table>
