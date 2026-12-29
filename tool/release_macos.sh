#!/usr/bin/env bash
# Builds the macOS arm64 package of a published fork release on this Mac and adds it to that release.
# Usage: tool/release_macos.sh <release-tag>
set -euo pipefail

cd "$(dirname "$0")/.."

fail() {
  echo "$*" >&2
  exit 1
}

pinned() { sed -n "s/^  $1: '\(.*\)'$/\1/p" .github/workflows/build.yaml; }

tag="${1:-}"
[[ -n "$tag" ]] || fail 'Usage: tool/release_macos.sh <release-tag>'
[[ "$(uname -s) $(uname -m)" == 'Darwin arm64' ]] || fail 'This package builds only on an Apple silicon Mac.'

changes="$(
  git status --porcelain --untracked-files=no
  git status --porcelain -- core lib assets macos
)"
[[ -z "$changes" ]] || fail "Commit or stash these changes first:"$'\n'"$changes"

flutter_version="$(pinned FLUTTER_VERSION)"
go_version="$(pinned GO_VERSION)"
[[ -n "$flutter_version" && -n "$go_version" ]] || fail 'Could not read the toolchain versions from build.yaml.'
installed="$(flutter --version --machine | jq -r .frameworkVersion)"
[[ "$installed" == "$flutter_version" ]] || fail "Releases build with Flutter $flutter_version, found $installed."

if [[ -z "${GH_REPO:-}" ]]; then
  GH_REPO="$(gh repo view "$(git remote get-url origin)" --json nameWithOwner --jq .nameWithOwner)"
fi
export GH_REPO
gh release view "$tag" --json tagName >/dev/null
released="$(gh api "repos/$GH_REPO/commits/$tag" --jq .sha)"
[[ "$(git rev-parse HEAD)" == "$released" ]] || fail "$tag was built from $released; check that commit out first."

# Build hooks see PATH but not GOTOOLCHAIN.
goroot="$(GOTOOLCHAIN="go$go_version" go env GOROOT)"
export PATH="$goroot/bin:$PATH"

out="$(mktemp -d)"
cleanup() {
  rm -rf "$out"
  git -C core/Clash.Meta checkout --quiet -- component/ca/ca-certificates.crt
  git checkout --quiet -- core/assets/zashboard.zip core/assets/zashboard_version.txt
}
trap cleanup EXIT

git submodule update --init --recursive
bash tool/fetch_ca.sh
bash tool/fetch_zashboard.sh
flutter pub get
version="$(sed -n 's/^version: //p' pubspec.yaml)"
package_tag="v${version//+/-}"
FLUTTER_MACOS_ARM64_ONLY=true dart tool/package.dart macos --tag "$package_tag" --env stable --out "$out"
bash tool/attach_release.sh "$tag" "$out"
