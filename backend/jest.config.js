/** @type {import('jest').Config} */
const base = {
  preset: 'ts-jest',
  testEnvironment: 'node',
  transform: { '^.+\\.ts$': ['ts-jest', { tsconfig: 'tsconfig.json', diagnostics: true }] },
};

module.exports = {
  testTimeout: 60000,
  projects: [
    { ...base, displayName: 'unit', testMatch: ['<rootDir>/src/**/*.spec.ts'] },
    {
      ...base,
      displayName: 'e2e',
      testMatch: ['<rootDir>/test/e2e/**/*.e2e-spec.ts'],
      setupFiles: ['<rootDir>/test/setup-env.ts'],
    },
    {
      ...base,
      displayName: 'db',
      testMatch: ['<rootDir>/test/db/**/*.db-spec.ts'],
      globalSetup: '<rootDir>/test/db/global-setup.ts',
      globalTeardown: '<rootDir>/test/db/global-teardown.ts',
    },
  ],
  collectCoverageFrom: ['src/**/*.ts', '!src/main.ts'],
};
