#!/usr/bin/env node
import { realpathSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js';

import { DiagnosticJournal } from './diagnostics/journal.js';
import {
  fileHash,
  retireConnectionMarker,
  runtimeBuildHash,
  verifyConfiguration,
} from './installation.js';
import { DesktopLease } from './lifecycle/desktop-lease.js';
import { attachHostChannel, hostDescriptor } from './lifecycle/host-channel.js';
import { createServer } from './mcp-session.js';
import { UpstreamClient } from './native/client.js';
import { UpstreamNativeProvider } from './native/provider.js';
import {
  NativeAndOfficialBrowserProvider,
  OfficialPlaywrightProvider,
} from './browser/official-playwright.js';

export { createServer } from './mcp-session.js';
export { retireConnectionMarker, verifyConfiguration } from './installation.js';

export async function main() {
  // Read the bootstrap configuration before opening any transports.
  const hostFd = hostDescriptor(process.env.COMPANION_CUA_HOST_FD);
  if (
    process.env.COMPANION_CUA_NATIVE_PROVIDER &&
    process.env.COMPANION_CUA_NATIVE_PROVIDER !== 'upstream'
  )
    throw new Error('Only upstream CuaDriver is supported');
  const executable = process.env.COMPANION_CUA_UPSTREAM_EXECUTABLE;
  if (!executable || !executable.startsWith('/'))
    throw new Error('An absolute COMPANION_CUA_UPSTREAM_EXECUTABLE is required');
  const homeDir =
    process.env.COMPANION_CUA_HOME ??
    join(homedir(), 'Library', 'Application Support', 'CompanionComputerUse');
  const foregroundPolicy = process.env.COMPANION_CUA_FOREGROUND ?? 'deny';
  if (!['allow', 'deny'].includes(foregroundPolicy)) throw new Error('Invalid foreground policy');
  const coordinatePolicy = process.env.COMPANION_CUA_COORDINATES ?? 'deny';
  if (coordinatePolicy !== 'allow' && coordinatePolicy !== 'deny')
    throw new Error('Invalid coordinate policy');
  const selectedApps: unknown = JSON.parse(process.env.COMPANION_CUA_SELECTED_APPS ?? '[]');
  if (
    !Array.isArray(selectedApps) ||
    !selectedApps.every((value) => typeof value === 'string' && value.length)
  )
    throw new Error('Selected app scope must be an array of nonempty strings');

  const options: ConstructorParameters<typeof UpstreamNativeProvider>[0] = {
    command: executable,
    args: [
      'mcp',
      ...(process.env.COMPANION_CUA_UPSTREAM_SOCKET
        ? ['--socket', process.env.COMPANION_CUA_UPSTREAM_SOCKET]
        : []),
    ],
    coordinatePolicy,
    selectedApps,
    env: { PATH: process.env.PATH ?? '/usr/bin:/bin', HOME: homedir() },
  };
  const nativeProvider = new UpstreamNativeProvider(options, new UpstreamClient(options));
  const playwrightCLI = process.env.COMPANION_OFFICIAL_PLAYWRIGHT_CLI;
  const browserMode = process.env.COMPANION_OFFICIAL_PLAYWRIGHT_MODE;
  if (browserMode && !['isolated', 'paired_test', 'extension'].includes(browserMode))
    throw new Error('Unsupported official Playwright mode');
  if (playwrightCLI && !browserMode)
    throw new Error('Official Playwright requires an explicit mode');
  if ((browserMode === 'paired_test' || browserMode === 'extension') && !playwrightCLI)
    throw new Error('Paired browser requires a pinned official Playwright CLI');
  const personalProfileName = process.env.COMPANION_OFFICIAL_PLAYWRIGHT_PROFILE_DIR_NAME;
  const personalExtensionToken = process.env.COMPANION_OFFICIAL_PLAYWRIGHT_EXTENSION_TOKEN;
  if (browserMode === 'extension') {
    if (!personalProfileName)
      throw new Error('Existing Chrome extension pairing needs an explicitly named profile');
    if (
      process.env.COMPANION_BROWSER_TEST_PROFILE ||
      process.env.COMPANION_BROWSER_FOREGROUND_HELPER
    )
      throw new Error('Existing Chrome mode must not inherit isolated QA foreground settings');
  } else if (personalProfileName || personalExtensionToken) {
    throw new Error('Personal Chrome options require explicit extension mode');
  }
  let browserOptions: ConstructorParameters<typeof OfficialPlaywrightProvider>[2] = {
    mode: 'isolated',
  };
  if (browserMode === 'paired_test') {
    const profilePath = process.env.COMPANION_BROWSER_TEST_PROFILE;
    const helperPath = process.env.COMPANION_BROWSER_FOREGROUND_HELPER;
    // The installed app must not silently acquire control of a normal Chrome
    // profile. Only an isolated, explicitly approved QA profile is accepted.
    const testRoot = realpathSync(join(homeDir, '.local-system', 'scratch')) + '/';
    if (!profilePath || !helperPath)
      throw new Error('Paired browser QA requires both profile and foreground helper');
    const canonicalProfile = realpathSync(profilePath);
    const canonicalHelper = realpathSync(helperPath);
    if (!canonicalProfile.startsWith(testRoot) || !canonicalHelper.startsWith(testRoot))
      throw new Error('Paired browser QA requires an isolated scratch profile and locator');
    browserOptions = {
      mode: 'paired_test',
      profilePath: canonicalProfile,
      helperPath: canonicalHelper,
      noTabGroup: process.env.COMPANION_BROWSER_NO_TAB_GROUP === '1',
    };
  }
  if (browserMode === 'extension')
    browserOptions = {
      mode: 'extension',
      profileDirName: personalProfileName!,
      token: personalExtensionToken,
    };
  const provider = new NativeAndOfficialBrowserProvider(
    nativeProvider,
    playwrightCLI
      ? new OfficialPlaywrightProvider(playwrightCLI, process.execPath, browserOptions)
      : undefined,
  );
  const diagnostics = new DiagnosticJournal(join(homeDir, 'diagnostics'), {
    runtimeBuild: await runtimeBuildHash(dirname(fileURLToPath(import.meta.url))),
    configuredNativeBuild: await fileHash(executable),
  });
  const leasePath = process.env.COMPANION_CUA_DESKTOP_LEASE;
  const desktopLease = leasePath
    ? new DesktopLease(leasePath, process.env.COMPANION_CUA_BOOT_SESSION_UUID)
    : undefined;
  const { server, closeRuntime, authority } = createServer(provider, diagnostics, {
    hostControlled: hostFd !== undefined,
    validateConfiguration: process.env.COMPANION_CUA_CONNECTION_PROFILE
      ? () =>
          verifyConfiguration(
            process.env.COMPANION_CUA_CONNECTION_PROFILE!,
            process.env.COMPANION_CUA_CONNECTION_PROFILE_SHA256!,
          )
      : undefined,
    desktopLease,
    status: async () => ({
      release: process.env.COMPANION_CUA_RELEASE ?? 'development',
      nativeProvider: 'upstream',
      browserProvider: playwrightCLI
        ? browserMode === 'paired_test'
          ? 'official_playwright_extension_qa'
          : browserMode === 'extension'
            ? 'official_playwright_extension'
            : 'official_playwright_isolated'
        : 'disabled',
      nativeTransport: 'mcp',
      foregroundPolicy: 'background_only',
      coordinatePolicy,
      selectedApps,
      readiness: process.env.COMPANION_CUA_RELEASE ? 'bootstrap_verified' : 'not_probed',
      nativeCapabilities: {
        exactWindowBinding: true,
        paste: false,
        selectText: 'driver_advertised',
        heldInput: false,
        modifiedClick: false,
        drag: false,
        fractionalPageScroll: false,
      },
      permissions: { availability: 'not_probed', attribution: 'upstream_driver' },
    }),
  });
  // Bind only the immutable observation authenticated by the host-owned
  // control channel. It is absent after Stop or turn retirement.
  provider.bindTrustedInvocation(() => authority?.currentBrowserInvocation());

  let hostChannel: ReturnType<typeof attachHostChannel> | undefined;
  let shutdownPromise: Promise<void> | undefined;
  const shutdown = () => {
    if (!shutdownPromise) {
      shutdownPromise = closeRuntime()
        .then(
          async () => {
            await server.close();
            const marker = process.env.COMPANION_CUA_CONNECTION_MARKER;
            if (marker)
              await retireConnectionMarker(marker, {
                pid: process.pid,
                release: process.env.COMPANION_CUA_RELEASE,
                bootSessionUUID: process.env.COMPANION_CUA_BOOT_SESSION_UUID,
              });
          },
          () => {
            process.exitCode = 1;
          },
        )
        .catch(() => {
          process.stderr.write('Server shutdown incomplete\n');
          process.exitCode = 1;
        })
        .finally(() => hostChannel?.destroy());
    }
    return shutdownPromise;
  };

  server.onclose = () => void shutdown();
  const signalShutdown = () =>
    void shutdown().then(() => process.exit(Number(process.exitCode ?? 1)));
  process.once('SIGINT', signalShutdown);
  process.once('SIGTERM', signalShutdown);
  process.stdin.once('end', () => void shutdown());
  if (hostFd !== undefined)
    hostChannel = attachHostChannel(hostFd, authority!, (reason) => {
      if (reason !== 'disconnect') process.exitCode = 1;
      void shutdown();
    });
  await server.connect(new StdioServerTransport());
}

if (process.argv[1] && fileURLToPath(import.meta.url) === realpathSync(process.argv[1]))
  main().catch((error) => {
    process.stderr.write(`${error instanceof Error ? error.message : String(error)}\n`);
    process.exitCode = 1;
  });
