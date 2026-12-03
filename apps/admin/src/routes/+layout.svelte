<script lang="ts">
  import '$lib/styles/tokens.css';
  import '$lib/styles/admin.css';
  import { page } from '$app/state';

  let { children, data } = $props();
  const links = [
    { href: '/', label: 'Overview' },
    { href: '/users', label: 'Users' },
    { href: '/beta', label: 'Waitlist' },
    { href: '/invites', label: 'Invites' },
    { href: '/audit', label: 'Audit log' },
  ];
</script>

{#if !data.admin}
  {@render children()}
{:else}
  <div class="shell">
    <nav>
      <span class="brand">夜輪 Yorin admin</span>
      {#each links as l (l.href)}
        <a
          href={l.href}
          class:on={l.href === '/' ? page.url.pathname === '/' : page.url.pathname.startsWith(l.href)}
        >
          {l.label}
        </a>
      {/each}
      <span class="who">{data.admin}</span>
      <form method="POST" action="/logout"><button class="out">Sign out</button></form>
    </nav>
    <main>{@render children()}</main>
  </div>
{/if}
