#!/bin/bash
# Exercise the packaged C++ benchmark only. No UI, external input or network.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - "${SEVENZIP_ENGINE:-../7-Zip.app/Contents/MacOS/7zz}" <<'PY'
import os
import subprocess
import sys

engine = os.path.abspath(sys.argv[1])


def invoke(*opts, fail=False):
    run = subprocess.run([engine, "b", *opts], stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, text=True, timeout=120)
    assert (run.returncode != 0) == fail, (opts, run.returncode, run.stdout)
    return run.stdout.splitlines()


def records(lines, tag):
    prefix = "GUI " + tag + " "
    return [tuple(map(int, line[len(prefix):].split()))
            for line in lines if line.startswith(prefix)]


startup = invoke("-mgui=2")
threads, chosen = records(startup, "DEFAULT")[0]
dictionary, workers, memory, ram = records(startup, "INFO")[0]
assert workers == threads and (workers == 1 or workers % 2 == 0)
assert dictionary == chosen and 256 << 10 <= dictionary <= 32 << 20
assert ram >= memory > dictionary
assert not records(startup, "ENC") and not records(startup, "FREQ")

# Metadata-only queries must never allocate the selected dictionary.
sizes = [(2 + (n & 1)) << (n // 2) for n in range(34, 63)]
assert len(sizes) == 29 and sizes[-1] == 4 << 30
for size in sizes:
    lines = invoke("-mgui=2", "-mmt1", "-md%dk" % (size >> 10))
    actual, count, needed, capacity = records(lines, "INFO")[0]
    assert (actual, count, capacity) == (size, 1, ram) and needed > size
    assert not records(lines, "DEC") and not records(lines, "ENC")
for bad in ("-md0k", "-md4194305k", "-mmt0", "-mmt3", "-mmt99999", "-md23", "-mgui=3"):
    invoke("-mgui=2", bad, fail=True)

for mode, size, passes, workers in [(1, 384, 2, 2), (3, 1536, 1, 1)]:
    lines = invoke("-mgui=%d" % mode, "-md%dk" % size, "-mmt%d" % workers, str(passes))
    assert bool(records(lines, "FREQ")) == (mode == 1)
    assert records(lines, "INFO")[0][:2] == (size << 10, workers)
    for tag in ("ENC", "DEC"):
        results = records(lines, tag)
        finished = [r for r in results if r[1]]
        assert [r[0] for r in finished] == list(range(1, passes + 1)), results
        for n, final, unpacked, speed, usage, rpu, rating in finished:
            # The GUI encodes complete blocks of dictionary + 64 KiB. Checking
            # this invariant catches accidentally rounding down to powers of two.
            assert final == 1 and unpacked > 0 and unpacked % ((size + 64) << 10) == 0
            assert min(speed, usage, rpu, rating) > 0

plain = invoke("-md18", "-mds=18", "-mmt1", "1")
assert not any(x.startswith("GUI ") for x in plain)
assert any(x.startswith("Tot:") for x in plain)
print("PASS: 29 dictionary sizes, exact 384/1536 KiB blocks, per-pass data, frequency, validation and standard 7zz output")
PY
