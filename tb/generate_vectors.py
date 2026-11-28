"""Run before simulation: python3 generate_vectors.py"""
import random
from pathlib import Path

from linear_golden import linear_model

ROWS = 4
COLS = 4
MAX_K = 252

INT8_MIN = -128
INT8_MAX = 127
INT32_MIN = -2147483648
INT32_MAX = 2147483647


def flatten(matrix):
    flat = []
    for row in matrix:
        for value in row:
            flat.append(value)
    return flat


def transpose_b(b, k):
    w = []
    for j in range(COLS):
        for p in range(k):
            w.append(b[p][j])
    return w


def check_shapes(a, b):
    k = len(a[0])

    assert 0 < k <= MAX_K
    assert k % 4 == 0

    assert len(a) == ROWS
    for row in a:
        assert len(row) == k

    assert len(b) == k
    for row in b:
        assert len(row) == COLS

    return k


def make_case(name, a, b, bias, mode, shift=0):
    k = check_shapes(a, b)

    x = flatten(a)
    w = transpose_b(b, k)
    expected = linear_model(x, w, bias, 4, k, 4, mode=mode, shift=shift)

    payload = [k, mode, shift]
    payload += x
    payload += flatten(b)
    payload += bias
    payload += expected

    return (name, payload)


def make_zero_matrix():
    matrix = []
    for _ in range(ROWS):
        matrix.append([0] * COLS)
    return matrix


def make_identity_matrix():
    matrix = []
    for i in range(ROWS):
        row = []
        for j in range(COLS):
            if i == j:
                row.append(1)
            else:
                row.append(0)
        matrix.append(row)
    return matrix


def make_asymmetric_a(k):
    matrix = []
    for i in range(ROWS):
        row = []
        for p in range(k):
            row.append(((i * 17 + p * 7) % 29) - 14)
        matrix.append(row)
    return matrix


def make_asymmetric_b(k):
    matrix = []
    for p in range(k):
        row = []
        for j in range(COLS):
            row.append(((p * 11 + j * 5) % 31) - 15)
        matrix.append(row)
    return matrix


def build_cases():
    cases = []

    zero = make_zero_matrix()
    identity = make_identity_matrix()

    cases.append(make_case("zero_bias_disabled", zero, identity, [99, -77, 1234, -999], 0, 255))
    cases.append(make_case("bias_only", zero, identity, [17, -29, 123456, -654321], 2))

    asym_a = make_asymmetric_a(8)
    asym_b = make_asymmetric_b(8)
    for mode in range(4):
        cases.append(make_case(f"asymmetric_mode_{mode}", asym_a, asym_b, [37, -65, 129, -257], mode, 3))

    extremes = [
        [INT8_MIN, INT8_MAX, INT8_MIN, INT8_MAX],
        [INT8_MAX, INT8_MIN, INT8_MAX, INT8_MIN],
        [INT8_MIN] * 4,
        [INT8_MAX] * 4,
    ]
    cases.append(make_case("int8_extremes", extremes, extremes, [0] * 4, 0))

    wrap_a = [[1, -1, 1, -1]] * 4
    wrap_bias = [INT32_MAX, INT32_MIN, INT32_MAX, INT32_MIN]
    cases.append(make_case("bias_int32_wrap", wrap_a, identity, wrap_bias, 2))

    cases.append(make_case("saturation_shift_0", zero, identity, [-129, -128, 127, 128], 3))
    cases.append(make_case("negative_arithmetic_shift", zero, identity, [-3, -1, 3, 1], 3, 1))
    cases.append(make_case("saturation_after_shift", zero, identity, [-1032, -1024, 1016, 1024], 3, 3))
    cases.append(make_case("shift_31", zero, identity, [INT32_MIN, INT32_MAX, -1, 0], 3, 31))

    # Random full-range operands at larger K, up to MAX_K: exercise the K
    # counter, the whole bank address range and int32 wrap-around. Fixed seed,
    # so the vector file is reproducible.
    rng = random.Random(1234)
    for k, mode, shift in [(64, 0, 0), (64, 3, 9), (252, 2, 0), (252, 3, 13), (252, 1, 31)]:
        ra = [[rng.randint(INT8_MIN, INT8_MAX) for _ in range(k)] for _ in range(ROWS)]
        rb = [[rng.randint(INT8_MIN, INT8_MAX) for _ in range(COLS)] for _ in range(k)]
        rbias = [rng.randint(INT32_MIN, INT32_MAX) for _ in range(COLS)]
        cases.append(make_case(f"random_k{k}_mode{mode}", ra, rb, rbias, mode, shift))

    return cases


def write_vectors(path, cases):
    words = [len(cases)]
    for _, values in cases:
        for value in values:
            words.append(value)

    lines = []
    for word in words:
        lines.append(f"{word & 0xFFFFFFFF:08x}\n")

    path.write_text("".join(lines))


def write_case_names(path, cases):
    lines = []
    for index, (name, _) in enumerate(cases):
        lines.append(f"{index}: {name}\n")

    path.write_text("".join(lines))


def main():
    cases = build_cases()

    root = Path(__file__).resolve().parent
    vectors_path = root / "vectors.hex"
    cases_path = root / "cases.txt"

    write_vectors(vectors_path, cases)
    write_case_names(cases_path, cases)

    print(f"Generated {len(cases)} cases in {vectors_path}")


if __name__ == "__main__":
    main()