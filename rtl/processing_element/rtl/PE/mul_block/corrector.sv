// corrector : the Booth "+1" bits of one mul_block.
// bits N-1 .. 0 : neg_bits(i) at weight 2**(2i), the +1 that completes the
//                 two's complement of the negative partial products.
// bits 2N-1 .. N: zero. The sign-extension cancellation constant (0xAB of the
//                 VHDL no_sign_extend version) is not added per block any more:
//                 one shared constant (PE_CONST, see pe_const.svh) goes into block 0.
//                 This is like the VHDL "sign_extend" architecture.
module corrector #(parameter int N = 8) // equal to IN_W in common package
(
    input logic [N/2-1:0] neg_bits,
    output logic [2*N-1:0] correction_V
);

for(genvar i = 0; i <= N/2-1; i++ ) begin

assign correction_V[2*i] = neg_bits[i];
assign correction_V[2*i+1] = 1'b0;

end

assign correction_V[2*N-1:N] = '0;

endmodule
