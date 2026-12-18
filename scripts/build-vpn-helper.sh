#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/env.sh"
protonx_lock_build "$0" "$@"
cd "$PROTONX_ROOT"
mkdir -p .tools/vpn-helper
export MACOSX_DEPLOYMENT_TARGET=14.0
export CGO_CFLAGS="-mmacosx-version-min=14.0" CGO_LDFLAGS="-mmacosx-version-min=14.0"
(cd Tools/ProtonXVPNHelper && CGO_ENABLED=1 go build -mod=readonly -trimpath -ldflags='-s -w' -o ../../.tools/vpn-helper/protonx-vpn .)
