#!/usr/bin/env bash
# Builds the installers in CI. Update artifacts (for auto-update) are only created and
# signed when the signing key is available, which the workflow only provides to tag builds.
set -eo pipefail

# src-tauri/target/ is restored from the CI cache to save compile time, and it can still
# hold installers from an earlier version (v1.0.1's draft got the 1.0.0 installers too).
# Start with empty bundle folders so only this build's installers are uploaded.
rm -rf src-tauri/target/release/bundle src-tauri/target/*/release/bundle

if [[ -n "${TAURI_SIGNING_PRIVATE_KEY}" ]]; then
  echo "Signing auto-update artifacts."
  npm run tauri build -- ${TAURI_BUILD_ARGS} --config '{"bundle":{"createUpdaterArtifacts":true}}'
else
  if [[ "${GITHUB_REF_TYPE}" == "tag" ]]; then
    echo "::warning::The TAURI_SIGNING_PRIVATE_KEY secret is not set, so this release can't be offered as an auto-update."
  fi
  npm run tauri build -- ${TAURI_BUILD_ARGS}
fi
