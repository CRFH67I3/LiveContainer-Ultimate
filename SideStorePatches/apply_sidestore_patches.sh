#!/usr/bin/env bash
set -euo pipefail

# Clones exact SideStore/SideStore@a6cb0e7 (upstream develop, includes iPad sidebar + cert fixes)
# Patches named sidestore-452e5f97-* were authored against 452e5f97 and still apply on a6cb0e7
# + submodules (SideSign@752d1ef6) and applies the LiveContainer support commits
# (bundle-id deeplink routing, nightly CI prepopulate) plus our source-level patches
# (memory entitlements, Anisette v3 identifier encoding compatibility, database start
# idempotency, tiered portal fallback, refresh-all deeplink, zh-Hans helpers + full
# UI coverage, minimuxer pairing-file ambiguous-format auto-resolve, on-device
# Anisette stale adi.pb self-heal, sidebar alert localization, and the BariStore
# sign-in retry layer with GrandSlam client identity headers).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${1:-SideStore-patched}"
SIDESTORE_COMMIT="a6cb0e7b5cbe8ab5feef2a357dc9a6bdd6ad5aa0"
EXPECTED_SIDESIGN_COMMIT="752d1ef602aa792a432ffa1e71646dc1ecf7363c"
EXPECTED_MINIMUXER_COMMIT="f7799c48a95a09ec4c94a8df58b0a55e0d8bb2bb"

rm -rf "$TARGET_DIR"
mkdir -p "$TARGET_DIR"

echo "==> Cloning SideStore/SideStore @ $SIDESTORE_COMMIT"
git -C "$TARGET_DIR" init -q
git -C "$TARGET_DIR" remote add origin https://github.com/SideStore/SideStore.git
git -C "$TARGET_DIR" fetch --depth=1 origin "$SIDESTORE_COMMIT"
git -C "$TARGET_DIR" checkout -q FETCH_HEAD

echo "==> Initializing submodules (shallow)"
git -C "$TARGET_DIR" submodule update --init --recursive --depth=1

ACTUAL_SIDESIGN="$(git -C "$TARGET_DIR/Dependencies/SideSign" rev-parse HEAD)"
echo "==> SideSign HEAD: $ACTUAL_SIDESIGN"
if [ "$ACTUAL_SIDESIGN" != "$EXPECTED_SIDESIGN_COMMIT" ]; then
  echo "ERROR: Expected SideSign commit $EXPECTED_SIDESIGN_COMMIT, got $ACTUAL_SIDESIGN" >&2
  exit 1
fi

echo "==> Applying SideSign memory entitlement retention patch"
git -C "$TARGET_DIR/Dependencies/SideSign" apply --check "$SCRIPT_DIR/sidesign-752d1ef6-keep-memory-entitlements.patch"
git -C "$TARGET_DIR/Dependencies/SideSign" apply "$SCRIPT_DIR/sidesign-752d1ef6-keep-memory-entitlements.patch"

echo "==> Applying SideSign Anisette v3 identifier encoding compatibility patch (hex + Base64 fallback)"
git -C "$TARGET_DIR/Dependencies/SideSign" apply --check "$SCRIPT_DIR/sidesign-752d1ef6-anisette-v3-identifier-encoding.patch"
git -C "$TARGET_DIR/Dependencies/SideSign" apply "$SCRIPT_DIR/sidesign-752d1ef6-anisette-v3-identifier-encoding.patch"

echo "==> Applying SideSign GrandSlam client identity + BariStore sign-in retry patch (-20970 / 503 / -29004)"
git -C "$TARGET_DIR/Dependencies/SideSign" apply --check "$SCRIPT_DIR/sidesign-752d1ef6-grandslam-signin-retry.patch"
git -C "$TARGET_DIR/Dependencies/SideSign" apply "$SCRIPT_DIR/sidesign-752d1ef6-grandslam-signin-retry.patch"

ACTUAL_MINIMUXER="$(git -C "$TARGET_DIR/Dependencies/minimuxer" rev-parse HEAD)"
echo "==> minimuxer HEAD: $ACTUAL_MINIMUXER"
if [ "$ACTUAL_MINIMUXER" != "$EXPECTED_MINIMUXER_COMMIT" ]; then
  echo "ERROR: Expected minimuxer commit $EXPECTED_MINIMUXER_COMMIT, got $ACTUAL_MINIMUXER" >&2
  exit 1
fi

echo "==> Applying minimuxer dual-stack IPv6 + 10.7.0.1 loopback patch"
git -C "$TARGET_DIR/Dependencies/minimuxer" apply --check "$SCRIPT_DIR/minimuxer-f7799c48-dualstack-loopback.patch"
git -C "$TARGET_DIR/Dependencies/minimuxer" apply "$SCRIPT_DIR/minimuxer-f7799c48-dualstack-loopback.patch"

echo "==> Applying minimuxer pairing file ambiguous-format auto-resolve patch (iLoader dual-key files)"
git -C "$TARGET_DIR/Dependencies/minimuxer" apply --check "$SCRIPT_DIR/minimuxer-f7799c48-pairing-ambiguous-autoresolve.patch"
git -C "$TARGET_DIR/Dependencies/minimuxer" apply "$SCRIPT_DIR/minimuxer-f7799c48-pairing-ambiguous-autoresolve.patch"

echo "==> Applying LiveContainer support commits (bundle-id URL routing, nightly CI artifact prepopulate)"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-452e5f97-livecontainer-support.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-452e5f97-livecontainer-support.patch"

echo "==> Applying SideStore database start idempotency patch (avoid NSCocoaErrorDomain 134081 on retry)"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-6c257acf-database-start-idempotent.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-6c257acf-database-start-idempotent.patch"

echo "==> Applying SideStore tiered portal fallback & preservation patch"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-044bd72a-memory-entitlement-fallback.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-044bd72a-memory-entitlement-fallback.patch"

echo "==> Applying SideStore one-tap refreshall deeplink patch"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-044bd72a-refreshall-deeplink.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-044bd72a-refreshall-deeplink.patch"

echo "==> Applying SideStore sidebar tab group alert localization patch"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-452e5f97-tabbar-alert-localization.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-452e5f97-tabbar-alert-localization.patch"

echo "==> Applying SideStore zh-Hans SwiftUI localization helper patch"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-044bd72a-zh-hans-swiftui.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-044bd72a-zh-hans-swiftui.patch"

echo "==> Applying SideStore on-device Anisette stale adi.pb self-heal patch (fixes ADI -45061)"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-044bd72a-anisette-adi-selfheal.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-044bd72a-anisette-adi-selfheal.patch"

echo "==> Applying SideStore zh-Hans full-coverage localization patch"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-044bd72a-zh-hans-full-coverage.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-044bd72a-zh-hans-full-coverage.patch"

echo "==> Applying SideStore remaining zh-Hans/zh-Hant localization patch"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-452e5f97-remaining-zh-localization.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-452e5f97-remaining-zh-localization.patch"

echo "==> Applying SideStore settings version footer patch (own version + iOS/device + LC version)"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-452e5f97-settings-version-info.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-452e5f97-settings-version-info.patch"

echo "==> Applying SideStore dock root @objc exposure patch (for top-left return-to-LiveContainer buttons)"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-452e5f97-tab-return-buttons.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-452e5f97-tab-return-buttons.patch"

echo "==> Applying SideStore shared sources document sync patch (LiveContainer Sources <-> SideStore Sources)"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-452e5f97-shared-sources-sync.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-452e5f97-shared-sources-sync.patch"

echo "==> Applying SideStore flat-source resilience patch (skip flat indexes silently, 30 s source timeout, clearer toast)"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-452e5f97-flat-source-resilience.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-452e5f97-flat-source-resilience.patch"

echo "==> Applying SideStore BariStore sign-in retry layer patch (-20970 / 503 / -29004)"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-a6cb0e7-signin-retry-layer.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-a6cb0e7-signin-retry-layer.patch"

echo "==> Verifying applied diffs"
git -C "$TARGET_DIR/Dependencies/SideSign" diff --stat
git -C "$TARGET_DIR" diff --stat

echo "==> SideStore patched successfully at $TARGET_DIR"
