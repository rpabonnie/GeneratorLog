import { defineConfig, devices } from '@playwright/test';
import { fileURLToPath } from 'url';

const backendRoot = fileURLToPath(new URL('../backend/', import.meta.url));

export default defineConfig({
  testDir: './tests',
  timeout: 60_000,
  globalSetup: './tests/global-setup.ts',
  workers: 1,
  use: {
    baseURL: 'http://localhost:4173',
    trace: 'on-first-retry',
    screenshot: 'only-on-failure',
    video: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE ? 'off' : 'retain-on-failure',
    launchOptions: { executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE },
  },
  webServer: [
    {
      command: 'node --import tsx src/index.ts',
      cwd: backendRoot,
      // Browser scenarios share one loopback IP; enforcement is tested in the API suite.
      env: { API_RATE_LIMIT: '100', HOST: '127.0.0.1' },
      url: 'http://localhost:3000',
      reuseExistingServer: !process.env.CI,
      stdout: 'pipe',
      stderr: 'pipe',
    },
    {
      command: 'pnpm dev --host localhost --port 4173',
      url: 'http://localhost:4173',
      reuseExistingServer: !process.env.CI,
      stdout: 'pipe',
      stderr: 'pipe',
    },
  ],
  projects: [
    {
      name: 'chromium',
      use: { ...devices['Desktop Chrome'] },
    },
  ],
});
