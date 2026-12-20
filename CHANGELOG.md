# Changelog

## v0.3.0 — Unreleased

- Add Raven as a decision provider, including local loopback connections and native decision response handling.
- Show provider and model details in Decision hover cards without revealing replay results early.
- Update relay production verification and pinned CI workflows.
- Migrate `services/relay` formatting, linting, typechecking, and pre-commit hooks from Biome/TypeScript/Husky to Bun 1.5 native tooling, `.githooks`, and `base-ci` v2026.29 (retaining Vitest solely for `@cloudflare/vitest-plugin` Worker runtime tests).

## v0.2.0 — 2026-10-20

- Add an independent Cloudflare relay service alongside the native Swift app, with fixed upstream routes, Bearer authentication, bounded requests and an anonymous dependency-aware live endpoint.
- Support direct and relay connection presets using the existing protected file vault, without automatic fallback, retries or response caching.
- Preserve official response semantics and distinguish relay errors and uncertain inference outcomes across HTTP, MCP, history and replay.
- Integrate pinned nocoo/base-ci workflows for Worker and native checks, security scanning and exact-revision production deployment.
- Enforce Worker coverage thresholds through an isolated index-snapshot pre-commit gate; retain explicit native coverage and UI automation gaps.
- Stabilize Swift 6.3 builds, persisted-delivery tests and Python SDK interoperability, and pin patched build tooling.

## v0.1.7 — 2026-09-30

- Support TypeSafe SDK inference and model discovery by replacing only the API root and source key.
- Forward source-bound model metadata, official request IDs and millisecond retry headers without creating decision history for model queries.
- Align optional/null question fields and Bearer authentication with the official HTTP contract.
- Add SDK templates and parallel inference, model-discovery and MCP guidance in Sources.
- Normalize editor spacing, preserve connection sheet identity and verify synthetic previews in both appearances.

## v0.1.6 — 2026-09-29

- Restore the Finder application icon by explicitly declaring it in the packaged Info.plist.
- Adopt the approved Falcon presentation with the cliffside leaf texture for the macOS icon and README.
- Check packaged icon metadata and resource bytes in both app and DMG builds.
- Require a DMG and SHA-256 checksum on every GitHub Release.

## v0.1.5 — 2026-09-26

- Balance the sidebar brand typography and remove excess logo layout whitespace.
- Move Settings into the Manage navigation group.
- Refresh success, failure and chart colors; use consistent red failure indicators.
- Add a bright running indicator with a gentle breathing glow, respecting motion, transparency, contrast and scene activity preferences.
- Retain arm64-only packaging with LZMA compression and the larger menu icon.

## v0.1.4 — 2026-09-26

- Reduce unused menu-icon padding, increasing the visible bird head by approximately 15.4% without changing its silhouette.
- Use lossless LZMA DMG compression to reduce download size while preserving the signed application bytes.

## v0.1.3 — 2026-09-26

- Enlarge the menu-bar artwork by 10% while retaining the native 18-point template size.
- Round the bird head silhouette to remove the straight left and bottom crop, preserving the eye and hooked beak.

## v0.1.2 — 2026-09-26

- Ship only arm64 for Apple Silicon Macs; remove Intel from native builds and DMG packaging.
- Verify that release executables contain exactly the arm64 architecture.

## v0.1.1 — 2026-09-26

- Preserve the Falcon logo’s off-center head, large eye and hooked beak in the monochrome menu-bar icon.
- Preserve menu artwork framing when exporting native 18/36 px template assets.
- Add explicit-signing universal macOS DMG packaging, SHA-256 checksums and a documented GitHub release and installation procedure.

## v0.1.0 — 2026-09-25

Initial local development version.

- Native macOS workspace built with SwiftUI, AppKit and Swift Charts.
- Authenticated loopback HTTP and MCP proxy for Jev, with per-source keys and upstream connection mapping.
- Local file credentials and seven-day SQLite history of inputs, question definitions, typed decisions and timing.
- Live request updates, searchable history, review notes, recorded-stage replay, usage charts and JSON/CSV export.
- Compact activity rows, stable selection and scrolling, smooth detail changes and reliable database reopening.
- Bundle-derived version information in the sidebar, Settings, About, health response and MCP initialization.
- User-selected harness icons, a generated monochrome menu-bar symbol, and an iPhone 5c-inspired candy palette.
- One-click review and next-unread navigation, with separate flags and notes.
- Indefinite retention of complete starred decisions and an all-time starred view.
- Safe preview shutdown, immediate proxy restart, and correctly populated source editing.
