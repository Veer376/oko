/** Private, read-only loopback web server for P4. No CUA methods are exposed. */
import { createServer, type IncomingMessage, type ServerResponse } from 'node:http';
import { randomBytes, timingSafeEqual } from 'node:crypto';
import { lstat, open, realpath } from 'node:fs/promises';
import { constants } from 'node:fs';
import { extname, resolve, sep } from 'node:path';
import { defaultPaths, overview, traceDetail } from './data.ts';
import { readBenchmarks } from './benchmarks.ts';
import { readJournal } from './journal.ts';
import { projectTurns, summaryOf } from './turns.ts';
import { installedRuntimeStatus } from './runtime-status.ts';
import { capturedToolContent } from './tool-content.ts';
import { questionList, readTurnText, turnText } from './turn-text.ts';
import { interactionMessages } from './interaction-content.ts';

const HOST = '127.0.0.1';
const ROOT = resolve(import.meta.dirname, '../dist');
const SESSION = randomBytes(32).toString('hex');
const COOKIE = 'companion_p4_session';
const CSP = [
  "default-src 'none'", "script-src 'self'", "style-src 'self'", "img-src 'self' data:",
  "connect-src 'self'", "font-src 'self'", "base-uri 'none'", "form-action 'none'",
  "frame-ancestors 'none'", "object-src 'none'",
].join('; ');

function constantToken(candidate: string): boolean {
  if (!/^[a-f0-9]{64}$/.test(candidate)) return false;
  return timingSafeEqual(Buffer.from(candidate, 'hex'), Buffer.from(SESSION, 'hex'));
}

export function authorized(cookie: string | undefined): boolean {
  if (!cookie) return false;
  return cookie.split(';').some(part => {
    const match = part.trim().match(/^companion_p4_session=([a-f0-9]{64})$/);
    return !!match && constantToken(match[1]);
  });
}

function headers(res: ServerResponse): void {
  res.setHeader('Cache-Control', 'no-store, max-age=0');
  res.setHeader('Pragma', 'no-cache');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('X-Frame-Options', 'DENY');
  res.setHeader('Referrer-Policy', 'no-referrer');
  res.setHeader('Content-Security-Policy', CSP);
  res.setHeader('Cross-Origin-Resource-Policy', 'same-origin');
}

function json(res: ServerResponse, status: number, value: unknown): void {
  const body = JSON.stringify(value);
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' });
  res.end(body);
}

function error(res: ServerResponse, status: number, code: string): void {
  json(res, status, { error: code });
}

async function staticFile(res: ServerResponse, pathname: string): Promise<void> {
  let path: string;
  try { path = decodeURIComponent(pathname); } catch { error(res, 400, 'invalid_path'); return; }
  if (path.includes('\0') || path.includes('\\')) { error(res, 400, 'invalid_path'); return; }
  if (path === '/') path = '/index.html';
  const file = resolve(ROOT, '.' + path);
  if (!file.startsWith(ROOT + sep)) { error(res, 404, 'not_found'); return; }
  try {
    const root = await realpath(ROOT);
    const actual = await realpath(file);
    if (!actual.startsWith(root + sep)) throw new Error('outside static root');
    const info = await lstat(file);
    if (!info.isFile() || info.isSymbolicLink() || info.size > 4_000_000) throw new Error('not a bounded static file');
    const handle = await open(file, constants.O_RDONLY | constants.O_NOFOLLOW);
    let body: Buffer;
    try { body = await handle.readFile(); } finally { await handle.close(); }
    const content: Record<string, string> = {
      '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8',
      '.css': 'text/css; charset=utf-8', '.svg': 'image/svg+xml', '.png': 'image/png',
      '.ico': 'image/x-icon',
    };
    res.writeHead(200, { 'Content-Type': content[extname(file)] || 'application/octet-stream' });
    res.end(body);
  } catch { error(res, 404, 'not_found'); }
}

let activeQueries = 0;
export async function serve(req: IncomingMessage, res: ServerResponse, port: number): Promise<void> {
  headers(res);
  const base = `http://${HOST}:${port}`;
  if (req.headers.host !== `${HOST}:${port}` ||
      (req.headers.origin && req.headers.origin !== base)) {
    error(res, 403, 'origin_rejected'); return;
  }
  if (req.method !== 'GET' && req.method !== 'HEAD') {
    res.setHeader('Allow', 'GET, HEAD'); error(res, 405, 'read_only'); return;
  }
  let url: URL;
  try { url = new URL(req.url || '/', base); }
  catch { error(res, 400, 'invalid_url'); return; }
  const parts = url.pathname.match(/^\/session\/([a-f0-9]{64})$/);
  if (parts && constantToken(parts[1])) {
    res.writeHead(303, {
      'Location': '/',
      'Set-Cookie': `${COOKIE}=${SESSION}; HttpOnly; SameSite=Lax; Path=/`,
    });
    res.end(); return;
  }
  // Entry from another app/browser is allowed only by possession of the
  // one-time secret link above. Cross-site data requests remain forbidden.
  const initialTopLevelNavigation = url.pathname === '/' &&
    req.headers['sec-fetch-mode'] === 'navigate' &&
    req.headers['sec-fetch-dest'] === 'document';
  if (req.headers['sec-fetch-site'] === 'cross-site' && !initialTopLevelNavigation) {
    error(res, 403, 'origin_rejected'); return;
  }
  if (!authorized(req.headers.cookie)) { error(res, 401, 'session_required'); return; }
  if (url.pathname === '/api/runtime-status') {
    try { json(res, 200, await installedRuntimeStatus()); }
    catch { error(res, 503, 'runtime_status_unavailable'); }
    return;
  }
  if (url.pathname === '/api/overview') {
    if (activeQueries >= 3) { error(res, 503, 'viewer_busy'); return; }
    activeQueries++;
    try { json(res, 200, await overview()); }
    catch { error(res, 503, 'data_unavailable'); }
    finally { activeQueries--; }
    return;
  }
  // Turn records (dashboard plan, slices 2 and 3). The record endpoints carry metadata
  // only; captured text has its own two endpoints, which the client skips under Hide text.
  //   /api/turns              every turn, summaries
  //   /api/turns/text         the first words of each retained question
  //   /api/turns/<id>         one turn with its events
  //   /api/turns/<id>/text    one turn's question and answer
  const turnMatch = url.pathname.match(/^\/api\/turns(?:\/(text|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})(\/text)?)?$/);
  if (turnMatch && !(turnMatch[1] === 'text' && turnMatch[2])) {
    if (activeQueries >= 3) { error(res, 503, 'viewer_busy'); return; }
    activeQueries++;
    try {
      const root = defaultPaths().app;
      const benchmarks = await readBenchmarks();
      if (turnMatch[1] === 'text') {
        const questions = { ...benchmarks.questions, ...questionList(await readTurnText(root)) };
        json(res, 200, { questions });
      } else if (turnMatch[2]) {
        const benchText = benchmarks.texts.get(turnMatch[1]);
        if (benchText) json(res, 200, benchText);
        else json(res, 200, turnText(await readTurnText(root), turnMatch[1]));
      } else {
        const journal = await readJournal(root);
        const { turns, unsent } = projectTurns(journal);
        const combined = [...turns, ...benchmarks.turns].sort((a, b) => (b.at ?? '').localeCompare(a.at ?? ''));
        if (!turnMatch[1]) {
          json(res, 200, { generatedAt: new Date().toISOString(), turns: combined.map(summaryOf), unsent, writer: journal.status,
            oldestAt: journal.launches.map(launch => launch.firstAt).find(at => at !== null) ?? null });
        } else {
          const turn = combined.find(item => item.id === turnMatch[1]);
          if (turn) json(res, 200, turn); else error(res, 404, 'not_found');
        }
      }
    } catch { error(res, 503, 'turns_unavailable'); }
    finally { activeQueries--; }
    return;
  }
  if (url.pathname.startsWith('/api/traces/')) {
    const messagesMatch = url.pathname.match(/^\/api\/traces\/(live-([a-f0-9-]{36}))\/messages$/);
    if (messagesMatch) {
      if (activeQueries >= 3) { error(res, 503, 'viewer_busy'); return; }
      activeQueries++;
      try {
        const detail = await traceDetail(messagesMatch[1]);
        if (!detail || detail.trace.source !== 'live') { error(res, 404, 'not_found'); return; }
        json(res, 200, await interactionMessages(messagesMatch[2]));
      } catch { error(res, 503, 'messages_unavailable'); }
      finally { activeQueries--; }
      return;
    }
    const contentMatch = url.pathname.match(/^\/api\/traces\/(live-([a-f0-9-]{36}))\/tool-content$/);
    if (contentMatch) {
      // Keep the existing authenticated, same-origin session boundary. The
      // local Oko continuously records bounded, redacted tool evidence.
      if (activeQueries >= 3) { error(res, 503, 'viewer_busy'); return; }
      activeQueries++;
      try {
        const detail = await traceDetail(contentMatch[1]);
        if (!detail || detail.trace.source !== 'live') { error(res, 404, 'not_found'); return; }
        json(res, 200, await capturedToolContent(contentMatch[2], detail.tools.map(tool => tool.id)));
      } catch { error(res, 503, 'tool_content_unavailable'); }
      finally { activeQueries--; }
      return;
    }
    if (activeQueries >= 3) { error(res, 503, 'viewer_busy'); return; }
    const id = url.pathname.slice('/api/traces/'.length);
    if (!/^(repeat|workflow)-([1-9]|1[0-2])$/.test(id) &&
        id !== 'recovery-active-stop' && !/^live-[0-9a-f-]{36}$/.test(id)) {
      error(res, 404, 'not_found'); return;
    }
    activeQueries++;
    try {
      const detail = await traceDetail(id);
      if (detail) json(res, 200, detail);
      else error(res, 404, 'not_found');
    } catch { error(res, 503, 'trace_unavailable'); }
    finally { activeQueries--; }
    return;
  }
  if (url.pathname.startsWith('/api/')) { error(res, 404, 'not_found'); return; }
  await staticFile(res, url.pathname);
}

const requestedPort = process.env.P4_PORT ? Number(process.env.P4_PORT) : 0;
if (!Number.isInteger(requestedPort) || requestedPort < 0 || requestedPort > 65535) {
  throw new Error('P4_PORT must be an integer in the range 0…65535');
}

const server = createServer((req, res) => {
  void serve(req, res, (server.address() as { port: number }).port)
    .catch(() => { if (!res.headersSent) error(res, 500, 'viewer_error'); else res.end(); });
});
server.headersTimeout = 10_000;
server.requestTimeout = 10_000;
server.listen(requestedPort, HOST, () => {
  const address = server.address();
  if (!address || typeof address === 'string') throw new Error('Unexpected listener');
  console.log('Oko P4 · local, read-only developer inspector');
  console.log(`Open: http://${HOST}:${address.port}/session/${SESSION}`);
  console.log(`Localhost only · PID ${process.pid} · no Computer Use commands`);
});

process.on('SIGINT', () => server.close());
process.on('SIGTERM', () => server.close());
