#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
source versions.env
cd "${1:-dist}"
fpk="$PWD/appstore.proxmox.pbs.$PACKAGE_VERSION.x86_64.fpk"
sha256sum -c "$fpk.sha256"
python3 - "${fpk%.fpk}.build-source.tar.gz" "$PBS_DEB_VERSION" <<'PY'
import sys
import tarfile

with tarfile.open(sys.argv[1]) as source:
    for name in ('README.md', 'AGENTS.md', 'scripts/container-build.sh', 'versions.env'):
        assert source.getmember(name).isfile(), name
    entry = source.extractfile('src/debian/changelog').readline().decode().split()
    assert entry[1] == f'({sys.argv[2]})', entry
PY
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
tar -xf "$fpk" -C "$work"
cd "$work"
[[ -f manifest && -f app.tgz && -x cmd/main ]]
grep -Eq '^appname += appstore\.proxmox\.pbs$' manifest
expected=$(awk '$1 == "checksum" {print $NF}' manifest)
[[ $expected =~ ^[0-9a-f]{32}$ ]]
printf '%s  app.tgz\n' "$expected" | md5sum -c
[[ $(awk '$1 == "version" {print $NF}' manifest) == "$PACKAGE_VERSION" ]]
[[ ! -e META-INF && ! -e app ]]
for hook in cmd/*; do test -x "$hook"; done
python3 - "${fpk%.fpk}.debug.zip" <<'PY'
import json
import sys
import zipfile
with zipfile.ZipFile(sys.argv[1]) as maps:
    for program in ('api', 'proxy', 'manager'):
        maps.extract('rust/proxmox-backup-' + program + '.debug')
    for js in ('proxmox-backup-gui.js', 'package.js'):
        data = json.loads(maps.read('frontend/' + js + '.map'))
        assert data['version'] == 3 and data['file'] == js
        assert len(data['sources']) == len(data['sourcesContent']) > 0
        assert len(data['mappings'].split(';')) == sum(s.count('\n') for s in data['sourcesContent'])

import tarfile
from collections import Counter

with tarfile.open('app.tgz', 'r|gz') as archive:
    names = Counter()
    for member in archive:
        assert not (member.issym() or member.islnk()), member.name
        if member.isfile():
            names[member.name] += 1
            assert names[member.name] == 1, member.name
            if member.name == "run-pbs" or member.name.startswith(("bin/", "lib/ld-linux-")):
                assert member.mode & 0o111, member.name
for program in ('api', 'proxy', 'manager'):
    assert names['bin/proxmox-backup-' + program] == 1, program
for filename in ('ext-all.js', 'charts.js', 'proxmox-backup.pdf'):
    assert sum(n for path, n in names.items() if path.endswith('/' + filename)) == 1, filename
assert not any(path.endswith(('.js.map', '.css.map', '.debug')) for path in names)
assert not any('/extjs/' in path and '-debug' in path for path in names)
assert not any(path.startswith(('deb-root/', 'src/', '.build/')) for path in names)
print('Verified binaries, shared assets and installer-safe archive entries')
PY

tar -xzf app.tgz bin
export LC_ALL=C
for binary in bin/proxmox-backup-{api,proxy,manager}; do
    symbols="rust/${binary##*/}.debug"
    id=$(readelf -n "$binary" | awk '/Build ID:/ {print $3}')
    [[ -n $id ]]
    objcopy --dump-section .note.gnu.build-id=program.id "$binary" /dev/null
    objcopy --dump-section .note.gnu.build-id=symbols.id "$symbols" /dev/null
    cmp program.id symbols.id
    readelf -p .gnu_debuglink "$binary" | grep -F "${symbols##*/}" >/dev/null
    objdump -h "$symbols" | grep -F '.debug_line ' >/dev/null
    if readelf -SW "$binary" | grep -E '\.(debug_info|debug_line|symtab) ' >/dev/null; then exit 1; fi
    address=$(nm -C "$symbols" | awk '$3 ~ /^proxmox_backup_(api|manager|proxy)::main$/ {print $1}')
    [[ -n $address ]]
    location=$(addr2line -e "$symbols" "$address")
    [[ $location =~ \.rs:[1-9][0-9]* ]]
    printf 'Verified %s (%s) at %s\n' "$binary" "$id" "$location"
done
