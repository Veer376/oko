import { Readable } from 'node:stream';
import { loadEnv } from 'vite';
import { waitlistRequest } from '../../api/waitlist.mjs';

/** Run the production handler in Vite with a socket-derived client address. */
export function waitlistDev() {
  return {
    name: 'oko-waitlist-dev',
    configureServer(server) {
      const environment = { ...loadEnv(server.config.mode, server.config.root, ''), ...process.env };
      server.middlewares.use(async (req, res, next) => {
        if (!['/api/waitlist', '/api/waitlist/'].includes(req.url?.split('?')[0])) return next();
        const controller = new AbortController();
        const abort = () => controller.abort();
        const close = () => { if (!res.writableFinished) abort(); };
        req.once('aborted', abort);
        res.once('close', close);
        try {
          const origin = `http://${req.headers.host}`;
          const origins = [...(server.resolvedUrls?.local ?? []), ...(server.resolvedUrls?.network ?? [])]
            .map((url) => new URL(url).origin);
          const request = new Request(new URL(req.url, origin), {
            method: req.method,
            headers: req.headers,
            body: ['GET', 'HEAD'].includes(req.method) ? undefined : Readable.toWeb(req),
            duplex: 'half',
            signal: controller.signal,
          });
          const response = await waitlistRequest(request, req.socket.remoteAddress, {
            ...environment,
            WAITLIST_ORIGINS: origins.join(','),
          });
          res.writeHead(response.status, Object.fromEntries(response.headers));
          res.end(await response.text());
        } catch {
          res.writeHead(503, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
          res.end(JSON.stringify({ message: 'The local signup endpoint is unavailable.' }));
        } finally {
          req.removeListener('aborted', abort);
          res.removeListener('close', close);
        }
      });
    },
  };
}
