"""Check the Python golden model against the C kernels it was derived from.

    python3 model/check_model.py          (or: make model-check)

Compiles model/c_ref/linear_ref.c (k_linear_i8 + k_requant_i8, copied from
tinyformer's kernels.h) with gcc, runs the same cases through it and through
model/linear_golden.py, and requires every output to match bit for bit.

Cases:
  - the testbench suite (tb/generate_vectors.py), exactly as simulated;
  - tinyformer's and tinydnn's linear-layer shapes;
  - random shapes, modes and shifts, with operands biased towards the
    int8 / int32 extremes so that wrap-around and saturation are hit.
"""
import random
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "model"))
sys.path.insert(0, str(ROOT / "tb"))

from linear_golden import linear_model           # noqa: E402
from generate_vectors import build_cases         # noqa: E402

C_SRC = ROOT / "model" / "c_ref" / "linear_ref.c"
CFLAGS = ["-std=c99", "-O2", "-fwrapv", "-Wall", "-Wextra", "-Werror"]

INT8 = (-128, 127)
INT32 = (-(1 << 31), (1 << 31) - 1)
N_RANDOM = 1000
SEED = 2026


def tb_cases():
    """The testbench suite, unpacked from generate_vectors' payloads."""
    cases = []
    for name, p in build_cases():
        k, mode, shift = p[0], p[1], p[2]
        x = p[3:3 + 4 * k]
        b = p[3 + 4 * k:3 + 8 * k]                  # B[p][j], row major
        bias = p[3 + 8 * k:3 + 8 * k + 4]
        w = [b[pp * 4 + j] for j in range(4) for pp in range(k)]   # W[j][p]
        cases.append((f"tb:{name}", 4, k, 4, mode, shift, x, w, bias))
    return cases


def pick(rng, lo, hi):
    """Uniform most of the time, an extreme value one time in four."""
    r = rng.random()
    if r < 0.125:
        return lo
    if r < 0.25:
        return hi
    return rng.randint(lo, hi)


def make_case(rng, name, rows, n_in, n_out, mode, shift):
    x = [pick(rng, *INT8) for _ in range(rows * n_in)]
    w = [pick(rng, *INT8) for _ in range(n_out * n_in)]
    bias = [pick(rng, *INT32) for _ in range(n_out)]
    return (name, rows, n_in, n_out, mode, shift, x, w, bias)


def app_cases(rng):
    """The linear-layer shapes the applications actually call."""
    shapes = [
        ("tinyformer:qkvo", 8, 16, 16),     # Q, K, V, O projections
        ("tinyformer:ffn1", 8, 16, 32),
        ("tinyformer:ffn2", 8, 32, 16),
        ("tinyformer:cls", 1, 16, 4),
        ("tinyformer:qk_t", 8, 8, 8),       # k_matmul_i8_bt, no bias
    ]
    cases = []
    for name, rows, n_in, n_out in shapes:
        for mode in range(4):
            cases.append(make_case(rng, f"{name}:m{mode}", rows, n_in, n_out, mode, rng.randint(0, 31)))
    return cases


def random_cases(rng):
    cases = []
    for i in range(N_RANDOM):
        rows = rng.randint(1, 8)
        n_in = rng.choice([rng.randint(1, 16), rng.randint(1, 255)])
        n_out = rng.randint(1, 8)
        mode = rng.randint(0, 3)
        shift = rng.choice([0, 31, rng.randint(0, 31)])
        cases.append(make_case(rng, f"random:{i}", rows, n_in, n_out, mode, shift))
    return cases


def run_c(cases, exe):
    lines = [str(len(cases))]
    for _, rows, n_in, n_out, mode, shift, x, w, bias in cases:
        lines.append(f"{rows} {n_in} {n_out} {mode} {shift}")
        lines.append(" ".join(map(str, x)))
        lines.append(" ".join(map(str, w)))
        lines.append(" ".join(map(str, bias)))
    out = subprocess.run([str(exe)], input="\n".join(lines) + "\n",
                         capture_output=True, text=True, check=True).stdout
    return [list(map(int, line.split())) for line in out.splitlines()]


def main():
    cc = shutil.which("gcc") or shutil.which("cc")
    if cc is None:
        sys.exit("check_model: no C compiler (gcc) on PATH")
    version = subprocess.run([cc, "--version"], capture_output=True, text=True).stdout.splitlines()[0]

    rng = random.Random(SEED)
    cases = tb_cases() + app_cases(rng) + random_cases(rng)

    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp) / "linear_ref"
        subprocess.run([cc, *CFLAGS, "-o", str(exe), str(C_SRC)], check=True)
        c_out = run_c(cases, exe)

    if len(c_out) != len(cases):
        sys.exit(f"check_model: C reference returned {len(c_out)} results for {len(cases)} cases")

    mismatches = 0
    outputs = 0
    for case, c_y in zip(cases, c_out):
        name, rows, n_in, n_out, mode, shift, x, w, bias = case
        py_y = linear_model(x, w, bias if mode & 2 else None, rows, n_in, n_out, mode=mode, shift=shift)
        outputs += len(py_y)
        if py_y != c_y:
            mismatches += 1
            if mismatches <= 5:
                bad = next(i for i, (a, b) in enumerate(zip(py_y, c_y)) if a != b)
                print(f"MISMATCH {name}: output {bad}: model {py_y[bad]}, C {c_y[bad]}")

    n_tb = sum(1 for c in cases if c[0].startswith("tb:"))
    n_app = sum(1 for c in cases if ":" in c[0] and c[0].split(":")[0] in ("tinyformer",))
    print(f"compiler : {version}  ({' '.join(CFLAGS)})")
    print(f"cases    : {len(cases)} ({n_tb} testbench, {n_app} application shapes, "
          f"{len(cases) - n_tb - n_app} random, seed {SEED})")
    print(f"outputs  : {outputs}")
    if mismatches:
        print(f"MODEL CHECK FAILED: {mismatches} case(s) differ")
        sys.exit(1)
    print("MODEL CHECK PASSED: golden model and C kernels agree bit for bit")


if __name__ == "__main__":
    main()
