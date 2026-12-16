"""Publish one checked build or signature set on the destination filesystem."""
from contextlib import contextmanager
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile


GENERATED = re.compile(
    r"appstore\.proxmox\.pbs\.[0-9]+\.[0-9]+\.[0-9]+-[0-9]+\.x86_64\."
    r"(?:(?:fnos\.|fygo\.)?fpk(?:\.sha256)?|debug\.zip|build-source\.tar\.gz)"
)


@contextmanager
def publication(directory):
    # Hold the same lock while reading the unsigned input and publishing a signature.
    with tempfile.TemporaryDirectory(dir=directory, prefix=".pending.") as staging:
        if os.name != "posix":
            yield Path(staging)
            return
        import fcntl
        fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX)
            yield Path(staging)
        finally:
            os.close(fd)


def publish(staging, *, prune=False):
    directory = staging.parent
    incoming = sorted(staging.iterdir())
    targets = {directory / path.name for path in incoming}
    for target in targets:
        if target.is_symlink() or (target.exists() and not target.is_file()):
            raise ValueError(f"Invalid package destination: {target}")
    if prune:
        # A fresh unsigned build also invalidates signatures of the same version.
        targets.update(path for path in directory.iterdir() if GENERATED.fullmatch(path.name)
                       and not path.is_symlink() and path.is_file())

    # Keep old files outside the auto-cleaned staging tree until rollback succeeds.
    previous = Path(tempfile.mkdtemp(dir=directory, prefix=".previous."))
    installed = []
    try:
        for target in sorted(targets):
            if target.exists():
                target.replace(previous / target.name)
        for path in incoming:
            installed.append(path.replace(directory / path.name))
    except BaseException:
        try:
            for path in installed:
                path.unlink()
            for path in previous.iterdir():
                path.replace(directory / path.name)
        except OSError as error:
            raise OSError(f"Rollback failed. Recover previous files from {previous}") from error
        previous.rmdir()
        raise
    shutil.rmtree(previous)


if __name__ == "__main__":
    stage, name = sys.argv[1:]
    with publication(Path("dist")) as staging:
        for suffix in (".fpk", ".fpk.sha256", ".debug.zip", ".build-source.tar.gz"):
            shutil.copy(Path(stage) / (name + suffix), staging)
        publish(staging, prune=True)
