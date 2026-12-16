"""Build a nested gzip/USTAR application package from the staged PBS tree."""
import argparse
import gzip
import hashlib
from pathlib import Path
import tarfile


def archive(root, target, *, outer=False):
    with target.open("wb") as output:
        with gzip.GzipFile(filename="", fileobj=output, mode="wb", compresslevel=9, mtime=0) as gz:
            with tarfile.open(fileobj=gz, mode="w", format=tarfile.USTAR_FORMAT) as tar:
                for path in sorted(root.rglob("*")):
                    relative = path.relative_to(root)
                    if outer and relative.parts[0] == "app":
                        continue
                    if path.is_symlink() or not (path.is_dir() or path.is_file()):
                        raise ValueError(f"Unsupported archive entry: {path}")
                    name = relative.as_posix()
                    info = tarfile.TarInfo(name)
                    if path.is_dir():
                        # Git does not preserve empty staging directories such as wizard/.
                        if not any(path.iterdir()):
                            continue
                        info.type, info.mode = tarfile.DIRTYPE, 0o755
                        tar.addfile(info)
                        continue
                    executable = name.startswith("cmd/") if outer else (
                        name == "run-pbs" or name.startswith(("bin/", "lib/ld-linux-"))
                    )
                    info.mode = 0o755 if executable else 0o644
                    info.size = path.stat().st_size
                    with path.open("rb") as source:
                        tar.addfile(info, source)


def build(root, target):
    app = root / "app.tgz"
    archive(root / "app", app)
    with app.open("rb") as stream:
        digest = hashlib.file_digest(stream, "md5").hexdigest()
    manifest = root / "manifest"
    text = manifest.read_text(encoding="utf-8").rstrip()
    if any(line.partition("=")[0].strip() == "checksum" for line in text.splitlines()):
        raise ValueError("The staging manifest already contains a checksum")
    manifest.write_bytes(f"{text}\nchecksum              = {digest}\n".encode())
    archive(root, target, outer=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    build(args.stage, args.output)
