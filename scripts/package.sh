#!/usr/bin/env bash
set -euo pipefail
source /work/versions.env
mkdir -p /work/dist /work/.build
stage=$(mktemp -d /tmp/appstore-pbs-package.XXXXXXXX)
out=$stage/fpk
mkdir -p "$out"
cache=/work/.build/pbs-runtime.tar
check_runtime_inputs() {
    local current
    current=$(bash /work/scripts/cache-key.sh)
    if [[ $current != "$PBS_RUNTIME_KEY" ]]; then
        echo "Runtime inputs changed during the build. Run the build again." >&2
        exit 1
    fi
}
if [[ $# == 1 ]]; then
    src=$1
    bash /work/scripts/runtime.sh "$src" "$out"
    if [[ ${PBS_RUNTIME_CACHE:-} == save ]]; then
        trap 'rm -f -- "$cache.tmp" "$cache.key.tmp"' EXIT
        tar -cf "$cache.tmp" -C "$out" app -C "$stage" rust -C "$(dirname "$src")" src
        check_runtime_inputs
        printf '%s\n' "$PBS_RUNTIME_KEY" > "$cache.key.tmp"
        # An interrupted replacement must leave a cache miss, never a mismatched pair.
        rm -f -- "$cache.key"
        mv "$cache.tmp" "$cache"
        mv "$cache.key.tmp" "$cache.key"
        trap - EXIT
    fi
else
    [[ ${PBS_RUNTIME_CACHE:-} == restore ]]
    tar -xf "$cache" -C "$stage"
    mv "$stage/app" "$out/"
    src=$stage/src
fi
cp -a /work/package/. "$out/"
cp -a /work/app/. "$out/app/"
find "$out" \( -path "$out/app/bin" -o -path "$out/app/lib" -o -path "$out/app/share" \) -prune -o -type f ! -name '*.png' ! -name '*.PNG' -exec sed -i 's/\r$//' {} +
sed -i "s/@PACKAGE_VERSION@/$PACKAGE_VERSION/g" "$out/manifest"
chmod 0755 "$out"/cmd/* "$out/app/run-pbs"
name="appstore.proxmox.pbs.$PACKAGE_VERSION.x86_64"
python3 /work/scripts/debug_bundle.py "$src/www" "$out/app/share" "$stage/rust" "$stage/$name.debug.zip"
# Keep the source bundle separate from the installable files.
tar --exclude=__pycache__ --exclude='*.pyc' -czf "$stage/$name.build-source.tar.gz" \
    -C /work versions.env scripts patches package app tests README.md AGENTS.md docs -C "$(dirname "$src")" src &
source_pid=$!
python3 /work/scripts/build_fpk.py "$out" "$stage/$name.fpk"
(cd "$stage" && sha256sum "$name.fpk" > "$name.fpk.sha256")
wait "$source_pid"
check_runtime_inputs
cd /work
bash scripts/verify-package.sh "$stage" "$name"
