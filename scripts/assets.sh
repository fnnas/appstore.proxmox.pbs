#!/usr/bin/env bash
set -euo pipefail
source /work/versions.env
mkdir -p /work/.build/assets
cd /work/.build/assets
for spec in \
    "proxmox-backup-server=$PBS_DEB_VERSION" "proxmox-backup-docs=$PBS_DEB_VERSION" \
    pbs-i18n=3.12.3 proxmox-widget-toolkit=5.2.23 libjs-extjs=7.0.0-9 \
    libjs-qrcodejs=1.20230525-pve1 fonts-font-awesome=5.0.10+really4.7.0~dfsg-4.1; do
    package=${spec%%=*}
    version=${spec#*=}
    deb=$(find . -maxdepth 1 -name "${package}_${version}_*.deb" -print -quit)
    if [[ -z $deb ]]; then
        apt-get download "$spec" >&2
        deb=$(find . -maxdepth 1 -name "${package}_${version}_*.deb" -print -quit)
    fi
    test -n "$deb"
    printf '%s\n' "$deb"
done > packages.list.tmp
mv packages.list.tmp packages.list
