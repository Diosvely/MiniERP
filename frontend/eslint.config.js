import js from '@eslint/js'
import globals from 'globals'
import reactHooks from 'eslint-plugin-react-hooks'
import reactRefresh from 'eslint-plugin-react-refresh'
import { defineConfig, globalIgnores } from 'eslint/config'

export default defineConfig([
  globalIgnores(['dist']),
  {
    files: ['**/*.{js,jsx}'],
    extends: [
      js.configs.recommended,
      reactHooks.configs.flat.recommended,
      reactRefresh.configs.vite,
    ],
    languageOptions: {
      globals: globals.browser,
      parserOptions: { ecmaFeatures: { jsx: true } },
    },
    rules: {
      // v1.21.3: usar un estado antes de declararlo rompe la pantalla al pintar (pasó al abrir las facturas emitidas)
      'no-use-before-define': ['error', { functions: false, classes: false, variables: false }],
      // Regla nueva de React 19: nada de setState síncrono dentro de un efecto. v0.88.0: 0 avisos (leer y enseñar por
      // separado, estado derivado al pintar); «npm run lint» falla con cualquier aviso (--max-warnings 0)
      'react-hooks/set-state-in-effect': 'warn',
      // El proveedor de idioma exporta también su hook useI18n (patrón habitual)
      'react-refresh/only-export-components': ['warn', { allowExportNames: ['useI18n'] }],
    },
  },
])