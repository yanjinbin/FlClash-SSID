#!/usr/bin/env bash
# Fetches the latest modified Zashboard release archive and records its tag for Go embed.
set -euo pipefail

cd "$(dirname "$0")/.."

repo="${ZASHBOARD_REPO:-yanjinbin/zashboard}"
asset="${ZASHBOARD_ASSET:-dist-cdn-fonts.zip}"
target_zip="core/assets/zashboard.zip"
target_version="core/assets/zashboard_version.txt"

resolve_latest_tag() {
  local api_url="https://api.github.com/repos/$repo/releases/latest"
  local token="${GH_TOKEN:-${GITHUB_TOKEN:-}}"
  local auth=()
  if [[ -n "$token" ]]; then
    auth=(-H "Authorization: Bearer $token")
  fi

  local tag=""
  if response="$(curl -fsSL --retry 3 "${auth[@]}" "$api_url" 2>/dev/null)"; then
    tag="$(printf '%s' "$response" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
  fi

  if [[ -z "$tag" ]]; then
    local effective
    effective="$(curl -fsSLI --retry 3 -o /dev/null -w '%{url_effective}' "https://github.com/$repo/releases/latest")"
    tag="${effective##*/tag/}"
    if [[ "$tag" == "$effective" || -z "$tag" ]]; then
      tag=""
    fi
  fi

  printf '%s' "$tag"
}

tag="$(resolve_latest_tag)"
if [[ -z "$tag" ]]; then
  echo "Failed to resolve latest release tag for $repo" >&2
  exit 1
fi

download_url="https://github.com/$repo/releases/download/$tag/$asset"
mirror_url="https://ghfast.top/$download_url"

tmp_zip="$(mktemp "${target_zip}.tmp.XXXXXX")"
tmp_ver="$(mktemp "${target_version}.tmp.XXXXXX")"
cleanup() {
  rm -f "$tmp_zip" "$tmp_ver"
}
trap cleanup EXIT

if ! curl -fsSL --retry 3 -o "$tmp_zip" "$download_url"; then
  curl -fsSL --retry 3 -o "$tmp_zip" "$mirror_url"
fi

zip_listing="$(unzip -l "$tmp_zip")"
if ! printf '%s\n' "$zip_listing" | grep -q 'index\.html'; then
  echo "Downloaded $asset from $repo ($tag) does not contain index.html" >&2
  exit 1
fi

printf '%s\n' "$tag" > "$tmp_ver"
chmod 0644 "$tmp_zip" "$tmp_ver"
mv "$tmp_zip" "$target_zip"
mv "$tmp_ver" "$target_version"
echo "Fetched $repo $tag ($asset) -> $target_zip"
