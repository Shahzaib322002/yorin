<script lang="ts" module>
  /** A community page that lists extension repositories. Yorin only opens it; the user still pastes the URL. */
  export const REPOSITORY_HUB_URL = 'https://github.com/harold0011/ext-index#repository-urls';
</script>

<script lang="ts">
  import { api } from '$lib/api';
  import Button from '$lib/ds/components/Button.svelte';
</script>

<!-- The "Find repositories" link in empty states and under the repo lists: it opens the browser, nothing else. -->
<Button
  variant="ghost"
  size="sm"
  trailingIcon="external"
  style="align-self: center"
  onclick={() => void api.openExternal(REPOSITORY_HUB_URL)}
>
  Find repositories
</Button>
