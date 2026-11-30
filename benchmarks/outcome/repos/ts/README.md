# Catalog

A small product catalog in TypeScript, run directly by Node 23 and later
(type stripping: `node src/main.ts`). No build step, no dependency.
Imports name the `.ts` file. Only erasable TypeScript syntax is allowed
(no `enum`, no parameter properties, no `namespace`).

Layers per bounded context: `domain`, `application`, `infrastructure`, `presentation`.
