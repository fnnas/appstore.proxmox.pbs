#!/usr/bin/env bash
# Run inside the builder, from the project root.
set -euo pipefail
stage=$1
name=$2
bash tests/archive.sh "$stage" &
archive_pid=$!
smoke_status=0
bash tests/smoke.sh "$stage/$name.fpk" || smoke_status=$?
wait "$archive_pid"
if ((smoke_status)); then exit "$smoke_status"; fi

python3 "$(dirname -- "$0")/publish.py" "$stage" "$name"
