# Frontend development

This app uses Vue 3.5, Vite 8.3, Pinia 4.1, Vue Router 5.5, Tailwind CSS 4.3,
and Vitest 5.1. Use Node.js 26.13.1 LTS, matching the Docker and CI builds.

```bash
npm ci             # Install the committed dependency lock file
npm run dev        # Start Vite with hot reload
npm run lint       # Check JavaScript and Vue components
npm test           # Run Vitest once
npm run test:watch # Run Vitest in watch mode
npm run build      # Build production assets in dist/
npm run preview    # Preview the production build locally
```

The ASP.NET Core host targets .NET 11 and serves the built assets in production.
Vite configuration lives in `vite.config.js`; tests use `vitest.config.js`.
See the [Vite documentation](https://vite.dev/guide/) for configuration details.
