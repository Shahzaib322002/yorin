import { redirect } from '@sveltejs/kit';
import { clear } from '$lib/server/session';

export const POST = async ({ cookies }) => {
  clear(cookies);
  redirect(303, '/login');
};
