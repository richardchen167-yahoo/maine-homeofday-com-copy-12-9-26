// Zero-import Vite config for rolldown-vite compatibility.
// The deployment platform substitutes rolldown-vite for the real vite package,
// which breaks any `import ... from 'vite'` in the config file. By avoiding all
// imports we sidestep the module-resolution failure entirely.
// JSX is handled by esbuild's automatic runtime (no @vitejs/plugin-react needed).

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
