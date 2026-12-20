# Falcon

Native macOS (Swift 6 / macOS 15+) decision proxy (TypeSafe Jev & Raven) with 7-day history, indefinite starred retention, and an optional Worker relay (`services/relay`).
Docs: [README](README.md) · [Docs Index](docs/README.md) · [Protocol](docs/03-protocol.md) · [Relay](docs/09-relay.md) · [macOS Release](docs/10-macos-release.md) · [Changelog](CHANGELOG.md) · [Retrospective](Retrospective.md)

## Commands & Pitfalls

- Native Xcode: set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` on `swift`, `swiftlint`, `swift-format`; never alter global `xcode-select`.
- Packaging: `scripts/build-app.sh Release` (arm64; verifies `Config/Info.plist` via `check-app-icon.sh`), `scripts/build-dmg.sh`, `scripts/check-sdk.sh`.
- Coverage & parallel: save SwiftPM `codecov` output before `scripts/check-sdk.sh` overwrites it; only the coordinator runs SwiftPM in parallel work.
- Preview: `open build/Build/Products/Release/Falcon.app --args --preview` uses synthetic data + marked temp DB with no listener, prod creds, or upstream.
- Relay (`services/relay`): independent Bun pkg; run locked `cf` under Node (never `bun --bun cf`); `bun run test:http` runs prebuilt dry-run + harness.
- Relay hooks: run `scripts/relay-bootstrap-hooks.sh` to enable native `.githooks/pre-commit` (`core.hooksPath=.githooks`, optional `falcon.relayRegistry`).

## Invariants

- Loopback & auth: bind proxy to numeric loopback (`127.0.0.1:19823`); authenticate every local HTTP/MCP call with a source key (caller metadata untrusted).
- Credentials: store upstream creds in `~/.config/falcon/credentials.json` (`0700`/`0600`, atomic); show local keys once (SHA-256 only); never cross-forward.
- Connections: all sources use one atomically switched active connection (in-flight snapshots keep original); TypeSafe vs Raven explicit, no auto-fallback.
- Upstream roots: HTTPS or numeric `http://127.0.0.1:<port>` only (reject active Falcon ports, LAN HTTP, hostname loopback); no retries or result reuse.
- Protocol parity: keep TypeSafe `/v1/systemone` & `/v1/models` SDK parity; Raven preserves native JSON/models; model discovery writes no history/usage.
- Relay Worker: forwards `POST /v1/systemone` & `GET /v1/models` to `api.typesafe.ai` (no redirects/storage/retries); tags `X-Falcon-Error-Origin: relay`.
- Relay `/api/live`: anonymous models probe (never inference) with bounded check, `no-store`, and rate limit; CD (`pipeline.yml`) deploys the `B1` artifact.
- Retention & replay: keep 7-day unstarred / indefinite starred retention consistent (clear-all clears stars); historical replay is local and read-only.
- Native runtime: one app process (`AppRuntime` drains/closes GRDB before preview cleanup); keep Hummingbird address reuse; show input/questions/results.
- Source metadata: source icons are presentation metadata only (default Unknown); bind create/edit sheets to one identifiable presentation item.
- Versioning: `project.yml` `MARKETING_VERSION` is authoritative (relay reads it; `GIT_SHA` overrides Git; index checks work without `.git`).
- macOS DMG: release needs arm64 DMG + `.sha256` signed by Xcode Apple Development Team `93WWLTN9XU`, unnotarized ([macOS Release](docs/10-macos-release.md)).

## Quality Exceptions

Follows `system1-quality` ([quality-slots.yml](.github/workflows/quality-slots.yml), invoked by [pipeline.yml](.github/workflows/pipeline.yml), `quality / Z1: Gate` required on `main`).

- `L2 Runtime`: `N/A` (covered by L1/L3); `P1 Package`: `N/A` (private); `L4 E2E`: `manual` (UI/a11y/perf/disk-fault `planned`).
- Native gaps (`planned`): Swift `L1` 95% floor (LLVM statements/branches unavailable; `AppRuntime` gap explicit), `G2` (`Package.resolved`), native hooks.
- Relay `L1` enforces `>=80%` on `services/relay/src/**/*.ts` (excluding harness/declarations); `.githooks/pre-commit` gates relay Worker changes only; `vitest` is retained solely for `@cloudflare/vitest-plugin` Worker runtime tests.

## Resources & Isolation

| Lane | Endpoint / State | Boundary |
| --- | --- | --- |
| Dev (Native) | `127.0.0.1:19823`, `~/.config/falcon/` | Persistent user DB & `0600` creds; never run tests here |
| Dev (Relay) | `https://falcon.dev.hexly.ai` (`:7060`) | Synthetic secrets & intercepted upstream only; never hit TypeSafe |
| Preview / Tests | Ephemeral loopback ports + marked temp dirs (`_test_marker`) | Verify `_test_marker` before cleanup; separate from dev/prod |
| Prod | `https://falcon.hexly.ai`, `/Applications/Falcon.app` | Read-only checks unless deploy or macOS release is authorized |
