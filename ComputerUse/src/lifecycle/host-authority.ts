import { randomBytes, timingSafeEqual } from 'node:crypto';
import { controlFailure, type ControlIssue } from '../shared/control-error.js';
import { NoDispatchError } from '../native/contract.js';
import type { TrustedBrowserInvocation } from '../browser/trusted-invocation.js';

export type HostEndReason = 'stop' | 'turn_end' | 'expired' | 'disconnect';
type Lease = {
  token: string;
  turnId: string;
  deadline: number;
  timer?: NodeJS.Timeout;
  browserInvocation?: TrustedBrowserInvocation;
};
export type HostReceipt = {
  error?: ControlIssue;
  phase: 'idle' | 'retiring' | 'failed' | 'closed';
  cleanup: 'confirmed' | 'pending' | 'unconfirmed';
};
type Retiring = {
  phase: 'retiring';
  lease?: Lease;
  destination: 'idle' | 'closed';
  completion: Promise<HostReceipt>;
};
type State =
  | { phase: 'idle'; last?: Lease }
  | { phase: 'active'; lease: Lease }
  | Retiring
  | { phase: 'failed'; lease?: Lease }
  | { phase: 'closed'; cleanup: 'confirmed' | 'unconfirmed' };
const same = (a: unknown, b: string) =>
  typeof a === 'string' &&
  /^[A-Za-z0-9_-]{43}$/.test(a) &&
  timingSafeEqual(Buffer.from(a), Buffer.from(b));

/** Only the inherited host channel can mint/revoke authority. Never expose this
 * owner or a host control credential to the evaluator or agent MCP tools. */
export class HostAuthority {
  private state: State = { phase: 'idle' };
  private readonly seenTurns = new Set<string>();
  private epoch = 0;
  constructor(
    private readonly retireRuntime: (reason: HostEndReason) => Promise<void>,
    private readonly cleanupTimeoutMs = 15000,
  ) {
    if (
      !Number.isSafeInteger(cleanupTimeoutMs) ||
      cleanupTimeoutMs < 1 ||
      cleanupTimeoutMs > 120000
    )
      throw new Error('Invalid host cleanup deadline');
  }
  begin(turnId: string, ttlMs: number, browserInvocation?: TrustedBrowserInvocation) {
    if (this.state.phase !== 'idle')
      throw new Error('Host authority unavailable until retirement is confirmed');
    if (
      !turnId.trim() ||
      turnId.length > 128 ||
      !Number.isSafeInteger(ttlMs) ||
      ttlMs < 1 ||
      ttlMs > 3600000
    )
      throw new Error('Invalid host turn or lifetime');
    if (this.seenTurns.has(turnId)) throw new Error('Host turn already used');
    if (this.seenTurns.size >= 4096)
      throw new Error('Host turn capacity reached; restart this connection');
    this.seenTurns.add(turnId);
    const lease: Lease = {
      token: randomBytes(32).toString('base64url'),
      turnId,
      deadline: performance.now() + ttlMs,
      browserInvocation,
    };
    this.state = { phase: 'active', lease };
    ++this.epoch;
    lease.timer = setTimeout(() => {
      if (this.state.phase === 'active' && this.state.lease === lease)
        void this.retire(lease, 'idle', 'expired');
    }, ttlMs);
    return { lease: lease.token, turnId, epoch: this.epoch, ttlMs };
  }
  /** Only the host-owned active turn may supply this historical observation. */
  currentBrowserInvocation(): TrustedBrowserInvocation | undefined {
    if (this.state.phase !== 'active' || performance.now() >= this.state.lease.deadline)
      return undefined;
    return this.state.lease.browserInvocation;
  }
  assert(token: unknown): void {
    const state = this.state;
    if (state.phase === 'active' && performance.now() >= state.lease.deadline) {
      void this.retire(state.lease, 'idle', 'expired');
    } else if (state.phase === 'active' && same(token, state.lease.token)) return;
    throw controlFailure(
      'authorization_denied',
      'authorization',
      'Current host turn authority is absent or expired. A new accepted turn is required; changing app names cannot repair it.',
      'reconnect',
    );
  }
  end(token: unknown, reason: HostEndReason = 'stop'): Promise<HostReceipt> {
    if (!['stop', 'turn_end'].includes(reason))
      return Promise.reject(new Error('Invalid host end reason'));
    const state = this.state;
    if (state.phase === 'active' && same(token, state.lease.token))
      return this.retire(state.lease, 'idle', reason);
    if (
      state.phase === 'retiring' &&
      state.destination === 'idle' &&
      state.lease &&
      same(token, state.lease.token)
    )
      return state.completion;
    // Explicit host retry can confirm a late/previously failed cleanup; it never grants input.
    if (state.phase === 'failed' && state.lease && same(token, state.lease.token))
      return this.retire(state.lease, 'idle', reason);
    if (state.phase === 'idle' && state.last && same(token, state.last.token))
      return Promise.resolve({ phase: 'idle', cleanup: 'confirmed' });
    return Promise.reject(new Error('Foreign or retired host turn'));
  }
  status() {
    if (this.state.phase === 'active' && performance.now() >= this.state.lease.deadline)
      void this.retire(this.state.lease, 'idle', 'expired');
    const state = this.state;
    return {
      phase: state.phase,
      epoch: this.epoch,
      cleanup:
        state.phase === 'retiring'
          ? 'pending'
          : state.phase === 'failed'
            ? 'unconfirmed'
            : state.phase === 'closed'
              ? state.cleanup
              : 'confirmed',
      ...(state.phase === 'active'
        ? { remainingMs: Math.max(0, state.lease.deadline - performance.now()) }
        : {}),
    };
  }
  disconnect(): Promise<HostReceipt> {
    const state = this.state;
    if (state.phase === 'closed')
      return Promise.resolve({ phase: 'closed', cleanup: state.cleanup });
    if (state.phase === 'retiring') {
      state.destination = 'closed';
      return state.completion;
    }
    return this.retire('lease' in state ? state.lease : undefined, 'closed', 'disconnect');
  }
  private retire(
    lease: Lease | undefined,
    destination: 'idle' | 'closed',
    reason: HostEndReason,
  ): Promise<HostReceipt> {
    if (lease?.timer) clearTimeout(lease.timer);
    let complete!: (receipt: HostReceipt) => void;
    const state: Retiring = {
      phase: 'retiring',
      lease,
      destination,
      completion: new Promise((resolve) => {
        complete = resolve;
      }),
    };
    // Fence admission synchronously, before any provider suspension.
    this.state = state;
    void (async (): Promise<HostReceipt> => {
      let timeout: NodeJS.Timeout | undefined;
      try {
        // Invoke retirement now: Runtime aborts its active signal before its
        // first await. Do not defer the fence to another microtask.
        const work = this.retireRuntime(reason);
        await Promise.race([
          work,
          new Promise<never>((_, reject) => {
            timeout = setTimeout(
              () => reject(new Error('Host cleanup deadline')),
              this.cleanupTimeoutMs,
            );
          }),
        ]);
        if (this.state !== state) throw new Error('Host retirement owner changed');
        this.state =
          state.destination === 'closed'
            ? { phase: 'closed', cleanup: 'confirmed' }
            : { phase: 'idle', last: lease };
        return { phase: state.destination, cleanup: 'confirmed' };
      } catch {
        if (this.state === state)
          this.state =
            state.destination === 'closed'
              ? { phase: 'closed', cleanup: 'unconfirmed' }
              : { phase: 'failed', lease };
        return {
          phase: state.destination === 'closed' ? 'closed' : 'failed',
          cleanup: 'unconfirmed',
          error: controlFailure(
            'cleanup_unconfirmed',
            'cleanup',
            'Cleanup is unconfirmed. Retry exact-session retirement over this control channel; do not replay input.',
            'reconnect',
            'unknown',
            'unconfirmed',
          ).issue,
        };
      } finally {
        if (timeout) clearTimeout(timeout);
      }
    })().then(complete);
    return state.completion;
  }
}
