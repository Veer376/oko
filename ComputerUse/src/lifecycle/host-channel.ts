import { Socket } from 'node:net';
import { createHash } from 'node:crypto';
import { fstatSync } from 'node:fs';
import { StringDecoder } from 'node:string_decoder';
import { z } from 'zod';
import { trustedInvocationSchema } from '../browser/trusted-invocation.js';
import type { HostAuthority } from './host-authority.js';

const id = { id: z.number().int().min(1).max(Number.MAX_SAFE_INTEGER) };
const requestSchema = z.discriminatedUnion('method', [
  z
    .object({
      ...id,
      method: z.literal('begin'),
      turnId: z.string().trim().min(1).max(128),
      ttlMs: z.number().int().min(1).max(3600000),
      browserInvocation: trustedInvocationSchema.optional(),
    })
    .strict(),
  z
    .object({
      ...id,
      method: z.literal('end'),
      lease: z.string().regex(/^[A-Za-z0-9_-]{43}$/),
      reason: z.enum(['stop', 'turn_end']),
    })
    .strict(),
  z.object({ ...id, method: z.literal('status') }).strict(),
]);

/** Possession of a dedicated inherited duplex descriptor authenticates the host.
 * It is not a network listener, token file or agent-callable MCP endpoint. */
export function hostDescriptor(value: string | undefined): number | undefined {
  if (value === undefined) return;
  if (!/^[1-9][0-9]*$/.test(value)) throw new Error('Invalid inherited host descriptor');
  const fd = Number(value);
  if (!Number.isSafeInteger(fd) || fd < 3 || fd > 1024)
    throw new Error('Invalid inherited host descriptor');
  try {
    const stat = fstatSync(fd);
    if (!stat.isSocket() && !stat.isFIFO()) throw new Error();
  } catch {
    throw new Error('Inherited host control stream unavailable');
  }
  return fd;
}

/** Node accepts a write even when write() returns false (backpressure).
 * Protect the connection with a bounded output buffer instead of treating
 * an accepted frame as transport failure.
 */
export function writeHostFrame(
  socket: Pick<Socket, 'destroyed' | 'writableLength' | 'write'>,
  message: unknown,
): 'written' | 'closed' | 'overflow' {
  if (socket.destroyed) return 'closed';
  const frame = JSON.stringify(message) + '\n';
  const bytes = Buffer.byteLength(frame);
  if (bytes > 8192 || socket.writableLength + bytes > 256 * 1024) return 'overflow';
  socket.write(frame);
  return 'written';
}

export function attachHostChannel(
  fd: number,
  authority: HostAuthority,
  onDisconnect: (reason: 'disconnect' | 'protocol_error' | 'channel_error') => void,
) {
  const socket = new Socket({ fd, readable: true, writable: true });
  const decoder = new StringDecoder('utf8');
  let buffer = '',
    lastId = 0,
    pending = 0,
    disconnecting: Promise<unknown> | undefined;
  const receipts = new Map<number, { key: string; result: Promise<unknown> }>();
  const send = (message: unknown) => {
    if (socket.destroyed) return;
    try {
      if (writeHostFrame(socket, message) === 'overflow') lost('channel_error');
    } catch {
      lost('channel_error');
    }
  };
  const lost = (reason: 'disconnect' | 'protocol_error' | 'channel_error') => {
    if (disconnecting) return;
    disconnecting = authority.disconnect();
    socket.destroy();
    onDisconnect(reason);
  };
  socket.once('close', () => lost('disconnect'));
  socket.once('end', () => lost('disconnect'));
  socket.once('error', () => lost('channel_error'));
  socket.on('data', (chunk: Buffer) => {
    buffer += decoder.write(chunk);
    // Bound both incomplete frames and large batches before JSON parsing.
    if (Buffer.byteLength(buffer) > 65536) {
      lost('protocol_error');
      return;
    }
    while (!socket.destroyed) {
      const newline = buffer.indexOf('\n');
      if (newline < 0) {
        if (Buffer.byteLength(buffer) > 8192) lost('protocol_error');
        break;
      }
      const line = buffer.slice(0, newline);
      buffer = buffer.slice(newline + 1);
      if (Buffer.byteLength(line) > 8192 || ++pending > 16) {
        lost('protocol_error');
        break;
      }
      let request: z.infer<typeof requestSchema>;
      try {
        request = requestSchema.parse(JSON.parse(line));
      } catch {
        lost('protocol_error');
        break;
      }
      // Idempotency requires exact request equality, but the host-only
      // browser snapshot may contain a private URL. Retain only a digest.
      const key = createHash('sha256').update(JSON.stringify(request)).digest('hex'),
        cached = receipts.get(request.id);
      let result: Promise<unknown>;
      if (cached) {
        if (cached.key !== key) {
          lost('protocol_error');
          break;
        }
        result = cached.result;
      } else if (request.id <= lastId) {
        result = Promise.resolve({
          id: request.id,
          error: 'Control receipt expired; operation not replayed',
        });
      } else {
        lastId = request.id;
        // Invoke synchronously so end fences a following begin in this batch.
        try {
          const value =
            request.method === 'begin'
              ? authority.begin(request.turnId, request.ttlMs, request.browserInvocation)
              : request.method === 'end'
                ? authority.end(request.lease, request.reason)
                : authority.status();
          result = Promise.resolve(value).then(
            (value) => ({ id: request.id, result: value }),
            () => ({ id: request.id, error: 'Host control request refused' }),
          );
        } catch {
          result = Promise.resolve({ id: request.id, error: 'Host control request refused' });
        }
        receipts.set(request.id, { key, result });
        while (receipts.size > 256) receipts.delete(receipts.keys().next().value!);
      }
      void result.then(send).finally(() => {
        --pending;
      });
    }
  });
  send({ event: 'ready', protocol: 1 });
  return socket;
}
