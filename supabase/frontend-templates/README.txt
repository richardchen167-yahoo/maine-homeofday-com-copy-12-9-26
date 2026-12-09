FRONTEND BUILD CONFIGURATION TEMPLATES (Rolldown Compatibility Fix)
====================================================================

These template files are reference copies of the three files changed to
fix the Bolt deployment platform's rolldown-vite compatibility issue.

The templates are IDENTICAL to the working versions in the project root
because the fix is state-agnostic — the same vite.config.mjs works for
all 50 state deployments. The SI env var is read at build time via
process.env, so building with SI=IN, SI=FL, SI=NY, etc. all use the
same config file.

WHY THESE CHANGES WERE NEEDED:
  Bolt's deployment platform uses rolldown-vite instead of the real
  vite package. Any `import ... from 'vite'` or
  `import ... from '@vitejs/plugin-react'` in vite.config.ts causes
  ERR_MODULE_NOT_FOUND at deployment time, even though the build works
  locally. The fix eliminates all imports from the config file.

FILES IN THIS DIRECTORY:
  vite.config.mjs       — zero-import Vite config (replaces vite.config.ts)
  package.json          — correct dependency structure (build tools in devDependencies)
  tsconfig.node.json    — corrected to not reference deleted vite.config.ts

DIFFERENCES FROM PRE-11-10-26 VERSIONS:
  vite.config.ts (DELETED)     → vite.config.mjs (NEW, zero imports)
    - Removed: import { defineConfig, loadEnv } from 'vite'
    - Removed: import react from '@vitejs/plugin-react'
    - Replaced loadEnv() with process.env
    - Replaced @vitejs/plugin-react with esbuild.jsx: 'automatic'
    - Removed optimizeDeps.exclude: ['lucide-react']

  package.json:
    - Moved vite, @vitejs/plugin-react, tailwindcss, postcss, autoprefixer
      from dependencies to devDependencies (they are build tools, not
      runtime dependencies)

  tsconfig.node.json:
    - Changed include from ["vite.config.ts"] to [] (the .ts file was
      deleted; the .mjs replacement is not TypeScript)

See Setup_state-deployment-11-10-26.txt STEP 2a for full documentation.
