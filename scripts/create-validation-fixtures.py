#!/usr/bin/env python3
"""Create disposable, independently authored files for native acceptance checks."""

from datetime import datetime, timezone
import argparse
import hashlib
import json
from pathlib import Path
import uuid


def benchmark_files():
    """Fixed-width local samples for the editor and structured-view budgets."""
    mib = 1 << 20

    def lines(size, prefix, width):
        # Include the newline in the fixed line width. One final short line is OK.
        line = prefix.ljust(width - 1, b" ") + b"\n"
        count, remainder = divmod(size, width)
        return line * count + line[:remainder]

    # 104,858 logical lines, normal source width, one short unterminated line.
    yield "ordinary-10m.py", lines(10 * mib, b"answer = 42  # Folivyn resource test", 100)
    yield "single-10m.txt", b"x" * (10 * mib)
    # 40,960 records and 163,840 fields. Includes quoted commas.
    yield "table-5m.csv", lines(5 * mib, b'00123,"north,west","say ""hello""",record', 128)
    # 16,384 objects, each occupying 64 bytes including its comma and padding.
    # One root, the objects and their three children fit under 100,000 nodes.
    member = b'{"id":12345,"flag":true,"label":"Folivyn"}'
    record = member.ljust(62) + b",\n"
    yield "tree-1m.json", b"[" + record * 16_383 + member.ljust(62) + b"]"
    yield "single-1m.json", b'["' + b"x" * (mib - 4) + b'"]'
    yield "log-100m.log", lines(100 * mib, b"00:00:00 INFO Folivyn bounded preview fixture", 100)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--benchmarks", action="store_true",
                        help="Include large files for resource and fallback checks")
    args = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    run = root / "build" / "validation-runs" / f"{stamp}-{uuid.uuid4().hex[:8]}"
    run.mkdir(parents=True, exist_ok=False)

    unicode_text = "中文输入测试 👩🏽‍💻 cafe\u0301\r\nsecond line\r\n"
    files = {
        "sample.py": b'# Folivyn acceptance fixture\nmessage = "hello"\nprint(message)\n',
        "sample.json": '{\n  "name": "Folivyn",\n  "count": 3,\n  "text": "中文 🦊"\n}\n'.encode(),
        "sample.csv": b'name,value\nalpha,00123\n"with,comma","two words"\n',
        "syntax.yaml": '---\nservice: &app\n  enabled: true\n  port: 8080  # local\n  name: "中文 🦊"\n  note: |\n    # displayed as text\ncopy: *app\n'.encode(),
        "syntax.toml": '[editor]\ntheme.name = "night #2"\nlines = 1234\nwrap = true  # local\n'.encode(),
        "syntax.sql": "SELECT '中文 🦊', COUNT(*) AS items\nFROM notes -- saved locally\nWHERE archived = false AND id > 27;\n".encode(),
        "syntax.md": "# Folivyn 🦊\n\n- Edit `local files` in [tabs](notes.md)\n> Source only\n\n~~~python\nprint('example')\n~~~\n".encode(),
        "syntax.html": '<!doctype html>\n<!-- local sample -->\n<main title="中文 🦊">\n  <p>Code &amp; text</p>\n</main>\n'.encode(),
        "syntax.xml": '<?xml version="1.0"?>\n<!-- local sample -->\n<notes version="2">\n  <name>中文 🦊</name>\n  <![CDATA[<example>]]>\n</notes>\n'.encode(),
        "syntax.css": b"/* local theme */\n.card {\n  color: #aa4422;\n  --gap: 1.25rem;\n  margin: var(--gap);\n}\n",
        "reload.txt": b"disk version one\n",
        "legacy-gbk.csv": "姓名,编号\r\n中文,00123\r\n".encode("gbk"),
        "legacy-gb18030.json": '{"name":"中文 🦊","count":123}\r\n'.encode("gb18030"),
        "unmarked-utf16.txt": unicode_text.encode("utf-16-le"),
        "double-bom.txt": b"\xef\xbb\xbf\xef\xbb\xbf" + unicode_text.encode(),
        "unicode.txt": unicode_text.encode(),
        "utf8-bom.txt": b"\xef\xbb\xbf" + unicode_text.encode(),
        "utf16-le.txt": b"\xff\xfe" + unicode_text.encode("utf-16-le"),
        "utf16-be.txt": b"\xfe\xff" + unicode_text.encode("utf-16-be"),
        "invalid-utf8.txt": b"\xc0\xaf",
        "too-large.txt": b"x" * (10 * 1024 * 1024 + 1),
        "many-lines.py": b"# line\n" * 20_001,
    }
    for size in (100 * 1024, 1024 * 1024, 10 * 1024 * 1024):
        line = b"message = 'Folivyn performance fixture'\n"
        files[f"source-{size}.py"] = (line * (size // len(line) + 1))[:size]

    manifest = {}

    def write_sample(name, contents):
        (run / name).write_bytes(contents)
        manifest[name] = {"bytes": len(contents), "sha256": hashlib.sha256(contents).hexdigest()}

    for name, contents in files.items():
        write_sample(name, contents)
    if args.benchmarks:
        for name, contents in benchmark_files():
            write_sample(name, contents)
    (run / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(run)


if __name__ == "__main__":
    main()
