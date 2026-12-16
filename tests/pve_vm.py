"""Run inside the disposable PVE client container via device_backup.py --vm."""
import json
import os
import subprocess as sp
import time
from contextlib import contextmanager
from pathlib import Path

os.chdir('/tmp')
# Boot, report sector two on debugcon, then persist a new marker on keypress.
Path('boot.s').write_text('''
.code16
.global _start
_start:
    xor %ax,%ax
    mov %ax,%es
    mov $0x600,%bx
    mov $2,%cx
    mov $0x80,%dx
    mov $0x201,%ax
    int $0x13
    jc fail
    mov %es:(%bx),%al
    out %al,$0xe9
    xor %ax,%ax
    int $0x16
    movb $66,%es:(%bx)
    mov $2,%cx
    mov $0x80,%dx
    mov $0x301,%ax
    int $0x13
    jc fail
    mov $66,%al
    out %al,$0xe9
fail:
    hlt
    jmp fail
.org 510
.word 0xaa55
''')
sp.run(['as', '--32', 'boot.s', '-o', 'boot.o'], check=True)
sp.run(['ld', '-m', 'elf_i386', '-Ttext', '0x7c00', '--oformat', 'binary', 'boot.o', '-o', 'boot'], check=True)
Path('disk').write_bytes(Path('boot').read_bytes() + b'A' + os.urandom(16 * 1024**2 - 513))
Path('qemu-server.conf').write_text('name: pbs-test\nmemory: 128\nide0: local:990/fixture.raw,size=16M\n')


@contextmanager
def machine(disk):
    log = Path(disk + '.log')
    proc = sp.Popen(['kvm', '-accel', 'tcg', '-m', '128', '-display', 'none', '-nic', 'none',
                     '-drive', f'file={disk},if=ide,index=0,format=raw,id=drive-ide0',
                     '-debugcon', 'file:' + str(log), '-qmp', 'stdio'],
                    stdin=sp.PIPE, stdout=sp.PIPE, text=True)

    def qmp(command, **args):
        print(json.dumps({'execute': command, 'arguments': args}), file=proc.stdin, flush=True)
        while True:
            result = json.loads(proc.stdout.readline())
            if 'error' in result:
                raise RuntimeError(result['error'])
            if 'return' in result:
                return result['return']

    def marker(value):
        for _ in range(100):
            if log.read_bytes() == value:
                print(disk, 'guest marker', value, flush=True)
                return
            time.sleep(.1)
        raise TimeoutError(log.read_bytes())

    try:
        assert 'QMP' in json.loads(proc.stdout.readline())
        qmp('qmp_capabilities')
        yield qmp, marker
    finally:
        proc.terminate()
        proc.wait(timeout=10)


with machine('disk') as (qmp, marker):
    snapshots = []
    for version in ('A', 'B'):
        if version == 'B':
            time.sleep(2)
            qmp('human-monitor-command', **{'command-line': 'sendkey b'})
        marker(b'A' if version == 'A' else b'AB')
        Path('expected' + version).write_bytes(Path('disk').read_bytes())
        stamp = int(time.time())
        snapshots.append('vm/990/' + time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime(stamp)))
        qmp('backup', **{'format': 'pbs', 'backup-file': os.environ['PBS_REPOSITORY'],
            'backup-id': '990', 'backup-time': stamp, 'backup-ns': 'roundtrip',
            'password': os.environ['PBS_PASSWORD'], 'fingerprint': os.environ['PBS_FINGERPRINT'],
            'devlist': 'drive-ide0', 'config-file': '/tmp/qemu-server.conf',
            'use-dirty-bitmap': True, 'encrypt': False})
        print(qmp('query-pbs-bitmap-info'), flush=True)
        for _ in range(300):
            status = qmp('query-backup')
            if status['status'] != 'active':
                break
            time.sleep(.1)
        print(status, flush=True)
        assert status['status'] == 'done'
        if version == 'B':
            assert 0 < status['transferred'] < status['total'] and status['reused'] > 0

for version, snapshot in zip(('A', 'B'), snapshots):
    sp.run(['proxmox-backup-client', 'restore', snapshot, 'qemu-server.conf', 'conf' + version,
            '--ns', 'roundtrip'], check=True)
    sp.run(['cmp', 'qemu-server.conf', 'conf' + version], check=True)
    target = 'restore' + version
    with open(target, 'xb') as output:
        output.truncate(Path('disk').stat().st_size)
    sp.run(['pbs-restore', '--repository', os.environ['PBS_REPOSITORY'], '--ns', 'roundtrip',
            snapshot, 'drive-ide0.img.fidx', target], check=True)
    sp.run(['cmp', 'expected' + version, target], check=True)
    with machine(target) as (_, marker):
        marker(version.encode())
