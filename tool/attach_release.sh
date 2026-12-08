#!/usr/bin/env bash
# Adds the packages of a tool/package.dart output directory to a published fork release.
# Usage: tool/attach_release.sh <release-tag> <package-dir>
set -euo pipefail

tag="${1:?release tag}"
packages="${2:?package directory}"
if [[ -z "${GH_REPO:-}" ]]; then
  GH_REPO="$(gh repo view "$(git remote get-url origin)" --json nameWithOwner --jq .nameWithOwner)"
fi
export GH_REPO

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
gh release download "$tag" --dir "$work/release"

commits="$(jq -rs '[.[].artifacts[].commit] | unique | length' "$work/release/manifest.json" "$packages/manifest.json")"
if [[ "$commits" != 1 ]]; then
  echo "The packages and $tag come from different commits." >&2
  exit 1
fi

jq --slurpfile new "$packages/manifest.json" \
  '.artifacts |= map(select(.name as $name | $new[0].artifacts | all(.name != $name)))' \
  "$work/release/manifest.json" > "$work/manifest.json"
mv "$work/manifest.json" "$work/release/manifest.json"
dart tool/package.dart merge "$work/release" "$packages" --out "$work/merged"

files=()
while IFS= read -r name; do
  files+=("$work/merged/$name")
done < <(jq -r '.artifacts[].name' "$packages/manifest.json")
gh release upload "$tag" "${files[@]}" --clobber
gh release upload "$tag" "$work/merged/$(jq -r .checksums "$work/merged/manifest.json")" \
  "$work/merged/manifest.json" --clobber
