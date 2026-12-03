import js from '@eslint/js';
import prettier from 'eslint-config-prettier';
import svelte from 'eslint-plugin-svelte';
import globals from 'globals';
import ts from 'typescript-eslint';

export default ts.config(
  { ignores: ['.svelte-kit/', 'build/', 'src-tauri/', 'crates/', 'target/', 'src/lib/ipc/bindings.ts'] },
  js.configs.recommended,
  ...ts.configs.recommended,
  ...svelte.configs.recommended,
  prettier,
  ...svelte.configs.prettier,
  {
    languageOptions: { globals: { ...globals.browser, ...globals.node } },
    rules: {
      'no-undef': 'off',
      '@typescript-eslint/no-unused-vars': ['error', { argsIgnorePattern: '^_', varsIgnorePattern: '^_' }],
      // Routes are resolved through our own typed `href()` helper.
      'svelte/no-navigation-without-resolve': 'off',
    },
  },
  { files: ['scripts/**'], rules: { '@typescript-eslint/ban-ts-comment': 'off' } },
  {
    // The M0 design mock (`$lib/mock`) is for the browser build and the design-system pages only: the app
    // must never show its titles, counts or downloads. Shared types live in `$lib/types/title`. The title
    // route reaches the mock pages through a lazy `import()` outside Tauri, which this rule does not cover.
    files: ['src/**/*.ts', 'src/**/*.svelte'],
    ignores: ['src/lib/mock/**', 'src/routes/(app)/dev/**', 'src/routes/dev/**', 'src/**/*.test.ts'],
    rules: {
      'no-restricted-imports': [
        'error',
        {
          patterns: [
            {
              group: ['$lib/mock', '$lib/mock/**', '**/mock/data', '**/mock/title/**'],
              message:
                'Design-mock data must not reach the app. Use the real stores/APIs; types are in $lib/types/title.',
            },
          ],
        },
      ],
    },
  },
  {
    files: ['**/*.svelte', '**/*.svelte.ts', '**/*.svelte.js'],
    languageOptions: {
      parserOptions: { projectService: true, extraFileExtensions: ['.svelte'], parser: ts.parser },
    },
  },
);
