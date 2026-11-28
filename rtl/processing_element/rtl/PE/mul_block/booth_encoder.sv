module booth_encoder (
    input logic [2:0] b_in,
    output logic [2:0] sel 
);

always_comb begin

case(b_in)
    3'b000, 3'b111 : sel = 3'b000; // 0
    3'b001, 3'b010 : sel = 3'b001; // +A
    //3'b010 : sel = 3'b001; // +A
    3'b011 : sel = 3'b011; // +2A
    3'b100 : sel = 3'b111; // -2A
    3'b101 : sel = 3'b101; // -A
    3'b110 : sel = 3'b101; // -A
    //3'b111 : sel = 3'b000; // 0
    default : sel = 3'b000;
endcase

end


endmodule