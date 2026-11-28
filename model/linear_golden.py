"""
Functional golden model for the BASIL linear accelerator.

Y[r,j] = sum_n(X[r,n] * W[j,n]) + optional bias[j].

X, W and Y are flat row major lists. W has one row per output column.
X and W contain signed int8 values; bias contains signed int32 values.
Accumulation wraps to signed 32 bits.

mode matches CONFIG: bit 0 enables requantization, bit 1 enables bias.
Bit 2 (transpose output) is ignored; output is always row major.
If mode is None, bias is enabled when supplied and requantization is off.

Without requantization, Y contains int32 values and shift is ignored.
With requantization, values are shifted right arithmetically by 0..31
bits and saturated to [-128, 127]. Y contains unpacked signed int8 values.
Memory addresses and byte packing are handled outside this model.
"""

# Parameters
FW   = 32
PW   = 8
BYTE = 8

REQUANT_EN = 0x1
BIAS_EN    = 0x2


# Fixed width
def wrap(value, width, polarity="SIGNED"):
    if polarity == "SIGNED":
        minimum = -(1 << (width - 1))
    elif polarity == "UNSIGNED":
        minimum = 0
    else:
        raise ValueError("Invalid polarity")

    return ((value - minimum) % (1 << width)) + minimum


# Parameter validation
def check_param(value, name):
    if type(value) is not int or not (0 < value < (1 << PW)):
        raise ValueError(f"Invalid {name}: {value}")
    return value


# Vector validation and normalization
def check_vector(vector, name, length, width):
    if len(vector) != length:
        raise ValueError(f"Invalid {name} length: expected {length}, got {len(vector)}")

    result = []

    for i, value in enumerate(vector):
        if type(value) is not int:
            raise TypeError(f"{name}[{i}] is not an integer")

        wrapped = wrap(value, width)

        if wrapped != value:
            print(f"WARNING: {name}[{i}] = {value}, wrapped to {wrapped}")

        result.append(wrapped)

    return result


# Configuration validation
def check_config(mode, shift):
    if type(mode) is not int or not 0 <= mode <= 7:
        raise ValueError("mode must be a 3-bit CONFIG value")
    if type(shift) is not int or not 0 <= shift <= 255:
        raise ValueError("shift must be an 8-bit RQ_SHIFT value")
    if mode & REQUANT_EN and shift > 31:
        raise ValueError("requantization shift must be in 0..31")


# Optional requantization
def postprocess(value, mode, shift):
    check_config(mode, shift)
    value = wrap(value, FW)

    if mode & REQUANT_EN:
        value = value >> shift
        value = max(-128, min(127, value))

    return value


# Matrix multiplication
def linear_model(x, w, bias, rows, n_in, n_out, *, mode=None, shift=0):
    rows  = check_param(rows, "rows")
    n_in  = check_param(n_in, "n_in")
    n_out = check_param(n_out, "n_out")

    if mode is None:
        mode = BIAS_EN if bias is not None else 0
    check_config(mode, shift)

    x = check_vector(x, "x", rows * n_in, BYTE)
    w = check_vector(w, "w", n_out * n_in, BYTE)

    if mode & BIAS_EN:
        if bias is None:
            raise ValueError("Bias is enabled but no bias vector was supplied")
        bias = check_vector(bias, "bias", n_out, FW)

    y = [0] * (rows * n_out)

    for i in range(rows):
        for j in range(n_out):
            acc = bias[j] if mode & BIAS_EN else 0

            for p in range(n_in):
                product = x[i * n_in + p] * w[j * n_in + p]
                acc = wrap(acc + product, FW)

            y[i * n_out + j] = postprocess(acc, mode, shift)

    return y


def main():
    # Example
    rows  = 1
    n_in  = 4
    n_out = 4

    x = [1, -2, 3, -4]
    w = [1, 0, 0, 0,
         0, 1, 0, 0,
         0, 0, 1, 0,
         0, 0, 0, 1]
    bias = [999, 5002, -9003, 4]

    y = linear_model(x, w, bias, rows, n_in, n_out, mode=0x3, shift=5)
    assert y == [31, 127, -128, 0]
    print("Output:", y)


if __name__ == "__main__":
    main()
