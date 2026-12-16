#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
# Cargo, downloaded packages and the runtime archive share this workspace.
mkdir -p .build
exec 8<.build
flock -n 8 || { echo "Another build is using .build" >&2; exit 1; }
source versions.env
if [[ -e .git && $(git rev-parse :upstream/proxmox-backup) != "$PBS_COMMIT" ]]; then
    echo "Submodule pointer does not match PBS_COMMIT" >&2
    exit 1
fi
cache=.build/pbs-runtime.tar
key=$(bash scripts/cache-key.sh)
mode=save
if [[ ${PBS_RUNTIME_CACHE:-auto} != save && -s $cache && -s $cache.key && $(<"$cache.key") == "$key" ]]; then
    mode=restore
    echo "Runtime cache hit ($key): skipping dependency installation and Rust compilation"
elif [[ ${PBS_RUNTIME_CACHE:-auto} == restore ]]; then
    echo "No matching runtime cache for $key" >&2
    exit 1
else
    echo "Building runtime ($key), reusing available dependencies"
fi
exec docker run --rm --platform linux/amd64 --entrypoint /bin/bash \
    -e PBS_RUNTIME_CACHE="$mode" -e PBS_RUNTIME_KEY="$key" -e PBS_BUILD_JOBS -e PBS_TEST_VM \
    -e PBS_BACKUP_CLIENT=/usr/bin/proxmox-backup-client \
    -v "$PWD:/work" -w /work "$BUILDER_IMAGE" -lc '
    set -euo pipefail
    source versions.env
    if [[ $PBS_RUNTIME_CACHE == restore ]]; then
        bash scripts/package.sh
    else
        bash scripts/builder-deps.sh
        bash scripts/build.sh
    fi'
