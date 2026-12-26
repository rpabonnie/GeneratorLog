import { defineConfig } from 'vitest/config';

// Integration tests clear data. Refuse credentials for anything except a
// deliberately disposable loopback database before loading the test files.
const url = process.env.DATABASE_URL && new URL(process.env.DATABASE_URL);
if (
  !url || !['postgres:', 'postgresql:'].includes(url.protocol) ||
  !['localhost', '127.0.0.1', '[::1]'].includes(url.hostname) ||
  !/^\/[a-zA-Z0-9_]+_test$/.test(url.pathname) ||
  (url.search !== '' && url.search !== '?sslmode=disable') ||
  process.env.SMTP_HOST
) {
  throw new Error('Tests require DATABASE_URL for a disposable loopback *_test database and SMTP_HOST unset.');
}
// dotenv must not pick up an SMTP server from a developer's backend/.env.
process.env.SMTP_HOST = '';

export default defineConfig({
  test: {
    globals: true,
    environment: 'node',
    include: ['tests/**/*.test.ts'],
    clearMocks: true,
    // Tests share a real PostgreSQL DB; run files sequentially to avoid interference
    fileParallelism: false,
  },
});
