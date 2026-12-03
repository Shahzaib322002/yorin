<script lang="ts">
  import { page } from '$app/state';

  const messages: Record<string, string> = {
    denied: 'That Google account is not an admin.',
    expired: 'The sign-in took too long. Try again.',
    failed: "Google sign-in didn't finish. Try again.",
  };
  const error = $derived(messages[page.url.searchParams.get('error') ?? ''] ?? null);
</script>

<div class="login">
  <span class="moon">☾</span>
  <h1>Yorin admin</h1>
  {#if error}<p class="notice">{error}</p>{/if}
  <a class="google" href="/login/google">Sign in with Google</a>
</div>

<style>
  .login {
    display: grid;
    justify-items: center;
    gap: 18px;
    margin: 14vh auto 0;
    max-width: 360px;
    text-align: center;
  }
  .moon {
    font-size: 44px;
    color: var(--color-primary);
  }
  h1 {
    margin: 0;
  }
  .google {
    display: block;
    width: 100%;
    padding: 12px 16px;
    border-radius: var(--radius-md);
    background: white;
    color: #15163a;
    font-weight: 700;
  }
  .google:hover {
    text-decoration: none;
    opacity: 0.9;
  }
</style>
