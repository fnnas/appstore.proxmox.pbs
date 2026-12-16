#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cp -r scripts patches versions.env "$work/"
cd "$work"
key=$(bash scripts/cache-key.sh)
deps=$(bash scripts/cache-key.sh deps)
sed -i 's/^PACKAGE_VERSION=.*/PACKAGE_VERSION=0.0.0-999/' versions.env
echo '# packaging only' >> scripts/package.sh
[[ $(bash scripts/cache-key.sh) == "$key" ]]
[[ $(bash scripts/cache-key.sh deps) == "$deps" ]]
echo '# changed' >> patches/proxmox/0000-*.patch
[[ $(bash scripts/cache-key.sh) != "$key" ]]
[[ $(bash scripts/cache-key.sh deps) == "$deps" ]]
echo '# changed' >> scripts/builder-deps.sh
[[ $(bash scripts/cache-key.sh deps) != "$deps" ]]

# Simulate a patch edit between launching the builder and publishing the cache.
mkdir -p .build src
printf 'mkdir -p "$2/app" "$2/../rust"\n' > scripts/runtime.sh
sed -i "s|/work/|$work/|g; s|/tmp/appstore-pbs-package|$work/appstore-pbs-package|" scripts/package.sh
export PBS_RUNTIME_KEY
PBS_RUNTIME_KEY=$(bash scripts/cache-key.sh)
echo '# edited during compilation' >> patches/proxmox/0000-*.patch
echo previous > .build/pbs-runtime.tar
echo previous-key > .build/pbs-runtime.tar.key
if PBS_RUNTIME_CACHE=save bash scripts/package.sh "$work/src" 2>error; then exit 1; fi
grep -q 'Runtime inputs changed' error
[[ $(<.build/pbs-runtime.tar) == previous && $(<.build/pbs-runtime.tar.key) == previous-key ]]
[[ ! -e .build/pbs-runtime.tar.tmp && ! -e .build/pbs-runtime.tar.key.tmp ]]
(
    flock -x 8
    if bash scripts/container-build.sh 2>error; then exit 1; fi
    grep -q 'Another build' error
) 8<.build
echo 'Cache key checks passed'
