#!/usr/bin/env bash
set -euo pipefail

# NO CHANGES NEEDED BELOW THIS LINE
if [ ! -f "${BASH_SOURCE[0]:-}" ]; then
    printf '%s\n' '[aport-device] Download and review the release artifact before running it.' >&2
    exit 1
fi

_APORT_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=enterprise-scripts/aport-device-lib.sh
. "$_APORT_SCRIPT_DIR/aport-device-lib.sh"
aport_device_invoke uninstall
