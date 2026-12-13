import { defineConfig } from 'vite';
import { fileURLToPath } from 'node:url';

export default defineConfig({
  base: './',
  build: { license: { fileName: 'licenses.md' } },
  server: {
    host: '127.0.0.1',
    fs: { allow: ['.', fileURLToPath(new URL('../deployments/', import.meta.url))] },
  },
  preview: { host: '127.0.0.1' },
});
