#!/usr/bin/env bash
set -euo pipefail
source /work/versions.env
work=$(mktemp -d /tmp/appstore-pbs.XXXXXXXX)
export CARGO_TARGET_DIR=/var/tmp/appstore-pbs-target
mkdir -p "$CARGO_TARGET_DIR"
# A single tar preserves executable bits and avoids thousands of small writes to WSL mounts.
cargo_cache=/work/.build/cargo-target.tar
if [[ -s $cargo_cache ]]; then
    echo "Restoring Cargo build artifacts"
    tar -xf "$cargo_cache" -C "$CARGO_TARGET_DIR"
fi
mkdir "$work/src"
git -c safe.directory=/work/upstream/proxmox-backup -C /work/upstream/proxmox-backup archive "$PBS_COMMIT" | tar -xf - -C "$work/src"
mkdir "$work/src/package-proxmox"
cp -a "/usr/share/cargo/registry/proxmox-rest-server-$REST_VERSION" "$work/src/package-proxmox/proxmox-rest-server"
cp -a "/usr/share/cargo/registry/proxmox-sys-$SYS_VERSION" "$work/src/package-proxmox/proxmox-sys"
export LC_ALL=C
for patch in /work/patches/proxmox/[0-9][0-9][0-9][0-9]-*.patch; do
    printf 'Applying %s\n' "${patch##*/}"
    (cd "$work/src/package-proxmox" && git apply --whitespace=error-all "$patch")
done
cd "$work/src"
for patch in /work/patches/proxmox-backup/[0-9][0-9][0-9][0-9]-*.patch; do
    printf 'Applying %s\n' "${patch##*/}"
    git apply --whitespace=error-all "$patch"
done
export REPOID="$PBS_COMMIT" CARGO_PROFILE_RELEASE_DEBUG=1 CARGO_PROFILE_RELEASE_STRIP=none CARGO_PROFILE_RELEASE_LTO=false
# Download versioned UI packages while Rust compiles.
bash /work/scripts/assets.sh &
assets_pid=$!
cargo build --offline --release -j "${PBS_BUILD_JOBS:-10}" --bin proxmox-backup-api --bin proxmox-backup-proxy --bin proxmox-backup-manager
mkdir -p /work/.build/bin
for name in proxmox-backup-api proxmox-backup-proxy proxmox-backup-manager; do
    install -m755 "$CARGO_TARGET_DIR/release/$name" "/work/.build/bin/$name"
done
tar -cf "$cargo_cache.tmp" -C "$CARGO_TARGET_DIR" .
mv "$cargo_cache.tmp" "$cargo_cache"
wait "$assets_pid"
bash /work/scripts/package.sh "$work/src"
