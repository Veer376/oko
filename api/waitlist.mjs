import { handleWaitlist } from '../Website/server/waitlist.mjs';
import { saveSignup } from '../Website/server/supabase-waitlist.mjs';

export function waitlistRequest(request, clientAddress, environment = process.env) {
  const allowedOrigins = (environment.WAITLIST_ORIGINS ?? '').split(',').map((origin) => origin.trim()).filter(Boolean);
  if (environment.VERCEL_URL) allowedOrigins.push(`https://${environment.VERCEL_URL}`);
  return handleWaitlist(request, {
    allowedOrigins,
    submit: ({ email, signal }) => saveSignup({ email, clientAddress, signal }, environment),
  });
}

export default {
  fetch(request) {
    // Vercel overwrites this header at its edge; do not trust it on another host.
    const address = request.headers.get('x-forwarded-for')?.split(',')[0].trim();
    return waitlistRequest(request, address);
  },
};
