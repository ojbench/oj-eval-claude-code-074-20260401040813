// RV32C Compressed Instruction Decoder
// Expands 16-bit compressed instructions to 32-bit equivalents

module rvc_decoder(
    input wire [15:0] inst_in,
    output reg [31:0] inst_out,
    output reg is_compressed
);

wire [1:0] opcode = inst_in[1:0];
wire [2:0] funct3 = inst_in[15:13];

always @(*) begin
    is_compressed = (opcode != 2'b11);

    if (!is_compressed) begin
        // Not a compressed instruction
        inst_out = {16'h0, inst_in};
    end else begin
        case (opcode)
            2'b00: begin // Quadrant 0
                case (funct3)
                    3'b000: begin // C.ADDI4SPN
                        // addi rd', x2, nzuimm
                        inst_out = {2'b00, inst_in[10:7], inst_in[12:11], inst_in[5], inst_in[6], 2'b00, 5'h02, 3'b000, 2'b01, inst_in[4:2], 7'b0010011};
                    end
                    3'b010: begin // C.LW
                        // lw rd', offset(rs1')
                        inst_out = {5'b00000, inst_in[5], inst_in[12:10], inst_in[6], 2'b00, 2'b01, inst_in[9:7], 3'b010, 2'b01, inst_in[4:2], 7'b0000011};
                    end
                    3'b110: begin // C.SW
                        // sw rs2', offset(rs1')
                        inst_out = {5'b00000, inst_in[5], inst_in[12], 2'b01, inst_in[4:2], 2'b01, inst_in[9:7], 3'b010, inst_in[11:10], inst_in[6], 2'b00, 7'b0100011};
                    end
                    default: inst_out = 32'h00000013; // NOP
                endcase
            end

            2'b01: begin // Quadrant 1
                case (funct3)
                    3'b000: begin // C.ADDI or C.NOP
                        // addi rd, rd, nzimm
                        inst_out = {{6{inst_in[12]}}, inst_in[12], inst_in[6:2], inst_in[11:7], 3'b000, inst_in[11:7], 7'b0010011};
                    end
                    3'b001: begin // C.JAL (RV32 only)
                        // jal x1, offset
                        inst_out = {inst_in[12], inst_in[8], inst_in[10:9], inst_in[6], inst_in[7], inst_in[2], inst_in[11], inst_in[5:3], {9{inst_in[12]}}, 4'b0001, 7'b1101111};
                    end
                    3'b010: begin // C.LI
                        // addi rd, x0, imm
                        inst_out = {{6{inst_in[12]}}, inst_in[12], inst_in[6:2], 5'b00000, 3'b000, inst_in[11:7], 7'b0010011};
                    end
                    3'b011: begin // C.ADDI16SP or C.LUI
                        if (inst_in[11:7] == 5'h02) begin // C.ADDI16SP
                            // addi x2, x2, nzimm
                            inst_out = {{3{inst_in[12]}}, inst_in[4:3], inst_in[5], inst_in[2], inst_in[6], 4'b0000, 5'h02, 3'b000, 5'h02, 7'b0010011};
                        end else begin // C.LUI
                            // lui rd, nzimm
                            inst_out = {{15{inst_in[12]}}, inst_in[6:2], inst_in[11:7], 7'b0110111};
                        end
                    end
                    3'b100: begin // Arithmetic/logical
                        case (inst_in[11:10])
                            2'b00: begin // C.SRLI
                                inst_out = {7'b0000000, inst_in[6:2], 2'b01, inst_in[9:7], 3'b101, 2'b01, inst_in[9:7], 7'b0010011};
                            end
                            2'b01: begin // C.SRAI
                                inst_out = {7'b0100000, inst_in[6:2], 2'b01, inst_in[9:7], 3'b101, 2'b01, inst_in[9:7], 7'b0010011};
                            end
                            2'b10: begin // C.ANDI
                                inst_out = {{6{inst_in[12]}}, inst_in[12], inst_in[6:2], 2'b01, inst_in[9:7], 3'b111, 2'b01, inst_in[9:7], 7'b0010011};
                            end
                            2'b11: begin
                                case ({inst_in[12], inst_in[6:5]})
                                    3'b000: begin // C.SUB
                                        inst_out = {7'b0100000, 2'b01, inst_in[4:2], 2'b01, inst_in[9:7], 3'b000, 2'b01, inst_in[9:7], 7'b0110011};
                                    end
                                    3'b001: begin // C.XOR
                                        inst_out = {7'b0000000, 2'b01, inst_in[4:2], 2'b01, inst_in[9:7], 3'b100, 2'b01, inst_in[9:7], 7'b0110011};
                                    end
                                    3'b010: begin // C.OR
                                        inst_out = {7'b0000000, 2'b01, inst_in[4:2], 2'b01, inst_in[9:7], 3'b110, 2'b01, inst_in[9:7], 7'b0110011};
                                    end
                                    3'b011: begin // C.AND
                                        inst_out = {7'b0000000, 2'b01, inst_in[4:2], 2'b01, inst_in[9:7], 3'b111, 2'b01, inst_in[9:7], 7'b0110011};
                                    end
                                    default: inst_out = 32'h00000013; // NOP
                                endcase
                            end
                        endcase
                    end
                    3'b101: begin // C.J
                        // jal x0, offset
                        inst_out = {inst_in[12], inst_in[8], inst_in[10:9], inst_in[6], inst_in[7], inst_in[2], inst_in[11], inst_in[5:3], {9{inst_in[12]}}, 4'b0000, 7'b1101111};
                    end
                    3'b110: begin // C.BEQZ
                        // beq rs1', x0, offset
                        inst_out = {{4{inst_in[12]}}, inst_in[6:5], inst_in[2], 5'b00000, 2'b01, inst_in[9:7], 3'b000, inst_in[11:10], inst_in[4:3], inst_in[12], 7'b1100011};
                    end
                    3'b111: begin // C.BNEZ
                        // bne rs1', x0, offset
                        inst_out = {{4{inst_in[12]}}, inst_in[6:5], inst_in[2], 5'b00000, 2'b01, inst_in[9:7], 3'b001, inst_in[11:10], inst_in[4:3], inst_in[12], 7'b1100011};
                    end
                    default: inst_out = 32'h00000013; // NOP
                endcase
            end

            2'b10: begin // Quadrant 2
                case (funct3)
                    3'b000: begin // C.SLLI
                        inst_out = {7'b0000000, inst_in[6:2], inst_in[11:7], 3'b001, inst_in[11:7], 7'b0010011};
                    end
                    3'b010: begin // C.LWSP
                        // lw rd, offset(x2)
                        inst_out = {4'b0000, inst_in[3:2], inst_in[12], inst_in[6:4], 2'b00, 5'h02, 3'b010, inst_in[11:7], 7'b0000011};
                    end
                    3'b100: begin
                        if (inst_in[12] == 0) begin
                            if (inst_in[6:2] == 5'h00) begin // C.JR
                                // jalr x0, 0(rs1)
                                inst_out = {12'h000, inst_in[11:7], 3'b000, 5'h00, 7'b1100111};
                            end else begin // C.MV
                                // add rd, x0, rs2
                                inst_out = {7'b0000000, inst_in[6:2], 5'h00, 3'b000, inst_in[11:7], 7'b0110011};
                            end
                        end else begin
                            if (inst_in[11:7] == 5'h00 && inst_in[6:2] == 5'h00) begin // C.EBREAK
                                inst_out = 32'h00100073;
                            end else if (inst_in[6:2] == 5'h00) begin // C.JALR
                                // jalr x1, 0(rs1)
                                inst_out = {12'h000, inst_in[11:7], 3'b000, 5'h01, 7'b1100111};
                            end else begin // C.ADD
                                // add rd, rd, rs2
                                inst_out = {7'b0000000, inst_in[6:2], inst_in[11:7], 3'b000, inst_in[11:7], 7'b0110011};
                            end
                        end
                    end
                    3'b110: begin // C.SWSP
                        // sw rs2, offset(x2)
                        inst_out = {4'b0000, inst_in[8:7], inst_in[12], inst_in[6:2], 5'h02, 3'b010, inst_in[11:9], 2'b00, 7'b0100011};
                    end
                    default: inst_out = 32'h00000013; // NOP
                endcase
            end

            default: inst_out = 32'h00000013; // NOP
        endcase
    end
end

endmodule
