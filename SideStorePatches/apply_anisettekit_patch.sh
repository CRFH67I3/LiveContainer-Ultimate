#!/usr/bin/env bash
# Patches the resolved AnisetteKit SwiftPM checkout (mahee96/AnisetteKit @ db8b4102)
# so that a failed ADI provisioning flow destroys its pending ADI session instead of
# leaving it stuck in-process (ADI_ERR_PENDING_SESSION / -45063).
#
# AnisetteKit is a remote SwiftPM dependency pinned in SideSign's Package.resolved, so
# it cannot be patched before resolution. This script resolves packages, verifies the
# checkout revision, and applies SideStorePatches/anisettekit-db8b4102-pending-session-cleanup.patch
# idempotently.
#
# Usage:
#   bash apply_anisettekit_patch.sh <SideStore-patched-dir>          # resolve + patch
#   bash apply_anisettekit_patch.sh <SideStore-patched-dir> verify   # only assert patch is present
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PATCH_FILE="$REPO_ROOT/SideStorePatches/anisettekit-db8b4102-pending-session-cleanup.patch"
EXPECTED_REV="db8b41022697b6c19be8a5f01a1ce834145a2a26"

PROJECT_DIR="${1:?usage: $0 <SideStore-patched-dir> [verify]}"
MODE="${2:-apply}"
PROJECT_DIR="$(cd "$PROJECT_DIR" && pwd)"

if [ ! -f "$PATCH_FILE" ]; then
  echo "::error::Patch file not found: $PATCH_FILE" >&2
  exit 1
fi

if [ "$MODE" != "verify" ]; then
  RESOLVE_LOG="$(mktemp)"
  if ! (cd "$PROJECT_DIR" && xcodebuild -resolvePackageDependencies -project AltStore.xcodeproj -scheme SideStore) > "$RESOLVE_LOG" 2>&1; then
    tail -n 80 "$RESOLVE_LOG"
    echo "::error::xcodebuild -resolvePackageDependencies failed" >&2
    exit 1
  fi
  rm -f "$RESOLVE_LOG"
fi

CHECKOUT="$(find "$HOME/Library/Developer/Xcode/DerivedData" -maxdepth 5 -type d -path '*/SourcePackages/checkouts/AnisetteKit' -print 2>/dev/null | head -n 1 || true)"
if [ -z "$CHECKOUT" ]; then
  echo "::error::AnisetteKit checkout not found under DerivedData SourcePackages/checkouts" >&2
  exit 1
fi

HEAD_REV="$(git -C "$CHECKOUT" rev-parse HEAD)"
if [ "$HEAD_REV" != "$EXPECTED_REV" ]; then
  echo "::error::AnisetteKit checkout is at $HEAD_REV, expected pinned $EXPECTED_REV ($CHECKOUT)" >&2
  exit 1
fi

if git -C "$CHECKOUT" apply --reverse --check "$PATCH_FILE" >/dev/null 2>&1; then
  echo "AnisetteKit pending-session patch already applied: $CHECKOUT"
elif [ "$MODE" = "verify" ]; then
  echo "::error::AnisetteKit pending-session patch is MISSING from $CHECKOUT (checkout was reset?)" >&2
  exit 1
elif git -C "$CHECKOUT" apply --check "$PATCH_FILE" >/dev/null 2>&1; then
  git -C "$CHECKOUT" apply "$PATCH_FILE"
  echo "AnisetteKit pending-session patch applied: $CHECKOUT"
  git -C "$CHECKOUT" diff --stat
else
  echo "::error::AnisetteKit pending-session patch does not apply cleanly to $CHECKOUT" >&2
  exit 1
fi
