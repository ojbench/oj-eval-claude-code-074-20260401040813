// RISC-V CPU with RV32IC support
// Simplified state machine design

module cpu(
    input wire clk_in,
    input wire rst_in,
    input wire rdy_in,

    input wire [7:0] mem_din,
    output reg [7:0] mem_dout,
    output reg [31:0] mem_a,
    output reg mem_wr,

    input wire io_buffer_full,
    output wire [31:0] dbgreg_dout
);

// Register file
reg [31:0] regs [0:31];
reg [31:0] pc;

// State machine
localparam S_INIT = 4'd0;
localparam S_IF1 = 4'd1;    // Fetch byte 0
localparam S_IF2 = 4'd2;    // Fetch byte 1, check if compressed
localparam S_IF3 = 4'd3;    // Fetch byte 2 (if 32-bit)
localparam S_IF4 = 4'd4;    // Fetch byte 3 (if 32-bit)
localparam S_ID = 4'd5;     // Decode
localparam S_EX = 4'd6;     // Execute
localparam S_MEM1 = 4'd7;   // Memory access
localparam S_MEM2 = 4'd8;   // Memory continue
localparam S_MEM3 = 4'd9;   // Memory continue
localparam S_MEM4 = 4'd10;  // Memory continue

reg [3:0] state, next_state;
reg [31:0] inst;
reg [31:0] inst_temp;
reg is_compressed;

// Decoded fields
reg [6:0] opcode;
reg [4:0] rd, rs1, rs2;
reg [2:0] funct3;
reg [6:0] funct7;
reg [31:0] imm;
reg [31:0] rs1_val, rs2_val;

// Execution
reg [31:0] alu_result;
reg [31:0] mem_addr;
reg [31:0] mem_wdata;
reg [31:0] mem_rdata;
reg [1:0] mem_cnt;
reg do_write;
reg do_branch;
reg [31:0] branch_target;

integer i;

initial begin
    state = S_INIT;
    pc = 0;
    mem_wr = 0;
    for (i = 0; i < 32; i = i + 1)
        regs[i] = 0;
end

// Main state machine
always @(posedge clk_in) begin
    if (rst_in) begin
        state <= S_INIT;
        pc <= 0;
        mem_wr <= 0;
        for (i = 0; i < 32; i = i + 1)
            regs[i] <= 0;
    end else if (rdy_in) begin
        state <= next_state;

        case (state)
            S_INIT: begin
                mem_a <= pc;
                mem_wr <= 0;
            end

            S_IF1: begin
                inst_temp[7:0] <= mem_din;
                mem_a <= pc + 1;
            end

            S_IF2: begin
                inst_temp[15:8] <= mem_din;
                // Check if compressed
                if (inst_temp[1:0] != 2'b11) begin
                    // Compressed - expand
                    is_compressed <= 1;
                    inst <= expand_c_inst({mem_din, inst_temp[7:0]});
                end else begin
                    is_compressed <= 0;
                    mem_a <= pc + 2;
                end
            end

            S_IF3: begin
                inst_temp[23:16] <= mem_din;
                mem_a <= pc + 3;
            end

            S_IF4: begin
                inst_temp[31:24] <= mem_din;
                inst <= {mem_din, inst_temp[23:0]};
            end

            S_ID: begin
                // Decode
                opcode <= inst[6:0];
                rd <= inst[11:7];
                funct3 <= inst[14:12];
                rs1 <= inst[19:15];
                rs2 <= inst[24:20];
                funct7 <= inst[31:25];
                rs1_val <= regs[inst[19:15]];
                rs2_val <= regs[inst[24:20]];

                // Decode immediate
                case (inst[6:0])
                    7'b0110111, 7'b0010111: // U-type
                        imm <= {inst[31:12], 12'h0};
                    7'b1101111: // J-type
                        imm <= {{12{inst[31]}}, inst[19:12], inst[20], inst[30:21], 1'b0};
                    7'b1100111, 7'b0000011, 7'b0010011: // I-type
                        imm <= {{20{inst[31]}}, inst[31:20]};
                    7'b1100011: // B-type
                        imm <= {{20{inst[31]}}, inst[7], inst[30:25], inst[11:8], 1'b0};
                    7'b0100011: // S-type
                        imm <= {{20{inst[31]}}, inst[31:25], inst[11:7]};
                    default:
                        imm <= 0;
                endcase
            end

            S_EX: begin
                do_write <= 0;
                do_branch <= 0;

                case (opcode)
                    7'b0110111: begin // LUI
                        alu_result <= imm;
                        do_write <= 1;
                    end

                    7'b0010111: begin // AUIPC
                        alu_result <= pc + imm;
                        do_write <= 1;
                    end

                    7'b1101111: begin // JAL
                        alu_result <= (is_compressed ? pc + 2 : pc + 4);
                        do_write <= 1;
                        do_branch <= 1;
                        branch_target <= pc + imm;
                    end

                    7'b1100111: begin // JALR
                        alu_result <= (is_compressed ? pc + 2 : pc + 4);
                        do_write <= 1;
                        do_branch <= 1;
                        branch_target <= (rs1_val + imm) & ~1;
                    end

                    7'b1100011: begin // Branch
                        case (funct3)
                            3'b000: if (rs1_val == rs2_val) do_branch <= 1; // BEQ
                            3'b001: if (rs1_val != rs2_val) do_branch <= 1; // BNE
                            3'b100: if ($signed(rs1_val) < $signed(rs2_val)) do_branch <= 1; // BLT
                            3'b101: if ($signed(rs1_val) >= $signed(rs2_val)) do_branch <= 1; // BGE
                            3'b110: if (rs1_val < rs2_val) do_branch <= 1; // BLTU
                            3'b111: if (rs1_val >= rs2_val) do_branch <= 1; // BGEU
                        endcase
                        if (do_branch)
                            branch_target <= pc + imm;
                    end

                    7'b0000011: begin // Load
                        mem_addr <= rs1_val + imm;
                        do_write <= 1;
                        mem_cnt <= 0;
                    end

                    7'b0100011: begin // Store
                        mem_addr <= rs1_val + imm;
                        mem_wdata <= rs2_val;
                        mem_cnt <= 0;
                    end

                    7'b0010011: begin // I-type ALU
                        case (funct3)
                            3'b000: alu_result <= rs1_val + imm; // ADDI
                            3'b010: alu_result <= ($signed(rs1_val) < $signed(imm)) ? 1 : 0; // SLTI
                            3'b011: alu_result <= (rs1_val < imm) ? 1 : 0; // SLTIU
                            3'b100: alu_result <= rs1_val ^ imm; // XORI
                            3'b110: alu_result <= rs1_val | imm; // ORI
                            3'b111: alu_result <= rs1_val & imm; // ANDI
                            3'b001: alu_result <= rs1_val << imm[4:0]; // SLLI
                            3'b101: alu_result <= (funct7[5]) ? ($signed(rs1_val) >>> imm[4:0]) : (rs1_val >> imm[4:0]); // SRLI/SRAI
                        endcase
                        do_write <= 1;
                    end

                    7'b0110011: begin // R-type ALU
                        case (funct3)
                            3'b000: alu_result <= (funct7[5]) ? (rs1_val - rs2_val) : (rs1_val + rs2_val); // ADD/SUB
                            3'b001: alu_result <= rs1_val << rs2_val[4:0]; // SLL
                            3'b010: alu_result <= ($signed(rs1_val) < $signed(rs2_val)) ? 1 : 0; // SLT
                            3'b011: alu_result <= (rs1_val < rs2_val) ? 1 : 0; // SLTU
                            3'b100: alu_result <= rs1_val ^ rs2_val; // XOR
                            3'b101: alu_result <= (funct7[5]) ? ($signed(rs1_val) >>> rs2_val[4:0]) : (rs1_val >> rs2_val[4:0]); // SRL/SRA
                            3'b110: alu_result <= rs1_val | rs2_val; // OR
                            3'b111: alu_result <= rs1_val & rs2_val; // AND
                        endcase
                        do_write <= 1;
                    end
                endcase

                // Write result for non-memory instructions
                if (do_write && opcode != 7'b0000011 && rd != 0) begin
                    regs[rd] <= alu_result;
                end

                // Handle branches
                if (do_branch) begin
                    pc <= branch_target;
                end else if (opcode != 7'b0000011 && opcode != 7'b0100011) begin
                    pc <= is_compressed ? pc + 2 : pc + 4;
                end
            end

            S_MEM1: begin
                if (opcode == 7'b0000011) begin // Load
                    mem_a <= mem_addr + mem_cnt;
                    mem_wr <= 0;
                end else if (opcode == 7'b0100011) begin // Store
                    if (mem_addr == 32'h30000 && io_buffer_full) begin
                        // Wait for UART
                    end else begin
                        mem_a <= mem_addr + mem_cnt;
                        mem_dout <= mem_wdata[7:0];
                        mem_wr <= 1;
                    end
                end
            end

            S_MEM2: begin
                if (opcode == 7'b0000011) begin // Load
                    case (funct3[1:0])
                        2'b00: begin // LB/LBU
                            mem_rdata <= funct3[2] ? {24'h0, mem_din} : {{24{mem_din[7]}}, mem_din};
                        end
                        2'b01: begin // LH/LHU - byte 0
                            mem_rdata[7:0] <= mem_din;
                            mem_a <= mem_addr + 1;
                            mem_cnt <= mem_cnt + 1;
                        end
                        2'b10: begin // LW - byte 0
                            mem_rdata[7:0] <= mem_din;
                            mem_a <= mem_addr + 1;
                            mem_cnt <= mem_cnt + 1;
                        end
                    endcase
                end else if (opcode == 7'b0100011) begin // Store
                    case (funct3[1:0])
                        2'b00: begin // SB
                            mem_wr <= 0;
                        end
                        2'b01: begin // SH - byte 1
                            mem_a <= mem_addr + 1;
                            mem_dout <= mem_wdata[15:8];
                            mem_wr <= 1;
                            mem_cnt <= mem_cnt + 1;
                        end
                        2'b10: begin // SW - byte 1
                            mem_a <= mem_addr + 1;
                            mem_dout <= mem_wdata[15:8];
                            mem_wr <= 1;
                            mem_cnt <= mem_cnt + 1;
                        end
                    endcase
                end
            end

            S_MEM3: begin
                if (opcode == 7'b0000011) begin // Load
                    case (funct3[1:0])
                        2'b01: begin // LH/LHU - byte 1
                            mem_rdata[15:8] <= mem_din;
                            if (funct3[2])
                                mem_rdata[31:16] <= 0;
                            else
                                mem_rdata[31:16] <= {16{mem_din[7]}};
                        end
                        2'b10: begin // LW - byte 1
                            mem_rdata[15:8] <= mem_din;
                            mem_a <= mem_addr + 2;
                            mem_cnt <= mem_cnt + 1;
                        end
                    endcase
                end else if (opcode == 7'b0100011) begin // Store
                    case (funct3[1:0])
                        2'b01: begin // SH - done
                            mem_wr <= 0;
                        end
                        2'b10: begin // SW - byte 2
                            mem_a <= mem_addr + 2;
                            mem_dout <= mem_wdata[23:16];
                            mem_wr <= 1;
                            mem_cnt <= mem_cnt + 1;
                        end
                    endcase
                end
            end

            S_MEM4: begin
                if (opcode == 7'b0000011) begin // Load LW
                    if (funct3[1:0] == 2'b10) begin
                        mem_rdata[23:16] <= mem_din;
                        mem_a <= mem_addr + 3;
                    end
                end else if (opcode == 7'b0100011) begin // Store SW
                    if (funct3[1:0] == 2'b10) begin
                        mem_a <= mem_addr + 3;
                        mem_dout <= mem_wdata[31:24];
                        mem_wr <= 1;
                    end
                end
            end
        endcase

        // Write load result
        if (state == S_MEM2 && opcode == 7'b0000011 && funct3[1:0] == 2'b00 && rd != 0) begin
            regs[rd] <= mem_rdata;
        end
        if (state == S_MEM3 && opcode == 7'b0000011 && funct3[1:0] == 2'b01 && rd != 0) begin
            regs[rd] <= mem_rdata;
        end
        if ((state == S_MEM4 && next_state == S_INIT) && opcode == 7'b0000011 && funct3[1:0] == 2'b10 && rd != 0) begin
            regs[rd] <= {mem_din, mem_rdata[23:0]};
        end

        // Update PC after memory ops
        if ((state == S_MEM2 || state == S_MEM3 || state == S_MEM4) && next_state == S_INIT) begin
            if (opcode == 7'b0100011)
                mem_wr <= 0;
            pc <= is_compressed ? pc + 2 : pc + 4;
        end
    end
end

// Next state logic
always @(*) begin
    case (state)
        S_INIT: next_state = S_IF1;
        S_IF1: next_state = S_IF2;
        S_IF2: next_state = is_compressed ? S_ID : S_IF3;
        S_IF3: next_state = S_IF4;
        S_IF4: next_state = S_ID;
        S_ID: next_state = S_EX;
        S_EX: begin
            if (opcode == 7'b0000011 || opcode == 7'b0100011)
                next_state = S_MEM1;
            else
                next_state = S_INIT;
        end
        S_MEM1: next_state = S_MEM2;
        S_MEM2: begin
            if ((opcode == 7'b0000011 && (funct3[1:0] == 2'b01 || funct3[1:0] == 2'b10)) ||
                (opcode == 7'b0100011 && (funct3[1:0] == 2'b01 || funct3[1:0] == 2'b10)))
                next_state = S_MEM3;
            else
                next_state = S_INIT;
        end
        S_MEM3: begin
            if ((opcode == 7'b0000011 && funct3[1:0] == 2'b10) ||
                (opcode == 7'b0100011 && funct3[1:0] == 2'b10))
                next_state = S_MEM4;
            else
                next_state = S_INIT;
        end
        S_MEM4: next_state = S_INIT;
        default: next_state = S_INIT;
    endcase
end

// Function to expand compressed instructions
function [31:0] expand_c_inst;
    input [15:0] c_inst;
    reg [1:0] c_op;
    reg [2:0] c_funct3;
    begin
        c_op = c_inst[1:0];
        c_funct3 = c_inst[15:13];
        expand_c_inst = 32'h00000013; // NOP default

        case (c_op)
            2'b00: begin // Quadrant 0
                case (c_funct3)
                    3'b000: // C.ADDI4SPN
                        if (c_inst[12:5] != 0)
                            expand_c_inst = {2'b00, c_inst[10:7], c_inst[12:11], c_inst[5], c_inst[6], 2'b00, 5'h02, 3'b000, 2'b01, c_inst[4:2], 7'b0010011};
                    3'b010: // C.LW
                        expand_c_inst = {5'b00000, c_inst[5], c_inst[12:10], c_inst[6], 2'b00, 2'b01, c_inst[9:7], 3'b010, 2'b01, c_inst[4:2], 7'b0000011};
                    3'b110: // C.SW
                        expand_c_inst = {5'b00000, c_inst[5], c_inst[12], 2'b01, c_inst[4:2], 2'b01, c_inst[9:7], 3'b010, c_inst[11:10], c_inst[6], 2'b00, 7'b0100011};
                endcase
            end

            2'b01: begin // Quadrant 1
                case (c_funct3)
                    3'b000: // C.ADDI
                        expand_c_inst = {{6{c_inst[12]}}, c_inst[12], c_inst[6:2], c_inst[11:7], 3'b000, c_inst[11:7], 7'b0010011};
                    3'b001: // C.JAL
                        expand_c_inst = {c_inst[12], c_inst[8], c_inst[10:9], c_inst[6], c_inst[7], c_inst[2], c_inst[11], c_inst[5:3], {9{c_inst[12]}}, 4'b0001, 7'b1101111};
                    3'b010: // C.LI
                        expand_c_inst = {{6{c_inst[12]}}, c_inst[12], c_inst[6:2], 5'b00000, 3'b000, c_inst[11:7], 7'b0010011};
                    3'b011: begin // C.ADDI16SP or C.LUI
                        if (c_inst[11:7] == 5'h02)
                            expand_c_inst = {{3{c_inst[12]}}, c_inst[4:3], c_inst[5], c_inst[2], c_inst[6], 4'b0000, 5'h02, 3'b000, 5'h02, 7'b0010011};
                        else if (c_inst[11:7] != 0)
                            expand_c_inst = {{15{c_inst[12]}}, c_inst[6:2], c_inst[11:7], 7'b0110111};
                    end
                    3'b100: begin // Arithmetic
                        case (c_inst[11:10])
                            2'b00: expand_c_inst = {7'b0000000, c_inst[6:2], 2'b01, c_inst[9:7], 3'b101, 2'b01, c_inst[9:7], 7'b0010011}; // C.SRLI
                            2'b01: expand_c_inst = {7'b0100000, c_inst[6:2], 2'b01, c_inst[9:7], 3'b101, 2'b01, c_inst[9:7], 7'b0010011}; // C.SRAI
                            2'b10: expand_c_inst = {{6{c_inst[12]}}, c_inst[12], c_inst[6:2], 2'b01, c_inst[9:7], 3'b111, 2'b01, c_inst[9:7], 7'b0010011}; // C.ANDI
                            2'b11: begin
                                case ({c_inst[12], c_inst[6:5]})
                                    3'b000: expand_c_inst = {7'b0100000, 2'b01, c_inst[4:2], 2'b01, c_inst[9:7], 3'b000, 2'b01, c_inst[9:7], 7'b0110011}; // C.SUB
                                    3'b001: expand_c_inst = {7'b0000000, 2'b01, c_inst[4:2], 2'b01, c_inst[9:7], 3'b100, 2'b01, c_inst[9:7], 7'b0110011}; // C.XOR
                                    3'b010: expand_c_inst = {7'b0000000, 2'b01, c_inst[4:2], 2'b01, c_inst[9:7], 3'b110, 2'b01, c_inst[9:7], 7'b0110011}; // C.OR
                                    3'b011: expand_c_inst = {7'b0000000, 2'b01, c_inst[4:2], 2'b01, c_inst[9:7], 3'b111, 2'b01, c_inst[9:7], 7'b0110011}; // C.AND
                                endcase
                            end
                        endcase
                    end
                    3'b101: // C.J
                        expand_c_inst = {c_inst[12], c_inst[8], c_inst[10:9], c_inst[6], c_inst[7], c_inst[2], c_inst[11], c_inst[5:3], {9{c_inst[12]}}, 4'b0000, 7'b1101111};
                    3'b110: // C.BEQZ
                        expand_c_inst = {{4{c_inst[12]}}, c_inst[6:5], c_inst[2], 5'b00000, 2'b01, c_inst[9:7], 3'b000, c_inst[11:10], c_inst[4:3], c_inst[12], 7'b1100011};
                    3'b111: // C.BNEZ
                        expand_c_inst = {{4{c_inst[12]}}, c_inst[6:5], c_inst[2], 5'b00000, 2'b01, c_inst[9:7], 3'b001, c_inst[11:10], c_inst[4:3], c_inst[12], 7'b1100011};
                endcase
            end

            2'b10: begin // Quadrant 2
                case (c_funct3)
                    3'b000: // C.SLLI
                        expand_c_inst = {7'b0000000, c_inst[6:2], c_inst[11:7], 3'b001, c_inst[11:7], 7'b0010011};
                    3'b010: // C.LWSP
                        expand_c_inst = {4'b0000, c_inst[3:2], c_inst[12], c_inst[6:4], 2'b00, 5'h02, 3'b010, c_inst[11:7], 7'b0000011};
                    3'b110: // C.SWSP
                        expand_c_inst = {4'b0000, c_inst[8:7], c_inst[12], c_inst[6:2], 5'h02, 3'b010, c_inst[11:9], 2'b00, 7'b0100011};
                    3'b100: begin
                        if (c_inst[12] == 0) begin
                            if (c_inst[6:2] == 0) // C.JR
                                expand_c_inst = {12'h000, c_inst[11:7], 3'b000, 5'h00, 7'b1100111};
                            else // C.MV
                                expand_c_inst = {7'b0000000, c_inst[6:2], 5'h00, 3'b000, c_inst[11:7], 7'b0110011};
                        end else begin
                            if (c_inst[11:7] == 0 && c_inst[6:2] == 0) // C.EBREAK
                                expand_c_inst = 32'h00100073;
                            else if (c_inst[6:2] == 0) // C.JALR
                                expand_c_inst = {12'h000, c_inst[11:7], 3'b000, 5'h01, 7'b1100111};
                            else // C.ADD
                                expand_c_inst = {7'b0000000, c_inst[6:2], c_inst[11:7], 3'b000, c_inst[11:7], 7'b0110011};
                        end
                    end
                endcase
            end
        endcase
    end
endfunction

assign dbgreg_dout = regs[10]; // a0 register for debugging

endmodule
