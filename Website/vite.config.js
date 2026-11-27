import { copyFileSync, mkdirSync, readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { defineConfig } from 'vite';
import { brandFile, fontLicense, pages, sharedAssets } from './scripts/shared-assets.mjs';
import { waitlistDev } from './scripts/waitlist-dev.mjs';

const root = import.meta.dirname;
const settings = readFileSync(resolve(root, '..', brandFile), 'utf8');
const appName = (process.env.APP_DISPLAY_NAME ?? settings.match(/^APP_DISPLAY_NAME[ \t]*=[ \t]*(.*)$/m)?.[1])?.trim();
if (!appName) throw new Error(`Set APP_DISPLAY_NAME in ${brandFile}.`);

const entities = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
const escapedName = appName.replace(/[&<>"']/g, (character) => entities[character]);
const preview = JSON.parse(readFileSync(resolve(root, 'releases/preview.json'), 'utf8'));
const replacements = {
  app_name: escapedName,
  preview_version: preview.version,
  preview_build: String(preview.build),
  preview_size: String(Math.round(preview.bytes / 1024 ** 2)),
  preview_download_url: preview.downloadURL,
  preview_checksum_url: preview.checksumURL,
  preview_sha256: preview.sha256,
};

// Use the same files at their real URLs in Vite's dev server and in production.
const publicDir = resolve(root, 'assets/public');
for (const [destination, source] of Object.entries({
  ...sharedAssets,
  'assets/public/geist-license.txt': fontLicense,
})) {
  const target = resolve(root, destination);
  mkdirSync(dirname(target), { recursive: true });
  copyFileSync(resolve(root, '..', source), target);
}

export default defineConfig({
  root,
  publicDir,
  appType: 'mpa',
  build: {
    rolldownOptions: { input: pages.map((page) => resolve(root, page)) },
  },
  plugins: [waitlistDev(), {
    name: 'oko-brand',
    transformIndexHtml: {
      order: 'pre',
      handler: (html) => html.replace(/\{\{([a-z0-9_]+)\}\}/g, (token, key) => replacements[key] ?? token),
    },
  }],
});
