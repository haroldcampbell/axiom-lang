#!/bin/sh
set -eu

if [ "$#" -gt 1 ]; then
  echo 'usage: scripts/test.sh [EMPTY_ARTIFACT_DIRECTORY]' >&2
  exit 2
fi

if [ "$#" -eq 1 ]; then
  artifacts=$1
else
  artifacts=$(mktemp -d)
  rmdir "$artifacts"
fi

exec "$(dirname "$0")/verify-m61.sh" "$artifacts"
