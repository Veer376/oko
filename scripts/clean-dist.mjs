#!/usr/bin/env node
import { rmSync, realpathSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// This directory contains only generated TypeScript outputs. Never follow a symlink.
const root = realpathSync(join(dirname(fileURLToPath(import.meta.url)), '..'));
const target = join(root, 'dist');
rmSync(target, { recursive: true, force: true, maxRetries: 0 });
