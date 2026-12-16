import hashlib
import io
from pathlib import Path
import tarfile
import tempfile
import unittest

from scripts.build_fpk import build


class FpkBuildTest(unittest.TestCase):
    def test_reproducible_payload_and_modes(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work) / "stage"
            target = Path(work) / "test.fpk"
            for name in ("app/bin/test", "app/lib/ld-linux-x86-64.so.2", "app/run-pbs",
                         "app/ui/config", "cmd/main", "config/resource"):
                entry = root / name
                entry.parent.mkdir(parents=True, exist_ok=True)
                entry.write_bytes(b"test")
            results = []
            for _ in range(2):
                if results:
                    (root / "wizard").mkdir()
                (root / "manifest").write_bytes(b"version = 4.2.15-1\n")
                build(root, target)
                results.append(target.read_bytes())
            self.assertEqual(*results)
            with tarfile.open(target, "r:gz") as outer:
                self.assertEqual(outer.getmember("cmd/main").mode, 0o755)
                self.assertEqual(outer.getmember("config/resource").mode, 0o644)
                self.assertFalse(any(n.startswith(("META-INF", "app/")) for n in outer.getnames()))
                payload = outer.extractfile("app.tgz").read()
                digest = outer.extractfile("manifest").read().split(b"=")[-1].strip()
                self.assertEqual(digest, hashlib.md5(payload).hexdigest().encode())
            with tarfile.open(fileobj=io.BytesIO(payload), mode="r:gz") as inner:
                for name in ("run-pbs", "bin/test", "lib/ld-linux-x86-64.so.2"):
                    self.assertEqual(inner.getmember(name).mode, 0o755)
                self.assertEqual(inner.getmember("ui/config").mode, 0o644)
