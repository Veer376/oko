const MAX_BODY_BYTES = 1024;
const EMAIL = /^[a-z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+$/i;

function reply(status, message, headers = {}) {
  return Response.json({ message }, {
    status,
    headers: { 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff', ...headers },
  });
}

async function readJSON(request) {
  if (Number(request.headers.get('content-length')) > MAX_BODY_BYTES) throw new RangeError();
  const reader = request.body?.getReader();
  if (!reader) throw new SyntaxError();
  const chunks = [];
  let bytes = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      bytes += value.byteLength;
      if (bytes > MAX_BODY_BYTES) {
        await reader.cancel();
        throw new RangeError();
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  return JSON.parse(await new Blob(chunks).text());
}

/** Web-standard boundary shared by Vercel, local development, and a future Next route. */
export async function handleWaitlist(request, { allowedOrigins, submit }) {
  if (request.method !== 'POST') return reply(405, 'Use POST to join the waitlist.', { Allow: 'POST' });
  if (!allowedOrigins.includes(request.headers.get('origin'))) return reply(403, 'Please join from the Oko website.');
  if (request.headers.get('content-type')?.split(';')[0].trim().toLowerCase() !== 'application/json') {
    return reply(415, 'Send the form as JSON.');
  }

  let input;
  try {
    input = await readJSON(request);
  } catch (error) {
    return error instanceof RangeError
      ? reply(413, 'The form is too large.')
      : reply(400, 'The form could not be read. Please try again.');
  }
  if (!input || typeof input !== 'object' || Array.isArray(input) || typeof input.email !== 'string') {
    return reply(422, 'Enter a valid email address.');
  }
  const email = input.email.trim().toLowerCase();
  const local = email.split('@')[0];
  if (email.length > 254 || local.length > 64 || !EMAIL.test(email) || local.startsWith('.') || local.endsWith('.') || local.includes('..')) {
    return reply(422, 'Enter a valid email address.');
  }
  if (input.website !== undefined && (typeof input.website !== 'string' || input.website.length > 200)) {
    return reply(422, 'Please reload the page and try again.');
  }
  const success = () => reply(200, 'You’re on the list. We’ll email you when Oko is ready for you.');
  // Bots filling this off-screen field get no information about stored signups.
  if (input.website) return success();
  try {
    if (request.signal.aborted) throw new Error('Request cancelled');
    const accepted = await submit({ email, signal: request.signal });
    return accepted ? success() : reply(429, 'Too many attempts. Please try again in an hour.', { 'Retry-After': '3600' });
  } catch {
    // Never log request bodies, addresses, provider errors, or credentials.
    console.error('Waitlist storage is unavailable.');
    return reply(503, 'We couldn’t save your email. Please try again shortly.');
  }
}
