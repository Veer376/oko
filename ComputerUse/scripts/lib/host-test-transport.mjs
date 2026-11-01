// Acceptance-only launcher: independent agent MCP and trusted inherited host pipe.
import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { issueFromWire, ControlFailure } from '../../dist/shared/control-error.js';
import { JSONRPCMessageSchema } from '@modelcontextprotocol/sdk/types.js';

export class HostTestTransport {
  constructor(args, { cwd, env, executable = process.execPath } = {}) {
    this.args = args;
    this.cwd = cwd;
    this.env = env;
    this.executable = executable;
    this.sequence = 0;
    this.pending = new Map();
  }
  async start() {
    if (this.child) throw Error('Acceptance transport already started');
    this.ready = new Promise((resolve, reject) => {
      this.readyResolve = resolve;
      this.readyReject = reject;
    });
    this.child = spawn(this.executable, this.args, {
      cwd: this.cwd,
      env: this.env ?? {
        PATH: process.env.PATH,
        HOME: process.env.HOME,
        TMPDIR: process.env.TMPDIR,
      },
      stdio: ['pipe', 'pipe', 'pipe', 'pipe'],
    });
    this.exited = new Promise((resolve) => {
      this.child.once('exit', (code, signal) => {
        this.exit = { code, signal };
        this.rejectPending();
        this.readyReject(Error('Host test process exited'));
        resolve(this.exit);
        this.onclose?.();
      });
    });
    this.child.once('error', () => {
      this.readyReject(Error('Host test process failed'));
      this.rejectPending();
    });
    this.child.stdin.on('error', () => this.onerror?.(Error('MCP input unavailable')));
    this.child.stdio[3].on('error', () => this.rejectPending());
    this.child.stderr.on('data', (bytes) => {
      // Keep only closed error categories, never raw stderr or credentials.
      const text = bytes.toString('utf8');
      for (const code of [
        'ERR_MODULE_NOT_FOUND',
        'ERR_INVALID_FD_TYPE',
        'ENOENT',
        'EACCES',
        'SyntaxError',
        'Invalid inherited host descriptor',
        'Inherited host control stream unavailable',
      ])
        if (text.includes(code)) this.startupCategory = code;
    });
    createInterface({ input: this.child.stdout }).on('line', (line) => {
      try {
        this.onmessage?.(JSONRPCMessageSchema.parse(JSON.parse(line)));
      } catch {
        this.onerror?.(Error('Invalid MCP test frame'));
      }
    });
    createInterface({ input: this.child.stdio[3] }).on('line', (line) => {
      try {
        const message = JSON.parse(line);
        if (message.event === 'startup_failed') {
          const issue = issueFromWire(message.error);
          if (issue) {
            this.startupIssue = issue;
            this.readyReject(new ControlFailure('Trusted bootstrap failed: ' + issue.code, issue));
            return;
          }
        }
        if (message.event === 'ready' && message.protocol === 1) {
          this.readyResolve();
          return;
        }
        const entry = this.pending.get(message.id);
        if (!entry) return;
        this.pending.delete(message.id);
        clearTimeout(entry.timer);
        if (message.error) entry.reject(Error('Host test control refused'));
        else entry.resolve(message.result);
      } catch {
        this.rejectPending();
      }
    });
    let timer;
    try {
      await Promise.race([
        this.ready,
        new Promise((_, reject) => {
          timer = setTimeout(() => reject(Error('Host test startup timeout')), 10000);
        }),
      ]);
    } catch (error) {
      await this.close().catch(() => {});
      throw error;
    } finally {
      clearTimeout(timer);
    }
  }
  rejectPending() {
    for (const entry of this.pending.values()) {
      clearTimeout(entry.timer);
      entry.reject(Error('Host test channel closed'));
    }
    this.pending.clear();
  }
  async send(message) {
    if (!this.child || this.exit) throw Error('MCP test process unavailable');
    await new Promise((resolve, reject) =>
      this.child.stdin.write(JSON.stringify(message) + '\n', (error) =>
        error ? reject(Error('MCP test write failed')) : resolve(),
      ),
    );
  }
  control(method, args = {}) {
    if (!this.child || this.exit) return Promise.reject(Error('Host test process unavailable'));
    const id = ++this.sequence;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(Error('Host test control acknowledgement timeout'));
      }, 20000);
      this.pending.set(id, { resolve, reject, timer });
      this.child.stdio[3].write(JSON.stringify({ id, method, ...args }) + '\n', (error) => {
        if (!error) return;
        this.pending.delete(id);
        clearTimeout(timer);
        reject(Error('Host test control write failed'));
      });
    });
  }
  close() {
    return (this.closing ??= (async () => {
      if (!this.child) return;
      this.child.stdin.end();
      this.child.stdio[3].end();
      let timer;
      try {
        await Promise.race([
          this.exited,
          new Promise((_, reject) => {
            timer = setTimeout(() => reject(Error('Host test shutdown unconfirmed')), 20000);
          }),
        ]);
        if (this.exit.code !== 0) throw Error('Host test process exited without clean shutdown');
      } catch (error) {
        this.child.kill('SIGKILL');
        await this.exited;
        throw error;
      } finally {
        clearTimeout(timer);
        this.rejectPending();
      }
    })());
  }
}
