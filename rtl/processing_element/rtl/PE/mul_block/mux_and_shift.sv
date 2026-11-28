
module mux_and_shift #(
    parameter int N = 8
)(
    input  logic [N-1:0]   A,
    input  logic [2:0]     sel,
    output logic [2*N-1:0] pp
);

always_comb begin
    logic [N:0] temp;

    // Sign extend from N to N+1 bits
    temp = $signed(A);

    // Select 0, A, or 2A
    if (sel[0] == 1'b0)
        temp = '0;
    else if (sel[1] == 1'b1)
        temp = temp << 1;

    // Conditional one's complement
    temp = temp ^ {(N+1){sel[2]}};

    // Invert the sign bit for Booth encoding
    temp[N] = ~temp[N];

    // Automatic zero extension to 2N bits
    pp = temp;
end

endmodule
