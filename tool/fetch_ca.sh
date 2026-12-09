#!/usr/bin/env bash
# The core embeds this bundle and FlClashHttpOverrides.trustCoreRoots loads it for Dart.
# Pinned by hash, so a new bundle from https://curl.se/docs/caextract.html is a reviewed bump.
set -euo pipefail

bundle=cacert-2026-09-25.pem
sha256=a41b5d356aea97a529fe27e0f7316d2f9d946d75927476cf9cf1b90637d00505

cd "$(dirname "$0")/.."
target=core/Clash.Meta/component/ca/ca-certificates.crt
curl -fsSL --retry 3 -o "$target" "https://curl.se/ca/$bundle"
echo "$sha256  $target" | sha256sum -c -
