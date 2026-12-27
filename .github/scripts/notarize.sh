#!/bin/bash
# Submits a file to Apple's notary service and fails unless it is accepted.
# Usage: notarize.sh <file> <keychain with the "notary" credentials>
set -euo pipefail

file="$1"
keychain="$2"

result="$(xcrun notarytool submit "$file" --keychain-profile notary --keychain "$keychain" \
  --wait --timeout 30m --output-format json)" || true
echo "$result"

id="$(jq -r '.id // empty' <<< "$result")"
status="$(jq -r '.status // empty' <<< "$result")"

if [ "$status" != "Accepted" ]; then
  echo "::error::Notarization of $(basename "$file") failed: ${status:-no answer}"
  [ -z "$id" ] || xcrun notarytool log "$id" --keychain-profile notary --keychain "$keychain"
  exit 1
fi
