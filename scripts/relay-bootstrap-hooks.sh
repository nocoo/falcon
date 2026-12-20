#!/usr/bin/env bash
# Native .githooks bootstrap for Falcon relay Worker checks (index-snapshot pre-commit).
# Run from the repository root when enabling hooks or recording falcon.relayRegistry.
# Marker: relay-hooks-bootstrap
#
# Optional BUN_CONFIG_REGISTRY: validated and stored as repo-local git config
# falcon.relayRegistry (never Bun global). Absent env preserves an existing value.

set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"

REGISTRY_KEY="falcon.relayRegistry"
VALIDATE="$ROOT/scripts/relay-check-index.py"

if [[ ! -f .githooks/pre-commit ]]; then
  echo "relay-bootstrap-hooks: missing .githooks/pre-commit" >&2
  exit 1
fi

if [[ ! -f "$VALIDATE" ]]; then
  echo "relay-bootstrap-hooks: missing $VALIDATE" >&2
  exit 1
fi

chmod +x .githooks/pre-commit scripts/relay-check-index.py scripts/relay-verify-production.py

if [[ -n "${BUN_CONFIG_REGISTRY:-}" ]]; then
  validated="$(python3 "$VALIDATE" --validate-registry "$BUN_CONFIG_REGISTRY")"
  git config "$REGISTRY_KEY" "$validated"
  echo "relay-bootstrap-hooks: recorded $REGISTRY_KEY for offline Bun cache namespace"
elif git config --get "$REGISTRY_KEY" >/dev/null 2>&1; then
  echo "relay-bootstrap-hooks: preserving existing $REGISTRY_KEY (BUN_CONFIG_REGISTRY unset)"
else
  echo "relay-bootstrap-hooks: no $REGISTRY_KEY; snapshot install uses default Bun registry"
fi

git config core.hooksPath .githooks

hooks_path="$(git config --get core.hooksPath || true)"
if [[ "$hooks_path" != ".githooks" ]]; then
  echo "relay-bootstrap-hooks: expected core.hooksPath=.githooks, got ${hooks_path:-empty}" >&2
  exit 1
fi

echo "relay-hooks-bootstrap: core.hooksPath=.githooks"
echo "Installed native .githooks. Worker index-snapshot gate only; Swift L1 remains explicit and incomplete."
