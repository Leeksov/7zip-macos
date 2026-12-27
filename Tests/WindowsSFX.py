"""Run only the pinned upstream decompressor against our inert macOS test data."""
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile


def verify(condition, message):
    if not condition:
        raise RuntimeError(message)


def main():
    if sys.platform != "win32":
        raise RuntimeError("Run on a Windows runner")
    fixture = Path(sys.argv[1]).resolve()
    module = Path("Mac/SFX/7z.sfx").read_bytes()
    verify(hashlib.sha256(module).hexdigest() ==
           "73af2700392aa92bc9342ae63844dfeed157d8d68bd356326a9bddb5e9e312d7",
           "Unexpected 7-Zip Windows module")
    expected = bytes(((i // 19) ^ (i * 13)) & 255 for i in range(65536))
    with tempfile.TemporaryDirectory() as tmp:
        base = Path(tmp)
        for method in ("Copy", "LZMA", "LZMA2", "PPMd"):
            for mode in ("plain", "data", "headers"):
                name = method + "-" + mode
                archive = (fixture / (name + ".exe")).read_bytes()
                verify(archive[:len(module)] == module, "Unexpected launcher in " + name)
                verify(archive[len(module):].startswith(b"7z\xbc\xaf\x27\x1c"), "Bad payload")
                launcher = base / (name + ".exe")
                launcher.write_bytes(archive)
                out = base / (name + " result")
                args = [str(launcher), "-y", "-o" + str(out)]
                if mode != "plain":
                    args.append("-ptest-key 東京 42")
                subprocess.run(args, cwd=base, check=True, timeout=30)
                actual = out / "Source + 文档" / "Вложено" / "Пример 🐈.bin"
                verify(actual.read_bytes() == expected, "Bad content in " + name)
                verify((out / "Source + 文档" / "empty.txt").read_bytes() == b"", "Bad empty file")
                print("PASS Windows self-extraction:", name, flush=True)

        for mode in ("plain", "headers"):
            name = "parts-" + mode
            launcher = base / (name + ".exe")
            stub = (fixture / launcher.name).read_bytes()
            verify(stub == module, "Unexpected volume launcher")
            launcher.write_bytes(stub)
            parts = sorted(fixture.glob(name + ".7z.[0-9][0-9][0-9]"))
            verify(len(parts) >= 5, "Not enough volumes")
            for part in parts:
                (base / part.name).write_bytes(part.read_bytes())
            out = base / (name + " result")
            args = [str(launcher), "-y", "-o" + str(out)]
            if mode != "plain":
                args.append("-pkey42")
            subprocess.run(args, cwd=base, check=True, timeout=30)
            verify((out / "foo + Ж.txt").read_bytes() == bytes(i & 255 for i in range(115000)),
                   "Incorrect split output")
            print("PASS Windows multipart self-extraction:", name, len(parts), "parts", flush=True)


if __name__ == "__main__":
    main()
