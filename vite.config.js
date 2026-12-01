import { defineConfig } from 'vite';

export default defineConfig({
  esbuild: {
    // Compile JSX with the automatic runtime, and also expose React for any
    // legacy/classic JSX that may still be present in a Rent Match dependency.
    // Use a private import name to avoid colliding with files that import React.
    jsx: 'automatic',
    jsxInject: "import * as __ReactCompat from 'react'; globalThis.React ||= __ReactCompat;",
  },
  build: {
    // Keep APNA KAAM and Rent Match as separate pages on the same production domain.
    rollupOptions: {
      input: {
        main: 'index.html',
        rentMatch: 'rent-match.html',
      },
    },
  },
});
