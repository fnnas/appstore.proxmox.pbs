#!/usr/bin/env bash
# Run in a disposable, dedicated Linux test container from the extracted package.
set -euo pipefail
[[ -f /.dockerenv && $(id -u) == 0 ]] || { printf 'Run this test in its disposable Linux container.\n' >&2; exit 1; }
pkg=/var/apps/appstore.proxmox.pbs
share=$pkg/shares/appstore.proxmox.pbs
fpk=$1
id appstore-proxmox-pbs >/dev/null 2>&1 || useradd -m -U appstore-proxmox-pbs
if [[ -e $pkg ]]; then mv -T -- "$pkg" "$pkg.fixture.$(date +%s%N)"; fi
mkdir -p "$pkg/target" "$pkg/tmp" "$share"
tar -xf "$fpk" -C "$pkg"
python3 - "$pkg/config/privilege" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    privilege = json.load(f)
assert privilege['defaults']['run-as'] == 'package'
assert privilege['username'] == privilege['groupname'] == 'appstore-proxmox-pbs'
PY
tar -xzf "$pkg/app.tgz" -C "$pkg/target"
chown appstore-proxmox-pbs:appstore-proxmox-pbs "$pkg/target" "$pkg/tmp"
chown appstore-proxmox-pbs:nogroup "$share"
chmod 2770 "$share"
run() {
    runuser -u appstore-proxmox-pbs -- env TRIM_DATA_SHARE_PATHS="$share" TRIM_APPDEST="$pkg/target" "$@"
}
trap 'run "$pkg/cmd/main" stop || true' EXIT
if run env -u TRIM_DATA_SHARE_PATHS TRIM_TEMP_LOGFILE="$pkg/tmp/error" "$pkg/cmd/main" start; then exit 1; fi
grep -q 'data share is missing' "$pkg/tmp/error"
run env -u TRIM_DATA_SHARE_PATHS "$pkg/cmd/main" stop
run mkdir -p "$share/datastores/default/.chunks"
if ! run "$pkg/cmd/main" start; then cat "$share/state/log/lifecycle.log"; exit 1; fi
run "$pkg/cmd/main" status
[[ ! -e "$pkg/wizard/config" ]]
proxy_pid=$(cat /dev/shm/appstore.proxmox.pbs/proxy.pid)
run "$pkg/cmd/main" start
[[ $(cat /dev/shm/appstore.proxmox.pbs/proxy.pid) == "$proxy_pid" ]]
[[ -d "$share/datastores/default/.chunks" ]]
[[ -d "$share/datastores/default/.chunks/ffff" ]]
compgen -G "$share/datastores/.default-incomplete-*" >/dev/null
url=http://localhost/app/appstore-proxmox-pbs
sock=$pkg/target/app.sock
headers=(-H 'X-Trim-Userid: 1000' -H 'X-Trim-Isadmin: true' -H 'X-Trim-Username: tester')
request() { curl --unix-socket "$sock" -sS "${headers[@]}" "$@"; }
login=$(request "$url/")
grep -q 'Continue with the current NAS account' <<< "$login"
grep -q 'type="submit" autofocus' <<< "$login"
grep -q 'href="/app/appstore-proxmox-pbs/?local=1"' <<< "$login"
[[ $login != *wallpaper* ]]
for origin in null http://localhost:5667 https://localhost; do
    [[ $(request -o /dev/null -w '%{http_code}' -X POST -H "Origin: $origin" "$url/_nas/login") == 403 ]]
done
form=$(request "$url/" | sed -nE 's/.*login\?form=([a-f0-9]+)".*/\1/p')
[[ -n $form ]]
http_head=$(request -D - -o /dev/null -X POST -H 'Origin: http://localhost' "$url/_nas/login?form=$form")
http_cookie=$(sed -nE 's/^set-cookie: (PBSNasHttpSession=[^;]+).*/\1/pI' <<< "$http_head")
[[ -n $http_cookie && $http_head != *Secure* ]]
request --fail -H "Cookie: $http_cookie" "$url/_nas/direct" | grep -q '"enabled":false'
[[ $(request -o /dev/null -w '%{http_code}' -H "Cookie: $http_cookie" -X POST "$url/_nas/direct/disable") == 403 ]]
request --fail -H "Cookie: $http_cookie" -H 'X-PBS-Action: 1' -H 'Origin: http://localhost' -X POST "$url/_nas/direct/disable" | grep -q '"enabled":false'
headers+=(-H 'X-Forwarded-Proto: https')
head=$(request -D - -o /dev/null -X POST -H 'Sec-Fetch-Site: same-origin' "$url/_nas/login")
cookie=$(sed -nE 's/^set-cookie: (PBSNasSession=[^;]+).*/\1/pI' <<< "$head")
[[ -n $cookie && $head == *Secure* ]]
request -H "Cookie: $cookie" "$url/" > /tmp/pbs-smoke-index.html
grep -q 'uid-1000@nas' /tmp/pbs-smoke-index.html
request --fail -H "Cookie: $cookie" "$url/api2/json/admin/datastore" | grep -q default
direct() {
    local args=()
    if [[ -n ${1:-} ]]; then args=(-X POST -H 'Sec-Fetch-Site: same-origin'); fi
    request --fail -H "Cookie: $cookie" "${args[@]}" "$url/_nas/direct${1:-}"
}
for tool in api-viewer lto-barcode prune-simulator; do
    request --fail -H "Cookie: $cookie" "$url/docs/$tool/index.html" > "/tmp/$tool.html"
    grep -q 'src="../../extjs/ext-all.js"' "/tmp/$tool.html"
done
for resource in extjs/ext-all.js extjs/charts.js extjs/theme-crisp/resources/theme-crisp-all.css fontawesome/css/font-awesome.css docs/proxmox-backup.pdf; do
    request --fail -H "Cookie: $cookie" "$url/$resource" -o /dev/null
done
direct | python3 -c 'import json,sys; assert json.load(sys.stdin)==dict(enabled=False,ipv4=True,ipv6=True,listening4=False,listening6=False,error=None)'
for api in "nodes/$(hostname -s)/disks" "config/tape-backup-job" "tape/drive" "config/acme"; do
    [[ $(request -o /dev/null -w '%{http_code}' -H "Cookie: $cookie" "$url/api2/json/$api") == 501 ]]
done
[[ $(curl --unix-socket "$sock" -sS -o /dev/null -w '%{http_code}' -H 'X-Trim-Userid: 1000' -H 'X-Trim-Isadmin: false' -H "Cookie: $cookie" "$url/api2/json/admin/datastore") == 401 ]]
csrf=$(sed -n 's/.*CSRFPreventionToken: "\([^"]*\)".*/\1/p' /tmp/pbs-smoke-index.html)
[[ -n $csrf ]]
request --fail -H "Cookie: $cookie" -H "CSRFPreventionToken: $csrf" \
    -d 'userid=backup-test@pbs&password=temporary-fixture-only' "$url/api2/json/access/users"
request --fail -H "Cookie: $cookie" -H "CSRFPreventionToken: $csrf" -X PUT \
    --data-urlencode 'path=/datastore/default' --data-urlencode 'auth-id=backup-test@pbs' \
    -d 'role=DatastoreAdmin' "$url/api2/json/access/acl" >/dev/null
check_saved() {
    python3 -c 'import json,sys; assert json.load(open(sys.argv[1])) == json.loads(sys.argv[2])' "$share/config/direct-port" "$1"
}
check_saved '{"enabled":false,"ipv4":true,"ipv6":true}'
for blocked in 4 6; do
    coproc BLOCKER { exec python3 -uc '
import socket, sys
v6 = sys.argv[1] == "6"
s = socket.socket(socket.AF_INET6 if v6 else socket.AF_INET)
if v6: s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("::" if v6 else "0.0.0.0", 8007))
s.listen()
print("ready")
input()' "$blocked"; }
    blocker_pid=$BLOCKER_PID
    read -r ready <&"${BLOCKER[0]}"
    [[ $ready == ready ]]
    failure=$(direct "/enable?ip=$blocked")
    python3 -c 'import json,sys; d=json.load(sys.stdin); assert not d["enabled"] and "os error 98" in d["error"],d' <<< "$failure"
    [[ $(direct) == "$failure" ]]
    partial=$(direct '/enable?ip=46')
    python3 -c 'import json,sys; d=json.load(sys.stdin); b=sys.argv[1]; assert d["enabled"] and d["listening4"]==(b=="6") and d["listening6"]==(b=="4") and "IPv"+b in d["error"],d' "$blocked" <<< "$partial"
    check_saved '{"enabled":true,"ipv4":true,"ipv6":true}'
    addr=127.0.0.1
    if [[ $blocked == 4 ]]; then addr='[::1]'; fi
    curl --noproxy '*' -kfSs --max-time 5 "https://$addr:8007/" >/dev/null
    printf '\n' >&"${BLOCKER[1]}"
    wait "$blocker_pid"
    direct /enable | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["listening4"] and d["listening6"] and not d["error"],d'
    direct /disable >/dev/null
    sleep 0.2
done
direct /enable | python3 -c 'import json,sys; assert json.load(sys.stdin)==dict(enabled=True,ipv4=True,ipv6=True,listening4=True,listening6=True,error=None)'
check_saved '{"enabled":true,"ipv4":true,"ipv6":true}'
curl -kfSs -d 'username=backup-test@pbs&password=temporary-fixture-only' https://127.0.0.1:8007/api2/json/access/ticket | grep -q 'PBS:'
if [[ -n ${PBS_BACKUP_CLIENT:-} ]]; then
    export PBS_REPOSITORY='backup-test@pbs@127.0.0.1:default'
    export PBS_PASSWORD='temporary-fixture-only'
    export PBS_FINGERPRINT
    PBS_FINGERPRINT=$(openssl x509 -in "$share/config/proxy.pem" -noout -fingerprint -sha256 | cut -d= -f2)
    fixture=$(mktemp -d)
    mkdir "$fixture/input"
    printf 'Proxmox Backup Server package test\n' > "$fixture/input/sample"
    "$PBS_BACKUP_CLIENT" backup fixture.pxar:"$fixture/input" --backup-id package-smoke
    snapshot=$("$PBS_BACKUP_CLIENT" snapshot list host/package-smoke --output-format json |
        python3 -c 'import datetime,json,sys; d=json.load(sys.stdin)[0]; timestamp=datetime.datetime.fromtimestamp(d["backup-time"], datetime.timezone.utc); print(timestamp.strftime("host/package-smoke/%Y-%m-%dT%H:%M:%SZ"))')
    "$PBS_BACKUP_CLIENT" restore "$snapshot" fixture.pxar "$fixture/restored"
    cmp "$fixture/input/sample" "$fixture/restored/sample"
    if [[ ${PBS_TEST_VM:-0} == 1 ]]; then
        "$PBS_BACKUP_CLIENT" namespace create roundtrip
        timeout 180 python3 tests/pve_vm.py
    fi
fi
direct /disable | python3 -c 'import json,sys; assert json.load(sys.stdin)==dict(enabled=False,ipv4=True,ipv6=True,listening4=False,listening6=False,error=None)'
check_saved '{"enabled":false,"ipv4":true,"ipv6":true}'
[[ $(cat /dev/shm/appstore.proxmox.pbs/proxy.pid) == "$proxy_pid" ]]
if curl -ksS --connect-timeout 1 https://127.0.0.1:8007/ >/dev/null 2>&1; then exit 1; fi
run "$pkg/cmd/main" status
runtime=/dev/shm/appstore.proxmox.pbs
api_pid=$(cat "$runtime/api.pid")
# An unrelated application-user process may mention the program path.
# Losing the PID files must neither stop it nor orphan the actual daemons.
run bash -c 'echo "$$" > "$1"; exec -a "$2" sleep 90' _ \
    "$runtime/other.pid" "$pkg/target/bin/proxmox-backup-api" &
other_job=$!
for i in {1..50}; do
    [[ -s $runtime/other.pid ]] && break
    sleep 0.1
done
other_pid=$(cat "$runtime/other.pid")
cp "$runtime/other.pid" "$runtime/api.pid"
rm "$runtime/proxy.pid"
run env -u TRIM_DATA_SHARE_PATHS "$pkg/cmd/main" stop
kill -0 "$other_pid"
kill -TERM "$other_pid"
wait "$other_job" || true
for pid in "$api_pid" "$proxy_pid"; do
    if grep -zsq 'proxmox-backup-' "/proc/$pid/cmdline"; then exit 1; fi
done
status=0
run "$pkg/cmd/main" status || status=$?
[[ $status == 3 && ! -e $sock && ! -e /dev/shm/appstore.proxmox.pbs/api.sock ]]
run env TRIM_DATA_SHARE_PATHS=/missing "$pkg/cmd/main" stop
# Re-register the original store after losing its configuration. Keep every
# backup and require the same directory inode, even on a setgid share.
store="$share/datastores/default"
inode=$(stat -c %i "$store")
run mv "$share/config/datastore.cfg" "$pkg/tmp/original.cfg"
run chmod 0777 "$store/.chunks/0000"
if run "$pkg/cmd/main" start; then exit 1; fi
run chmod 0700 "$store/.chunks/0000"
run "$pkg/cmd/main" start
run "$pkg/cmd/main" status
check_saved '{"enabled":false,"ipv4":true,"ipv6":true}'
[[ -d $store/.chunks/ffff && $(stat -c %i "$store") == "$inode" ]]
grep -q '^datastore: default' "$share/config/datastore.cfg"
if [[ -n ${PBS_BACKUP_CLIENT:-} ]]; then
    head=$(request --fail -D - -o /dev/null -X POST -H 'Sec-Fetch-Site: same-origin' "$url/_nas/login")
    cookie=$(sed -nE 's/^set-cookie: (PBSNasSession=[^;]+).*/\1/pI' <<< "$head")
    direct '/enable?ip=4' >/dev/null
    "$PBS_BACKUP_CLIENT" restore "$snapshot" fixture.pxar "$fixture/recovered"
    cmp "$fixture/input/sample" "$fixture/recovered/sample"
    direct /disable >/dev/null
    echo 'Recovered the original snapshot after datastore re-registration'
fi
printf 'Package user, datastore, NAS authentication, feature stubs, and direct HTTPS checks passed.\n'
