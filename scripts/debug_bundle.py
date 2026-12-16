"""Bundle detached Rust symbols and browser source maps for PBS."""
import argparse
import json
from pathlib import Path
import re
import shutil
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED


def vlq(value):
    alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    number = (abs(value) << 1) | (value < 0)
    result = ""
    while number >= 32:
        result += alphabet[32 | (number & 31)]
        number >>= 5
    return result + alphabet[number]


def gui_sources(www):
    # Cached builds have the patched sources but no make executable.
    makefile = (www / "Makefile").read_text().replace("\\\n", " ")
    variables = dict(re.findall(r"^(JSSRC|TAPE_UI_FILES)\s*=(.*)$", makefile, re.M))
    files = variables["JSSRC"].replace("${TAPE_UI_FILES}", variables["TAPE_UI_FILES"])
    return ["OnlineHelpInfo.js", *files.split()]


def mapping(www, bundle, files):
    contents = [(www / name).read_bytes() for name in files]
    if b"".join(contents) != bundle.read_bytes():
        raise ValueError(f"Source order or content differs from {bundle.name}")
    lines = []
    previous_file = previous_line = previous_column = 0
    for index, data in enumerate(contents):
        if not data.endswith(b"\n"):
            raise ValueError(f"Expected a final newline in {files[index]}")
        for line, text in enumerate(data.decode().split("\n")[:-1]):
            # The bundle is a byte-for-byte concatenation. Columns count UTF-16 units.
            width = len(text.encode("utf-16-le")) // 2
            first = "A" + vlq(index - previous_file) + vlq(line - previous_line) + vlq(-previous_column)
            lines.append(first + ",CAAC" * width)
            previous_file, previous_line, previous_column = index, line, width
    return json.dumps({
        "version": 3, "file": bundle.name, "sources": ["www/" + f for f in files],
        "sourcesContent": [data.decode() for data in contents],
        "names": [], "mappings": ";".join(lines),
    }, ensure_ascii=False, separators=(",", ":")).encode()


def export(www, share, rust, output):
    js = share / "javascript/proxmox-backup/js"
    with ZipFile(output, "w") as archive:
        for name, files in (("proxmox-backup-gui.js", gui_sources(www)), ("package.js", ["package/package.js"])):
            archive.writestr(ZipInfo("frontend/" + name + ".map"), mapping(www, js / name, files), ZIP_DEFLATED, 9)
        for path in sorted(share.rglob("*.css.map")):
            archive.writestr(ZipInfo("frontend/" + path.relative_to(share).as_posix()), path.read_bytes(), ZIP_DEFLATED, 9)
            path.unlink()
        for program in ("api", "proxy", "manager"):
            path = rust / f"proxmox-backup-{program}.debug"
            info = ZipInfo("rust/" + path.name)
            info.compress_type = ZIP_DEFLATED
            with path.open("rb") as source, archive.open(info, "w") as target:
                shutil.copyfileobj(source, target, 1024 * 1024)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("www", "share", "rust", "output"):
        parser.add_argument(arg, type=Path)
    args = parser.parse_args()
    export(args.www, args.share, args.rust, args.output)
