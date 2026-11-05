import { defineConfig } from 'vite';
import { resolve } from 'node:path';

export default defineConfig({
  root: resolve(import.meta.dirname),
  build: { outDir: 'dist', emptyOutDir: true },
  server: { host: '127.0.0.1', strictPort: true, port: 5178 },
});
