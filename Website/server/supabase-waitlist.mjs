import { createHmac } from 'node:crypto';
import { isIP } from 'node:net';

/** Server-only storage adapter. No Supabase configuration is imported by the browser. */
export async function saveSignup({ email, clientAddress, signal }, environment, fetchRequest = fetch) {
  const { SUPABASE_URL, SUPABASE_SECRET_KEY, WAITLIST_IP_SALT } = environment;
  if (!SUPABASE_URL || !SUPABASE_SECRET_KEY || !WAITLIST_IP_SALT || WAITLIST_IP_SALT.length < 32 || !isIP(clientAddress ?? '')) {
    throw new Error('Waitlist configuration is missing');
  }
  const base = new URL(SUPABASE_URL);
  if (base.protocol !== 'https:' || base.username || base.password || base.pathname !== '/' || base.search || base.hash) {
    throw new Error('Invalid database URL');
  }
  // Rotate the identifier daily. Store neither the raw IP nor a reversible value.
  const day = new Date().toISOString().slice(0, 10);
  const fingerprint = createHmac('sha256', WAITLIST_IP_SALT).update(`${day}:${clientAddress}`).digest('hex');
  const response = await fetchRequest(new URL('/rest/v1/rpc/join_waitlist', base), {
    method: 'POST',
    headers: { apikey: SUPABASE_SECRET_KEY, 'Content-Type': 'application/json' },
    body: JSON.stringify({ signup_email: email, client_fingerprint: fingerprint }),
    signal: AbortSignal.any([signal, AbortSignal.timeout(8000)]),
  });
  if (!response.ok) throw new Error('Waitlist database request failed');
  const accepted = await response.json();
  if (typeof accepted !== 'boolean') throw new Error('Invalid database response');
  return accepted;
}
