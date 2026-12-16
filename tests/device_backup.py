"""Run against an installed test FPK. Creates and removes a private datastore and user."""
import json
import os
import secrets
import subprocess
import sys
import time
from pathlib import Path
from contextlib import ExitStack
from urllib.parse import quote

from playwright.sync_api import sync_playwright
from backup_target import repository

base = sys.argv[1].rstrip('/')
store = 'qa-' + secrets.token_hex(6)
user = store + '@pbs'
password = secrets.token_urlsafe(32)
root = 'admin/datastore/' + store
scope = {'ns': 'roundtrip'}
group = dict(scope, **{'backup-type': 'host', 'backup-id': 'fixture'})


def api(method, path, data=None, expected=200):
    status, result = page.evaluate('''async ([method,path,data]) => {
        let url='/api2/json/'+path;
        let opts={method,headers:{CSRFPreventionToken:Proxmox.CSRFPreventionToken}};
        if (data) {
            const params=new URLSearchParams(data);
            if (method==='GET'||method==='DELETE') url+='?'+params;
            else opts.body=params;
        }
        const r=await fetch(url,opts);
        return [r.status,await r.text()];
    }''', [method, path, data])
    if status != expected:
        raise RuntimeError(f'{method} {path}: {status} {result[:300]}')
    if expected == 200:
        return json.loads(result)['data']


def check_stubs():
    paths = ['tape/drive', 'config/tape-backup-job', 'config/tape-encryption-keys',
             'config/acme/account', 'config/notifications/endpoints/sendmail',
             'admin/datastore/default/mount', 'admin/datastore/default/unmount']
    paths.extend('nodes/localhost/' + route for route in [
        'apt/repositories', 'subscription', 'disks/list', 'termproxy', 'vncwebsocket',
        'syslog', 'journal', 'report', 'services', 'certificates/acme'])
    for path in paths:
        api('GET', path, expected=501)
    print('Stub checks passed:', len(paths))


def task(method, path, data=None):
    upid = api(method, path, data)
    assert upid.startswith('UPID:')
    target = 'nodes/localhost/tasks/' + quote(upid, safe='')
    for _ in range(240):
        info = api('GET', target + '/status')
        if info['status'] == 'stopped':
            print(method, path, info['exitstatus'], flush=True)
            assert info['exitstatus'] == 'OK', api('GET', target + '/log')[-5:]
            return
        time.sleep(1)
    raise TimeoutError(path)


def direct(action=''):
    result = page.evaluate('''async action => (await fetch('/_nas/direct'+action, {
        method:action?'POST':'GET',headers:{'X-PBS-Action':'1'}
    })).json()''', action)
    if action:
        assert result['enabled'] == (action == '/enable'), result
    return result['enabled']


def restart():
    desktop = page.context.new_page()
    desktop.goto(base)
    desktop.locator('[title="应用中心"]').first.dblclick()
    desktop.get_by_text('已安装', exact=True).first.click()
    center = desktop.locator('.trim-ui__app-layout--window').filter(has_text='已安装')
    name = center.get_by_text('Proxmox Backup Server', exact=True).last
    name.click()
    controls = center.get_by_text('应用设置', exact=True).last.locator('xpath=../..')
    controls.locator('button[aria-haspopup=true]').click()
    if api('GET', 'nodes/localhost/tasks', {'running': 'true'}):
        raise RuntimeError('Active tasks: skip restart')
    desktop.locator('.semi-dropdown:visible').get_by_text('停用', exact=True).click()
    desktop.wait_for_timeout(1000)
    dialog = desktop.get_by_role('dialog').filter(has_text='停用')
    if dialog.count():
        print('Stop confirmation', dialog.inner_text()[:200], flush=True)
        dialog.filter(has_text='Proxmox Backup Server').get_by_text('确定', exact=True).click(timeout=4000)
    enable = controls.get_by_text('启用', exact=True)
    enable.wait_for(timeout=45000)
    enable.click()
    desktop.get_by_text('应用设置', exact=True).last.locator('xpath=../..').get_by_text('打开', exact=True).wait_for(timeout=60000)
    desktop.close()
    page.goto(base + '/app/appstore-proxmox-pbs/')
    if page.get_by_role('button', name='使用当前 NAS 账号登录').count():
        page.get_by_role('button', name='使用当前 NAS 账号登录').click()
    page.get_by_text('Dashboard', exact=True).first.wait_for()
    assert direct()
    assert len(api('GET', root + '/snapshots', scope)) == 3
    print('Restart preserved snapshots and listener', flush=True)


def schedule():
    api('POST', 'config/verify', {'id': store, 'store': store, 'schedule': '*:*', 'ignore-verified': 'false'})
    try:
        for _ in range(50):
            jobs = api('GET', 'admin/verify', {'store': store})
            job = next(j for j in jobs if j['id'] == store)
            if job.get('last-run-endtime'):
                assert job['last-run-state'] == 'OK', job['last-run-state']
                print('Scheduled verification OK', flush=True)
                return
            time.sleep(3)
        raise TimeoutError('Scheduled verification did not run')
    finally:
        api('DELETE', 'config/verify/' + store)


def test_jobs(path):
    target = store + '-copy'
    copied = 'admin/datastore/' + target + '/snapshots'
    task('POST', 'config/datastore', {'name': target, 'path': path + '-copy'})
    with ExitStack() as jobs:
        jobs.callback(task, 'DELETE', 'config/datastore/' + target, {'destroy-data': 'true'})
        for kind, params in [
            ('sync', {'remote-store': store, 'owner': page.evaluate('Proxmox.UserName')}),
            ('verify', {'ignore-verified': 'false'}),
            ('prune', {'keep-last': 1, 'schedule': 'monthly'}),
        ]:
            job = kind + '/' + store
            api('POST', 'config/' + kind, dict(params, id=store, store=target))
            jobs.callback(api, 'DELETE', 'config/' + job)
            assert api('GET', 'config/' + job)['store'] == target
            task('POST', 'admin/' + job + '/run')
            items = api('GET', copied, scope)
            if kind == 'sync':
                def ids(rows):
                    return sorted((s['backup-id'], s['backup-time']) for s in rows)
                assert ids(items) == ids(api('GET', root + '/snapshots', scope))
            if kind == 'prune':
                assert len(items) == 2
                assert len(api('GET', root + '/snapshots', scope)) == 3


def client():
    fingerprint = api('GET', 'nodes/localhost/certificates/info')[0]['fingerprint']
    env = dict(os.environ, PBS_PASSWORD=password, PBS_FINGERPRINT=fingerprint,
               PBS_REPOSITORY=repository(base, user, store),
               WSLENV='PBS_PASSWORD/u:PBS_REPOSITORY/u:PBS_FINGERPRINT/u')
    cmd = ['wsl', '-d', 'Debian12', '-u', 'root', '--cd', '/', '--', 'docker', 'run',
           '--rm', '-i', '-e', 'PBS_PASSWORD', '-e', 'PBS_FINGERPRINT', '-e', 'PBS_REPOSITORY',
           '--entrypoint', '/bin/bash', 'makedie/proxmox_ve:9.2.21', '-s']
    if '--vm' in sys.argv:
        cmd[-3], cmd[-1] = 'python3', '-'
        subprocess.run(cmd, env=env, check=True, timeout=150,
                       input=Path(__file__).with_name('pve_vm.py').read_bytes())
        return
    subprocess.run(cmd, env=env, check=True, timeout=180, input=br'''
set -euo pipefail
mkdir /tmp/input
dd if=/dev/urandom of=/tmp/input/stable bs=1M count=5 status=none
for n in 1 2; do
    printf '%s\n' "$n" > /tmp/input/version
    stamp=$(date +%s)
    proxmox-backup-client backup files.pxar:/tmp/input --backup-id fixture --backup-time "$stamp" --ns roundtrip
    snapshot="host/fixture/$(date -u -d "@$stamp" +%FT%TZ)"
    proxmox-backup-client restore "$snapshot" files.pxar /tmp/restored-$n --ns roundtrip
    diff -r /tmp/input /tmp/restored-$n
    sleep 2
done
proxmox-backup-client key create /tmp/qa-key --kdf none
dd if=/dev/urandom of=/tmp/disk bs=1M count=8 status=none
stamp=$(date +%s)
proxmox-backup-client backup disk.img:/tmp/disk --backup-id image --backup-time "$stamp" --ns roundtrip --keyfile /tmp/qa-key
snapshot="host/image/$(date -u -d "@$stamp" +%FT%TZ)"
proxmox-backup-client restore "$snapshot" disk.img /tmp/disk-restored --ns roundtrip --keyfile /tmp/qa-key
cmp /tmp/disk /tmp/disk-restored
echo 'Encrypted fixed-index image restored and compared'
''')


with sync_playwright() as p, ExitStack() as cleanup:
    browser = p.chromium.launch(channel='chrome')
    page = browser.new_context(ignore_https_errors=True, locale='zh-CN').new_page()
    page.goto(base)
    page.locator('input[name=username]').fill(os.environ['PBS_TEST_NAS_USER'])
    page.locator('input[name=password]').fill(os.environ['PBS_TEST_NAS_PASSWORD'])
    page.get_by_text('登录', exact=True).click()
    page.locator('[title="应用中心"]').first.wait_for()
    page.goto(base + '/app/appstore-proxmox-pbs/')
    page.get_by_role('button', name='使用当前 NAS 账号登录').click()
    page.get_by_text('Dashboard', exact=True).first.wait_for()
    print('Fixture', store, flush=True)
    check_stubs()
    if not direct():
        direct('/enable')
        cleanup.callback(direct, '/disable')
    path = '/var/apps/appstore.proxmox.pbs/shares/appstore.proxmox.pbs/datastores/' + store
    task('POST', 'config/datastore', {'name': store, 'path': path})
    cleanup.callback(task, 'DELETE', 'config/datastore/' + store, {'destroy-data': 'true'})
    api('POST', 'access/users', {'userid': user, 'password': password})
    cleanup.callback(api, 'DELETE', 'access/users/' + user)
    api('POST', root + '/namespace', {'name': scope['ns']})
    api('PUT', 'access/acl', {'path': '/datastore/' + store + '/roundtrip', 'auth-id': user, 'role': 'DatastoreBackup'})
    client()
    if '--vm' in sys.argv:
        rows = api('GET', root + '/snapshots', scope)
        assert len(rows) == 2 and all(r['backup-type'] == 'vm' and r['backup-id'] == '990' for r in rows)
        task('POST', root + '/verify', scope)
        print('VM roundtrip passed')
        sys.exit(0)
    images = api('GET', root + '/snapshots', dict(group, **{'backup-id': 'image'}))
    assert len(images) == 1
    assert any(f['filename'] == 'disk.img.fidx' and f['crypt-mode'] == 'encrypt' for f in images[0]['files'])
    snaps = sorted(api('GET', root + '/snapshots', group), key=lambda s: s['backup-time'])
    assert len(snaps) == 2
    if '--restart' in sys.argv:
        restart()
    if '--schedule' in sys.argv:
        schedule()
    test_jobs(path)
    first = dict(group, **{'backup-time': snaps[0]['backup-time']})
    api('PUT', root + '/notes', dict(first, notes='roundtrip'))
    assert api('GET', root + '/notes', first) == 'roundtrip'
    task('POST', root + '/verify', scope)
    api('PUT', root + '/protected', dict(first, protected='true'))
    assert api('GET', root + '/protected', first)
    policy = dict(group, **{'keep-last': 1})
    api('POST', root + '/prune', policy)
    assert len(api('GET', root + '/snapshots', group)) == 2
    api('PUT', root + '/protected', dict(first, protected='false'))
    api('POST', root + '/prune', dict(policy, **{'dry-run': 'true'}))
    assert len(api('GET', root + '/snapshots', group)) == 2
    api('POST', root + '/prune', policy)
    remaining = api('GET', root + '/snapshots', group)
    assert [s['backup-time'] for s in remaining] == [snaps[-1]['backup-time']]
    task('POST', root + '/gc')
    api('DELETE', root + '/namespace', dict(scope, **{'delete-groups': 'true'}))
print('Device backup lifecycle passed')
