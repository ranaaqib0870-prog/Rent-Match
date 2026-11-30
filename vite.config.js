import { defineConfig } from 'vite';

export default defineConfig({
  esbuild: {
    // Compile JSX through React's runtime helpers instead of relying on a
    // React global in the browser. This prevents "React is not defined"
    // errors in every JSX module, including future components.
    jsx: 'automatic',
  },
});
