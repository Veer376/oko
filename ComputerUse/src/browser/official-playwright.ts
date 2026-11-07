import { execFileSync } from 'node:child_process';
import { accessSync, constants, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { ForegroundChromeResolver, matchAuthorizedTab } from './foreground-tab.js';
import type { TrustedBrowserInvocation } from './trusted-invocation.js';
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
export type OfficialPlaywrightOptions =
  | { mode?: 'isolated' }
  | { mode: 'extension'; profileDirName: string; token?: string }
  | {
      mode: 'paired_test';
      profilePath: string;
      helperPath: string;
      profileDirName?: string;
      noTabGroup?: boolean;
    };

// Preserve main's tested upstream-only launch contract while the experimental
// paired_test mode remains available exclusively to isolated QA profiles.
export type OfficialPlaywrightConfig =
  { mode: 'isolated' } | { mode: 'extension'; profileDirName: string; token?: string };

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

const PINNED_OFFICIAL_NO_GROUP_SHA = '404be8eb89abecff77a55152b6d843d140c78372';

/**
 * One official Playwright MCP subprocess per authenticated ComputerUse
 * connection. Normal Chrome extension mode is explicitly opt-in and bound
 * to a validated named profile. Only the official extension's approved tab
 * group is available; no direct Chrome CDP attachment is used.
 */
export class OfficialPlaywrightProvider {
  private connected?: Connection;
  private starting?: Promise<Connection>;
  private generation = 0;
  private closed = false;
  private workspace?: string;
  private readonly foreground?: ForegroundChromeResolver;
  private trustedInvocation?: () => TrustedBrowserInvocation | undefined;

  bindTrustedInvocation(reader: () => TrustedBrowserInvocation | undefined): void {
    this.trustedInvocation = reader;
  }

  constructor(
    private readonly cli: string,
    private readonly command = process.execPath,
    private readonly options: OfficialPlaywrightOptions = { mode: 'isolated' },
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
    if (options.mode === 'extension') {
      if (!/^(?:Default|Profile [1-9][0-9]*)$/.test(options.profileDirName))
        throw new Error('Chrome extension mode requires a validated profile directory name');
      if (
        options.token !== undefined &&
        (!options.token || /\s/.test(options.token) || options.token.length > 512)
      )
        throw new Error('Invalid Playwright extension authorization token');
    }
    if (options.mode === 'paired_test') {
      this.foreground = new ForegroundChromeResolver(options.helperPath, options.profilePath);
      if (options.profileDirName && !/^[A-Za-z0-9 _-]{1,50}$/.test(options.profileDirName))
        throw new Error('Invalid Chrome profile directory name');
      if (options.noTabGroup) {
        const revision = execFileSync('/usr/bin/git', ['-C', dirname(cli), 'rev-parse', 'HEAD'], {
          encoding: 'utf8',
          timeout: 2000,
        }).trim();
        if (revision !== PINNED_OFFICIAL_NO_GROUP_SHA)
          throw new Error('No-tab-group requires the audited official Playwright source revision');
      }
    }
  }

  private async connection(): Promise<Connection> {
    if (this.closed) throw new NoDispatchError('Playwright session closed');
    if (this.connected) return this.connected;
    if (this.starting) return this.starting;
    const generation = this.generation;
    const workspace = mkdtempSync(join(tmpdir(), 'mvc-playwright-private-'));
    this.workspace = workspace;
    const args =
      this.options.mode === 'extension'
        ? [
            this.cli,
            '--extension',
            '--browser',
            'chrome',
            '--profile-dir-name',
            this.options.profileDirName,
          ]
        : this.options.mode === 'paired_test'
          ? [
              this.cli,
              '--extension',
              '--user-data-dir',
              this.options.profilePath,
              '--profile-dir-name',
              this.options.profileDirName ?? 'Default',
              ...(this.options.noTabGroup ? ['--no-tab-group'] : []),
            ]
          : [this.cli, '--browser', 'chrome', '--headless', '--isolated'];
    const transport = new StdioClientTransport({
      command: this.command,
      args,
      env: {
        HOME: process.env.HOME ?? '',
        PATH: process.env.PATH ?? '/usr/bin:/bin',
        TMPDIR: process.env.TMPDIR ?? '/tmp',
        LANG: process.env.LANG ?? 'en_US.UTF-8',
        ...(this.options.mode === 'extension' && this.options.token
          ? { PLAYWRIGHT_MCP_EXTENSION_TOKEN: this.options.token }
          : {}),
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

  private async currentTab(context: DispatchContext, recordReceipt = true): Promise<string> {
    if (!this.foreground)
      throw new NoDispatchError(
        'Foreground tab requires an explicitly authorized Chrome extension session',
      );
    const generation = this.generation;
    context.authorize?.();
    if (context.signal.aborted || this.closed)
      throw new NoDispatchError('Browser observation cancelled before dispatch');
    // Capture first: opening an extension approval window may itself take
    // focus. Never use the extension UI as the original foreground tab.
    const shortcut = this.trustedInvocation?.();
    const first = shortcut
      ? await this.foreground.verifyInvocation(shortcut, context.signal)
      : await this.foreground.sample(context.signal);
    const { client } = await this.connection();
    if (context.signal.aborted || this.closed || generation !== this.generation)
      throw new NoDispatchError('Browser connection retired before tab discovery');
    const readTool = async (name: string, args: Record<string, unknown>): Promise<string> => {
      const result = await client.callTool({ name, arguments: args }, undefined, {
        signal: context.signal,
        timeout: 12000,
        maxTotalTimeout: 12000,
      });
      const content: { type?: string; text?: string }[] = Array.isArray(result.content)
        ? result.content
        : [];
      if (result.isError) throw new NoDispatchError('Authorized browser tab observation failed');
      return content
        .filter((item) => item.type === 'text')
        .map((item) => item.text ?? '')
        .join('\n');
    };
    // The AX observation uses only the already-focused Chrome process. It
    // does not reveal or authorize any other tab in the user's browser.
    const listing = await readTool('browser_tabs', { action: 'list' });
    if (this.options.mode === 'paired_test' && process.env.COMPANION_TEST_TAB_SHAPE === '1') {
      const shape = listing
        .split('\n')
        .map((line) =>
          line
            .replace(/\[[^\]\r\n]*\]\(https?:\/\/[^)\r\n]*\)/g, '[TITLE](URL)')
            .replace(/https?:\/\/\S+/g, 'URL')
            .replace(/chrome-extension:\/\/\S+/g, 'EXTENSION_URL'),
        )
        .join(' | ');
      process.stderr.write(
        'QA_ONLY tab-list shape: ' + JSON.stringify(shape.slice(0, 1200)) + '\n',
      );
    }
    const matched = matchAuthorizedTab(first.url, listing);
    const second = shortcut
      ? await this.foreground.verifyInvocation(shortcut, context.signal)
      : await this.foreground.sample(context.signal);
    if (first.pid !== second.pid || first.url !== second.url)
      throw new NoDispatchError('Chrome tab changed during authorization check; observe again');
    if (this.closed || generation !== this.generation || context.signal.aborted)
      throw new NoDispatchError('Browser session retired before selecting tab');
    // The common case is already selected. Avoid an unnecessary MCP roundtrip
    // and any tab activation/focus side-effect in that case.
    if (!matched.current)
      await readTool('browser_tabs', { action: 'select', index: matched.index });
    if (this.closed || generation !== this.generation || context.signal.aborted)
      throw new Error('Tab selection completed after Stop; effect uncertain');
    if (recordReceipt)
      context.recordNativeCall?.({
        tool: 'browser_current_tab',
        outcome: 'completed',
        requestedDelivery: 'unspecified',
        actualDelivery: 'not_applicable',
        route: 'official_playwright_authorized_extension',
        effect: 'unverified',
      });
    return JSON.stringify({
      index: matched.index,
      title: matched.title,
      url: first.url,
      source: shortcut ? 'shortcut_chrome_ax' : 'foreground_chrome_ax',
      authorized: true,
    });
  }

  async call(
    method: NativeMethod,
    args: Record<string, unknown>,
    context: DispatchContext,
  ): Promise<unknown> {
    if (method === 'browser_current_tab') return this.currentTab(context);
    if (this.options.mode === 'paired_test' && method === 'browser_tabs') {
      if (args.action !== 'list')
        throw new NoDispatchError(
          'The paired browser is limited to the invocation tab; explicit tab selection/new tabs are unavailable',
        );
      // Do not return the extension's full browser-wide tab catalogue.
      // The official extension grants a broad connection; CUA is narrower.
      return this.currentTab(context, false);
    }
    const tool = METHODS.get(method);
    if (!tool) throw new NoDispatchError('Unsupported browser method');
    const generation = this.generation;
    context.authorize?.();
    if (context.signal.aborted || this.closed)
      throw new NoDispatchError('Browser operation cancelled before dispatch');
    if (
      this.foreground &&
      ['browser_snapshot', 'browser_navigate', 'browser_click', 'browser_type'].includes(method)
    )
      await this.currentTab(context, false);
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
        throw new NoDispatchError('Authorized browser observation failed; no page text retained');
      // MCP errors can embed private page content or URLs. Do not copy their
      // text into agent-visible errors or standard diagnostic metadata.
      throw new Error('Playwright action refused or failed; effect may be unknown. Do not replay.');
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
      route:
        this.options.mode === 'paired_test'
          ? 'official_playwright_authorized_extension'
          : 'official_playwright_isolated',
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

  bindTrustedInvocation(reader: () => TrustedBrowserInvocation | undefined): void {
    this.browser?.bindTrustedInvocation(reader);
  }

  async call(
    method: NativeMethod,
    args: Record<string, unknown>,
    context: DispatchContext,
  ): Promise<unknown> {
    if (METHODS.has(method) || method === 'browser_current_tab') {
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
