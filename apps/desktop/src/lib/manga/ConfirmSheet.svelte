<script lang="ts">
  import Button from '$lib/ds/components/Button.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';

  /** A small confirmation for destructive actions (clear history, delete a category). */
  let {
    open = $bindable(false),
    title,
    message,
    confirm,
    danger = true,
    onconfirm,
  }: {
    open?: boolean;
    title: string;
    message: string;
    confirm: string;
    danger?: boolean;
    onconfirm: () => void;
  } = $props();
</script>

<Sheet bind:open label={title} width={400}>
  <div class="c">
    <h2 class="t-title3">{title}</h2>
    <p class="t-2">{message}</p>
    <div class="row">
      <Button variant="ghost" onclick={() => (open = false)}>Cancel</Button>
      <Button
        variant={danger ? 'danger' : 'primary'}
        data-autofocus
        onclick={() => {
          open = false;
          onconfirm();
        }}
      >
        {confirm}
      </Button>
    </div>
  </div>
</Sheet>

<style>
  .c {
    display: flex;
    flex-direction: column;
    gap: 10px;
  }
  .row {
    display: flex;
    justify-content: flex-end;
    gap: 8px;
    margin-top: 12px;
  }
</style>
