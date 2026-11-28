import { defineConfig } from "vite";

// Tauri serves the built files; in `vite` dev mode the UI runs in a browser with a mock
// backend (src/api.ts), which is also how the screenshots are made.
export default defineConfig({
  clearScreen: false,
  server: { port: 1420, strictPort: true },
  esbuild: { jsx: "automatic", jsxImportSource: "preact" },
  build: { target: "es2022", outDir: "dist", emptyOutDir: true },
});
