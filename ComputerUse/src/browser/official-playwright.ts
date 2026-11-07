import { accessSync, constants, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import {
  NoDispatchError,
  type DispatchContext,
  type NativeMethod,
  type NativeProvider,
} from '../native/contract.js';

const METHODS = new Map<string, string>([
  ['browser_tabs', 'browser_tabs'],
  ['browser_snapshot', 'browser_snapshot'],
  ['browser_navigate', 'browser_navigate'],
  ['browser_click', 'browser_click'],
  ['browser_type', 'browser_type'],
]);

type Connection = { client: Client; transport: StdioClientTransport };

export type OfficialPlaywrightConfig =
  { mode: 'isolated' } | { mode: 'extension'; profileDirName: string; token?: string };

/** Exact upstream CLI flags; token goes only to the child environment. */
export function officialPlaywrightLaunch(config: OfficialPlaywrightConfig): {
  args: string[];
  extraEnv: Record<string, string>;
} {
  if (config.mode === 'isolated')
    return { args: ['--browser', 'chrome', '--headless', '--isolated'], extraEnv: {} };
  if (!/^(?:Default|Profile [1-9][0-9]*)$/.test(config.profileDirName))
    throw new Error('Chrome profile must be explicitly identified by its directory name');
  if (
    config.token !== undefined &&
    (!config.token || /\s/.test(config.token) || config.token.length > 512)
  )
    throw new Error('Invalid Playwright extension token');
  return {
    args: ['--extension', '--browser', 'chrome', '--profile-dir-name', config.profileDirName],
    extraEnv: config.token ? { PLAYWRIGHT_MCP_EXTENSION_TOKEN: config.token } : {},
  };
}

/**
 * One official Playwright MCP subprocess per authenticated ComputerUse
 * connection. An existing Chrome profile is never accessed unless extension
 * mode is explicitly configured. The official extension owns its pairing UI.
 * No custom relay, current-tab selection, or modifications to Playwright.
 */
export class OfficialPlaywrightProvider {
  private connected?: Connection;
  private starting?: Promise<Connection>;
  private generation = 0;
  private closed = false;
  private workspace?: string;

  constructor(
    private readonly cli: string,
    private readonly command = process.execPath,
    private readonly config: OfficialPlaywrightConfig = { mode: 'isolated' },
  ) {
    if (!cli.startsWith('/') || !command.startsWith('/'))
      throw new Error('Official Playwright executable paths must be absolute');
    accessSync(cli, constants.R_OK);
    accessSync(command, constants.X_OK);
    const info = JSON.parse(readFileSync(join(dirname(cli), 'package.json'), 'utf8')) as {
      name?: string;
      version?: string;
    };
    if (info.name !== '@playwright/mcp' || info.version !== '0.0.84')
      throw new Error('Official Playwright MCP must be the tested pinned 0.0.84 build');
    officialPlaywrightLaunch(this.config);
  }

  private async connection(): Promise<Connection> {
    if (this.closed) throw new NoDispatchError('Playwright session closed');
    if (this.connected) return this.connected;
    if (this.starting) return this.starting;
    const generation = this.generation;
    const workspace = mkdtempSync(join(tmpdir(), 'mvc-playwright-private-'));
    this.workspace = workspace;
    const launch = officialPlaywrightLaunch(this.config);
    const transport = new StdioClientTransport({
      command: this.command,
      args: [this.cli, ...launch.args],
      env: {
        HOME: process.env.HOME ?? '',
        PATH: process.env.PATH ?? '/usr/bin:/bin',
        TMPDIR: process.env.TMPDIR ?? '/tmp',
        LANG: process.env.LANG ?? 'en_US.UTF-8',
        ...launch.extraEnv,
      },
      stderr: 'pipe',
      cwd: workspace,
      maxBufferSize: 6 * 1024 * 1024,
    });
    // Drain but never log stderr; Playwright may include private page text.
    transport.stderr?.on('data', () => {});
    const client = new Client({ name: 'MacVoiceCompanion', version: '0.1.0' });
    this.starting = (async () => {
      try {
        await client.connect(transport);
        const list = await client.listTools(undefined, { timeout: 10000 });
        const available = new Set(list.tools.map((tool) => tool.name));
        if ([...METHODS.values()].some((tool) => !available.has(tool)))
          throw new Error('Official Playwright capability set incomplete');
        if (generation !== this.generation || this.closed)
          throw new NoDispatchError('Playwright connection belongs to retired generation');
        return (this.connected = { client, transport });
      } catch (error) {
        await transport.close().catch(() => {});
        rmSync(workspace, { recursive: true, force: true });
        throw error;
      }
    })().finally(() => {
      this.starting = undefined;
    });
    return this.starting;
  }

  async call(
    method: NativeMethod,
    args: Record<string, unknown>,
    context: DispatchContext,
  ): Promise<unknown> {
    const tool = METHODS.get(method);
    if (!tool) throw new NoDispatchError('Unsupported browser method');
    const generation = this.generation;
    context.authorize?.();
    if (context.signal.aborted || this.closed)
      throw new NoDispatchError('Browser operation cancelled before dispatch');
    const { client } = await this.connection();
    if (context.signal.aborted || this.closed || generation !== this.generation)
      throw new NoDispatchError('Browser session retired before input');
    // Do not accidentally assume browser_tabs' "(current)" is the foreground
    // Chrome tab. Explicit selection is mandatory for attached sessions.
    const result = await client.callTool({ name: tool, arguments: args }, undefined, {
      signal: context.signal,
      timeout: 15000,
      maxTotalTimeout: 15000,
    });
    if (context.signal.aborted || this.closed || generation !== this.generation)
      throw new Error('Browser operation completed after Stop; effect uncertain');
    const content: { type?: string; text?: string }[] = Array.isArray(result.content)
      ? result.content
      : [];
    const lines = content
      .filter((item) => item.type === 'text')
      .map((item) => item.text ?? '')
      .join('\n');
    if (result.isError) {
      if (method === 'browser_snapshot' || (method === 'browser_tabs' && args.action === 'list'))
        throw new NoDispatchError('Browser observation refused: ' + lines.slice(0, 250));
      throw new Error('Playwright refused or failed action; do not replay: ' + lines.slice(0, 250));
    }
    if (Buffer.byteLength(lines, 'utf8') > 120_000)
      throw new Error('Playwright output exceeds bounded response size');
    // MCP success is NOT an independent verification that the requested page
    // effect occurred. The calling agent must observe again.
    context.recordNativeCall?.({
      tool,
      outcome: 'completed',
      requestedDelivery: ['browser_click', 'browser_type', 'browser_navigate'].includes(method)
        ? 'background'
        : 'unspecified',
      actualDelivery: 'not_applicable',
      route: 'official_playwright_isolated',
      effect: 'unverified',
    });
    return lines;
  }

  async revoke(): Promise<void> {
    ++this.generation;
    const previous = this.connected;
    this.connected = undefined;
    const pending = this.starting;
    // SDK close waits for process exit, then SIGTERM/SIGKILL if necessary.
    await previous?.transport.close();
    if (pending) await pending.catch(() => {});
    if (this.workspace) {
      rmSync(this.workspace, { recursive: true, force: true });
      this.workspace = undefined;
    }
  }

  async close(): Promise<void> {
    this.closed = true;
    await this.revoke();
  }
}

/** All method routing remains behind the same JS cell / controller lease. */
export class NativeAndOfficialBrowserProvider implements NativeProvider {
  constructor(
    private readonly native: NativeProvider,
    private readonly browser?: OfficialPlaywrightProvider,
  ) {}

  async call(
    method: NativeMethod,
    args: Record<string, unknown>,
    context: DispatchContext,
  ): Promise<unknown> {
    if (METHODS.has(method)) {
      if (!this.browser)
        throw new NoDispatchError('Browser unavailable; official Playwright has not been enabled');
      return this.browser.call(method, args, context);
    }
    return this.native.call(method, args, context);
  }

  async revoke(): Promise<void> {
    const outcomes = await Promise.allSettled([this.browser?.revoke(), this.native.revoke?.()]);
    if (outcomes.some((item) => item.status === 'rejected'))
      throw new Error('Browser/native retirement unconfirmed');
  }

  async close(): Promise<void> {
    const outcomes = await Promise.allSettled([this.browser?.close(), this.native.close?.()]);
    if (outcomes.some((item) => item.status === 'rejected'))
      throw new Error('Browser/native shutdown unconfirmed');
  }
}
