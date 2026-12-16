#!/usr/bin/env bash
set -euo pipefail
source /work/versions.env
cd /work
repo=upstream/proxmox-backup
# The CI bind mount belongs to the runner, not the container user.
export GIT_CONFIG_COUNT=2
export GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0=/work
export GIT_CONFIG_KEY_1=safe.directory GIT_CONFIG_VALUE_1="/work/$repo"
if [[ -e .git ]]; then
    if [[ $(git rev-parse ":$repo") != "$PBS_COMMIT" ]]; then
        echo "Submodule pointer does not match PBS_COMMIT in versions.env" >&2
        exit 1
    fi
    if [[ ! -e $repo/.git ]]; then
        git submodule update --init --depth 1 -- "$repo"
    fi
elif [[ ! -e $repo/.git ]]; then
    # Exported build-source archives do not contain the superproject index.
    git clone --quiet --depth 1 --branch "$PBS_TAG" https://git.proxmox.com/git/proxmox-backup.git "$repo"
fi
if [[ $(git -C "$repo" rev-parse HEAD) != "$PBS_COMMIT" ]]; then
    echo "Check local edits, then run git submodule update --init -- $repo" >&2
    exit 1
fi
