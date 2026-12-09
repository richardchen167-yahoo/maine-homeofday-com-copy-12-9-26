// TEMPLATE: Zero-import Vite config for rolldown-vite compatibility.
//
// This is a reference copy of the working vite.config.mjs in the project root.
// It is identical because the fix is state-agnostic — the same file works for
// all 50 state deployments. The SI env var is read at build time via process.env.
//
// WHY ZERO IMPORTS: Bolt's deployment platform uses rolldown-vite instead of
// the real vite package. Any `import ... from 'vite'` or
// `import ... from '@vitejs/plugin-react'` causes ERR_MODULE_NOT_FOUND at
// deployment time. By avoiding all imports, there is nothing for rolldown-vite
// to fail resolving.
//
// JSX is handled by esbuild's automatic runtime (no @vitejs/plugin-react needed).
// This is equivalent to what @vitejs/plugin-react does for production builds.

export default ({ mode }) => {
  const stateInitial = process.env.SI ? process.env.SI.toUpperCase() : '';

  return {
    esbuild: {
      jsx: 'automatic',
      jsxImportSource: 'react',
    },
    define: {
      __STATE_INITIAL__: JSON.stringify(stateInitial),
    },
  };
};
