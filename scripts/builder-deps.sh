#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
# Use the upstream public PBS and Debian archives in the disposable builder.
sed -i 's|https://mirrors.ustc.edu.cn/debian|https://deb.debian.org/debian|g' /etc/apt/sources.list.d/debian.sources
find /etc/apt/sources.list.d -maxdepth 1 -name 'pve-*.list' -delete
keyring=/usr/share/keyrings/proxmox-archive-keyring.gpg
test -r "$keyring"
printf 'deb [signed-by=%s] https://download.proxmox.com/debian/pbs trixie pbs-no-subscription\n' "$keyring" > /etc/apt/sources.list.d/pbs.list
printf 'deb [signed-by=%s] https://download.proxmox.com/debian/devel trixie main\n' "$keyring" > /etc/apt/sources.list.d/proxmox-devel.list
mkdir -p /work/.build/apt
# Keep downloaded build dependencies outside the disposable container.
printf 'Dir::Cache::archives "/work/.build/apt/";\n' > /etc/apt/apt.conf.d/99pbs-cache
apt-get -o Acquire::Retries=3 update
apt-get -y --no-install-recommends install git curl ca-certificates python3 binutils file netcat-openbsd
bash /work/scripts/fetch.sh
DEB_BUILD_PROFILES=nodoc apt-get -y --no-install-recommends build-dep /work/upstream/proxmox-backup
