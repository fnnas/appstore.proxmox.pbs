#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
export LC_ALL=C
source versions.env
case ${1:-runtime} in
    runtime)
        # Only inputs to the compiled runtime and the patched source tree belong here.
        {
            grep -v '^PACKAGE_VERSION=' versions.env
            sha256sum scripts/{assets,build,builder-deps,fetch,runtime}.sh patches/*/*.patch
        } ;;
    deps)
        printf '%s\n' "$BUILDER_IMAGE" "$PBS_COMMIT" "$REST_VERSION" "$SYS_VERSION"
        sha256sum scripts/{builder-deps,assets}.sh ;;
    *) exit 2 ;;
esac | sha256sum | cut -d' ' -f1
