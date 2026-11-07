import { execFile as rawExecFile } from 'node:child_process';
import { realpathSync, statSync } from 'node:fs';
import { promisify } from 'node:util';
import { NoDispatchError } from '../native/contract.js';
import type { TrustedBrowserInvocation } from './trusted-invocation.js';

const execFile = promisify(rawExecFile);
export type ForegroundChromeTab = { pid: number; url: string; title: string };
export type AuthorizedBrowserTab = { index: number; url: string; title: string; current: boolean };

const canonical = (address: string): string => {
  const parsed = new URL(address);
  if (!['http:', 'https:'].includes(parsed.protocol) || !parsed.hostname)
    throw new NoDispatchError('Browser tab has an unsupported URL');
  return parsed.href;
};

/** Parse the entire official browser_tabs(list) reply as one strict unit.
 * Any malformed or injected line invalidates the whole list, rather than
 * allowing a forged row to silently become an authorized tab.
 */
export function parseAuthorizedTabs(value: string): AuthorizedBrowserTab[] {
  const tabs: AuthorizedBrowserTab[] = [];
  if (value.length > 128_000) throw new NoDispatchError('Browser tab list too large');
  const lines = value.trim().split('\n');
  // Pinned official Playwright renders a bare list without a heading.
  for (const line of lines) {
    const match = line.match(
      /^- (\d{1,4}): (\(current\) )?\[([^\r\n]*)\]\((https?:\/\/[^\r\n]*)\)$/,
    );
    if (!match) throw new NoDispatchError('Malformed or untrusted browser tab-list row');
    const index = Number(match[1]);
    if (index > 1000 || index !== tabs.length)
      throw new NoDispatchError('Browser tab-list indices are inconsistent');
    try {
      tabs.push({ index, title: match[3], url: canonical(match[4]), current: Boolean(match[2]) });
    } catch {
      throw new NoDispatchError('Browser tab-list contains an unsupported URL');
    }
  }
  if (!tabs.length || tabs.filter((tab) => tab.current).length > 1)
    throw new NoDispatchError('Browser tab-list is empty or has ambiguous selection');
  return tabs;
}

export function matchAuthorizedTab(capturedURL: string, list: string): AuthorizedBrowserTab {
  const url = canonical(capturedURL);
  const matched = parseAuthorizedTabs(list).filter((tab) => tab.url === url);
  if (!matched.length)
    throw new NoDispatchError(
      'Foreground Chrome tab has not been authorized for this Playwright session',
    );
  if (matched.length !== 1)
    throw new NoDispatchError('More than one authorized tab has this URL; select a tab explicitly');
  return matched[0];
}

/** Fast native AX selection; no AppleScript, Chrome CDP, or focus changes. */
export class ForegroundChromeResolver {
  private readonly helper: string;
  private readonly profilePath: string;

  constructor(helper: string, approvedChromeProfile: string) {
    if (!helper.startsWith('/') || !approvedChromeProfile.startsWith('/'))
      throw new Error('Foreground locator and approved Chrome profile require absolute paths');
    this.helper = realpathSync(helper);
    this.profilePath = realpathSync(approvedChromeProfile);
    const stat = statSync(this.helper);
    if (!stat.isFile() || !(stat.mode & 0o111))
      throw new Error('Trusted foreground Chrome probe must be executable');
    if (!statSync(this.profilePath).isDirectory())
      throw new Error('Approved Chrome profile directory not found');
  }

  async sample(signal: AbortSignal): Promise<ForegroundChromeTab> {
    let stdout: string;
    try {
      ({ stdout } = await execFile(this.helper, [], {
        encoding: 'utf8',
        timeout: 1600,
        maxBuffer: 8192,
        signal,
      }));
    } catch {
      throw new NoDispatchError(
        'Foreground Chrome tab unavailable (Chrome must be focused and Accessibility authorized)',
      );
    }
    let value: unknown;
    try {
      value = JSON.parse(stdout);
    } catch {
      throw new NoDispatchError('Foreground Chrome probe returned invalid data');
    }
    if (!value || typeof value !== 'object') throw new NoDispatchError('Invalid foreground tab');
    const tab = value as Record<string, unknown>;
    if (
      typeof tab.pid !== 'number' ||
      !Number.isSafeInteger(tab.pid) ||
      tab.pid < 1 ||
      typeof tab.url !== 'string' ||
      tab.url.length > 4096 ||
      typeof tab.title !== 'string' ||
      tab.title.length > 4096
    )
      throw new NoDispatchError('Invalid foreground Chrome tab fields');
    const url = canonical(tab.url);

    // Do not confuse multiple Chrome profiles/processes. A paired session is
    // bound to a user-approved profile; our source-only integration currently
    // supports an explicit --user-data-dir launch, not the ordinary Chrome profile.
    let command: string;
    try {
      ({ stdout: command } = await execFile('/bin/ps', ['-p', String(tab.pid), '-o', 'command='], {
        encoding: 'utf8',
        timeout: 1000,
        maxBuffer: 4096,
        signal,
      }));
    } catch {
      throw new NoDispatchError('Cannot verify foreground Chrome profile identity');
    }
    const expected = `--user-data-dir=${this.profilePath}`;
    if (!command.includes(expected + ' ') && !command.trimEnd().endsWith(expected))
      throw new NoDispatchError('Foreground Chrome belongs to another or unverified profile');
    return { pid: tab.pid, url, title: tab.title };
  }

  /** Verify that the shortcut's exact Chrome process is still the paired
   * browser; do not require it to remain frontmost after Companion appears.
   */
  async verifyInvocation(
    value: TrustedBrowserInvocation,
    signal: AbortSignal,
  ): Promise<ForegroundChromeTab> {
    const age = Date.now() - Date.parse(value.capturedAt);
    if (!Number.isFinite(age) || age < -2000 || age > 180000)
      throw new NoDispatchError('Shortcut browser observation has expired; invoke Companion again');
    let command: string, launch: string;
    try {
      ({ stdout: command } = await execFile(
        '/bin/ps',
        ['-p', String(value.processID), '-o', 'command='],
        {
          encoding: 'utf8',
          timeout: 1000,
          maxBuffer: 4096,
          signal,
        },
      ));
      ({ stdout: launch } = await execFile(
        '/bin/ps',
        ['-p', String(value.processID), '-o', 'lstart='],
        {
          encoding: 'utf8',
          timeout: 1000,
          maxBuffer: 512,
          signal,
        },
      ));
    } catch {
      throw new NoDispatchError('Shortcut Chrome process no longer exists');
    }
    const expected = `--user-data-dir=${this.profilePath}`;
    if (!command.includes(expected + ' ') && !command.trimEnd().endsWith(expected))
      throw new NoDispatchError('Shortcut belongs to another Chrome profile');
    const launched = new Date(launch.trim()).getTime();
    if (
      !Number.isFinite(launched) ||
      Math.abs(launched - Date.parse(value.processLaunchedAt)) > 2500
    )
      throw new NoDispatchError('Chrome process restarted since the shortcut');
    return { pid: value.processID, url: canonical(value.url), title: '' };
  }
}
