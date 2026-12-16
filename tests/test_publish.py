import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from scripts.publish import publication, publish


class RollbackTest(unittest.TestCase):
    def test_error_during_install_keeps_previous_set(self):
        name = "appstore.proxmox.pbs.4.2.15-1.x86_64"
        for signed in (False, True):
            with self.subTest(signed=signed), tempfile.TemporaryDirectory() as tmp:
                dist = Path(tmp)
                target = name + (".fnos" if signed else "") + ".fpk"
                original = {target: b"old", target + ".sha256": b"hash", name + ".fygo.fpk": b"signed"}
                for path, data in original.items():
                    (dist / path).write_bytes(data)
                with publication(dist) as staging:
                    (staging / target).write_bytes(b"new")
                    checksum = staging / (target + ".sha256")
                    checksum.write_bytes(b"new hash")
                    replace = Path.replace

                    def fail_second(path, dest):
                        if path == checksum:
                            self.assertEqual((dist / target).read_bytes(), b"new")
                            raise OSError("fixture write failure")
                        return replace(path, dest)

                    with patch.object(Path, "replace", fail_second):
                        with self.assertRaisesRegex(OSError, "fixture write failure"):
                            publish(staging, prune=not signed)
                self.assertEqual({p.name: p.read_bytes() for p in dist.iterdir()}, original)


@unittest.skipUnless(os.name == "posix", "Requires the Linux build shell")
class PublishTest(unittest.TestCase):
    def test_replace_only_generated_outputs_after_success(self):
        script = Path(__file__).resolve().parents[1] / "scripts/verify-package.sh"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            stage, dist = root / "stage", root / "dist"
            for folder in (root / "tests", stage, dist):
                folder.mkdir()
            for check in ("archive", "smoke"):
                (root / "tests" / f"{check}.sh").write_text("exit 0\n")
            name = "appstore.proxmox.pbs.4.2.15-2.x86_64"
            previous = name.replace("-2.", "-1.")
            outputs = {name + ext for ext in (".fpk", ".fpk.sha256", ".debug.zip", ".build-source.tar.gz")}
            stale = {item.replace(name, previous) for item in outputs}
            stale.update(name + suffix for suffix in (".fnos.fpk", ".fygo.fpk", ".fnos.fpk.sha256", ".fygo.fpk.sha256"))
            unrelated = {"other.fpk", name + ".notes", previous + ".fpk.bak"}
            for item in outputs:
                (stage / item).write_bytes(b"new")
            for item in stale | unrelated | outputs:
                (dist / item).write_bytes(b"old")

            command = ["bash", script, stage, name]
            conflict = dist / (name + ".fpk")
            conflict.unlink()
            conflict.mkdir()
            self.assertNotEqual(subprocess.run(command, cwd=root, capture_output=True).returncode, 0)
            self.assertFalse(list(conflict.iterdir()))
            for item in (stale | unrelated | outputs) - {conflict.name}:
                self.assertEqual((dist / item).read_bytes(), b"old")
            conflict.rmdir()
            subprocess.run(command, cwd=root, check=True)
            self.assertEqual({p.name for p in dist.iterdir()}, outputs | unrelated)
            for item in outputs | unrelated:
                self.assertEqual((dist / item).read_bytes(), b"new" if item in outputs else b"old")

    def test_failed_checks_keep_previous_package_set(self):
        script = Path(__file__).resolve().parents[1] / "scripts/verify-package.sh"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for folder in ("tests", "stage", "dist"):
                (root / folder).mkdir()
            names = ["test." + ext for ext in ("fpk", "fpk.sha256", "debug.zip", "build-source.tar.gz")]
            for name in names:
                (root / "stage" / name).write_bytes(b"new")
                (root / "dist" / name).write_bytes(b"old")
            for archive, smoke in ((1, 0), (0, 1), (1, 1), (0, 0)):
                with self.subTest(archive=archive, smoke=smoke):
                    for check, status in (("archive", archive), ("smoke", smoke)):
                        (root / "tests" / f"{check}.sh").write_text(f"exit {status}\n")
                    result = subprocess.run(["bash", script, root / "stage", "test"], cwd=root)
                    failed = archive or smoke
                    self.assertEqual(result.returncode, failed)
                    self.assertEqual({p.name for p in (root / "dist").iterdir()}, set(names))
                    for name in names:
                        self.assertEqual((root / "dist" / name).read_bytes(), b"old" if failed else b"new")
