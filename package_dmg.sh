#!/bin/zsh
set -euo pipefail

cd "${0:A:h}"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
if [[ ! "$version" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]]; then
  print -u2 "Invalid app version: $version"
  exit 1
fi

output_dir="${CODEX_QUOTA_DIST_DIR:-dist}"
mkdir -p "$output_dir"
for arch in arm64 x86_64; do
  output="$output_dir/Codex-Quota-${version}-${arch}.dmg"
  if [[ -e "$output" ]]; then
    print -u2 "Refusing to overwrite existing package: $output"
    exit 1
  fi
done
stage_dir=$(mktemp -d /private/tmp/codex-quota-dmg.XXXXXX)
trap 'rm -rf "$stage_dir"' EXIT
for arch in arm64 x86_64; do
  output="$output_dir/Codex-Quota-${version}-${arch}.dmg"
  app="$stage_dir/$arch/Codex Quota.app"
  CODEX_QUOTA_ARCH="$arch" CODEX_QUOTA_APP_PATH="$app" zsh build.sh
  ln -s /Applications "$stage_dir/$arch/Applications"
  hdiutil create -volname 'Codex Quota' -srcfolder "$stage_dir/$arch" -format UDZO "$output"
  hdiutil verify "$output"
  shasum -a 256 "$output"
done
