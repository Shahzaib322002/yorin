import { defineEnvVars } from '@sveltejs/kit/env';

const optional = (value: string | undefined) => value ?? '';

/** Server-only settings (Worker vars and secrets on Cloudflare, `.env` in dev). */
export const variables = defineEnvVars({
  SUPABASE_URL: { description: 'The yorin Supabase project URL.' },
  SUPABASE_SERVICE_ROLE_KEY: {
    description: 'Service-role key. A Worker secret; never in the repo or a client.',
    schema: optional,
  },
  SUPABASE_PUBLISHABLE_KEY: { description: 'The project\u2019s public (anon) key, for the sign-in calls.' },
  ADMIN_EMAILS: {
    description: 'Comma-separated Google emails allowed in.',
    schema: optional,
  },
  ADMIN_DEV_EMAIL: {
    description: 'Who you are in `vite dev` (skips the Google sign-in locally).',
    schema: optional,
  },
});
