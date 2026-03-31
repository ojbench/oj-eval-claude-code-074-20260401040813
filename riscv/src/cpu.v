// Simplified RISC-V CPU with RV32IC support
// Single-cycle design for initial testing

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

// Instruction fetch state machine
reg [2:0] fetch_state;
localparam FETCH_INIT = 0;
localparam FETCH_B0 = 1;
localparam FETCH_B1 = 2;
localparam FETCH_B2 = 3;
localparam FETCH_B3 = 4;
localparam EXECUTE = 5;
localparam MEM_ACCESS = 6;
localparam MEM_WAIT = 7;

reg [31:0] inst_buffer;
reg [1:0] inst_bytes_fetched;
reg is_compressed_inst;

// Decoded instruction
reg [6:0] opcode;
reg [4:0] rd, rs1, rs2;
reg [2:0] funct3;
reg [6:0] funct7;
reg [31:0] imm;

// Memory access
reg [31:0] mem_addr;
reg [31:0] mem_wdata;
reg [2:0] mem_op;
reg [1:0] mem_bytes_accessed;
reg [31:0] mem_rdata;
reg mem_reading;
reg mem_writing;

// Execution result
reg [31:0] result;
reg write_reg;
reg take_branch;
reg [31:0] branch_target;

integer i;

// Initialize
initial begin
    pc = 0;
    fetch_state = FETCH_INIT;
    mem_wr = 0;
    for (i = 0; i < 32; i = i + 1) begin
        regs[i] = 0;
    end
    inst_bytes_fetched = 0;
    mem_bytes_accessed = 0;
    mem_reading = 0;
    mem_writing = 0;
    write_reg = 0;
end

always @(posedge clk_in) begin
    if (rst_in) begin
        pc <= 0;
        fetch_state <= FETCH_INIT;
        mem_wr <= 0;
        for (i = 0; i < 32; i = i + 1) begin
            regs[i] <= 0;
        end
        inst_bytes_fetched <= 0;
        mem_bytes_accessed <= 0;
        mem_reading <= 0;
        mem_writing <= 0;
        write_reg <= 0;
    end else if (rdy_in) begin
        case (fetch_state)
            FETCH_INIT: begin
                mem_a <= pc;
                mem_wr <= 0;
                fetch_state <= FETCH_B0;
            end

            FETCH_B0: begin
                inst_buffer[7:0] <= mem_din;
                mem_a <= pc + 1;
                fetch_state <= FETCH_B1;
            end

            FETCH_B1: begin
                inst_buffer[15:8] <= mem_din;
                // Check if compressed (lower 2 bits != 11)
                if (inst_buffer[1:0] != 2'b11) begin
                    // Compressed instruction, expand it
                    is_compressed_inst <= 1;
                    expand_compressed({mem_din, inst_buffer[7:0]});
                    fetch_state <= EXECUTE;
                end else begin
                    // Full 32-bit instruction
                    is_compressed_inst <= 0;
                    mem_a <= pc + 2;
                    fetch_state <= FETCH_B2;
                end
            end

            FETCH_B2: begin
                inst_buffer[23:16] <= mem_din;
                mem_a <= pc + 3;
                fetch_state <= FETCH_B3;
            end

            FETCH_B3: begin
                inst_buffer[31:24] <= mem_din;
                decode_instruction(inst_buffer);
                fetch_state <= EXECUTE;
            end

            EXECUTE: begin
                execute_instruction();

                if (mem_reading || mem_writing) begin
                    fetch_state <= MEM_ACCESS;
                    mem_bytes_accessed <= 0;
                end else if (take_branch) begin
                    pc <= branch_target;
                    fetch_state <= FETCH_INIT;
                end else begin
                    if (write_reg && rd != 0) begin
                        regs[rd] <= result;
                    end
                    pc <= is_compressed_inst ? pc + 2 : pc + 4;
                    fetch_state <= FETCH_INIT;
                end
            end

            MEM_ACCESS: begin
                if (mem_reading) begin
                    handle_memory_read();
                end else if (mem_writing) begin
                    handle_memory_write();
                end
            end

            MEM_WAIT: begin
                // Wait state for memory operations
                if (mem_bytes_accessed == 0) begin
                    if (write_reg && rd != 0) begin
                        regs[rd] <= mem_rdata;
                    end
                    pc <= is_compressed_inst ? pc + 2 : pc + 4;
                    fetch_state <= FETCH_INIT;
                    mem_reading <= 0;
                    mem_writing <= 0;
                end
            end

            default: fetch_state <= FETCH_INIT;
        endcase
    end
end

// Task to expand compressed instructions
task expand_compressed;
    input [15:0] cinst;
    reg [1:0] cop;
    reg [2:0] cfunct3;
    begin
        cop = cinst[1:0];
        cfunct3 = cinst[15:13];

        // Default NOP
        inst_buffer = 32'h00000013;

        case (cop)
            2'b00: begin // Quadrant 0
                case (cfunct3)
                    3'b000: begin // C.ADDI4SPN
                        if (cinst[12:5] != 0) begin
                            inst_buffer = {2'b00, cinst[10:7], cinst[12:11], cinst[5], cinst[6], 2'b00, 5'h02, 3'b000, 2'b01, cinst[4:2], 7'b0010011};
                        end
                    end
                    3'b010: begin // C.LW
                        inst_buffer = {5'b00000, cinst[5], cinst[12:10], cinst[6], 2'b00, 2'b01, cinst[9:7], 3'b010, 2'b01, cinst[4:2], 7'b0000011};
                    end
                    3'b110: begin // C.SW
                        inst_buffer = {5'b00000, cinst[5], cinst[12], 2'b01, cinst[4:2], 2'b01, cinst[9:7], 3'b010, cinst[11:10], cinst[6], 2'b00, 7'b0100011};
                    end
                endcase
            end

            2'b01: begin // Quadrant 1
                case (cfunct3)
                    3'b000: begin // C.ADDI
                        inst_buffer = {{6{cinst[12]}}, cinst[12], cinst[6:2], cinst[11:7], 3'b000, cinst[11:7], 7'b0010011};
                    end
                    3'b001: begin // C.JAL
                        inst_buffer = {cinst[12], cinst[8], cinst[10:9], cinst[6], cinst[7], cinst[2], cinst[11], cinst[5:3], {9{cinst[12]}}, 4'b0001, 7'b1101111};
                    end
                    3'b010: begin // C.LI
                        inst_buffer = {{6{cinst[12]}}, cinst[12], cinst[6:2], 5'b00000, 3'b000, cinst[11:7], 7'b0010011};
                    end
                    3'b011: begin // C.ADDI16SP or C.LUI
                        if (cinst[11:7] == 5'h02) begin
                            inst_buffer = {{3{cinst[12]}}, cinst[4:3], cinst[5], cinst[2], cinst[6], 4'b0000, 5'h02, 3'b000, 5'h02, 7'b0010011};
                        end else if (cinst[11:7] != 0) begin
                            inst_buffer = {{15{cinst[12]}}, cinst[6:2], cinst[11:7], 7'b0110111};
                        end
                    end
                    3'b101: begin // C.J
                        inst_buffer = {cinst[12], cinst[8], cinst[10:9], cinst[6], cinst[7], cinst[2], cinst[11], cinst[5:3], {9{cinst[12]}}, 4'b0000, 7'b1101111};
                    end
                    3'b110: begin // C.BEQZ
                        inst_buffer = {{4{cinst[12]}}, cinst[6:5], cinst[2], 5'b00000, 2'b01, cinst[9:7], 3'b000, cinst[11:10], cinst[4:3], cinst[12], 7'b1100011};
                    end
                    3'b111: begin // C.BNEZ
                        inst_buffer = {{4{cinst[12]}}, cinst[6:5], cinst[2], 5'b00000, 2'b01, cinst[9:7], 3'b001, cinst[11:10], cinst[4:3], cinst[12], 7'b1100011};
                    end
                    3'b100: begin // Arithmetic
                        case (cinst[11:10])
                            2'b00: inst_buffer = {7'b0000000, cinst[6:2], 2'b01, cinst[9:7], 3'b101, 2'b01, cinst[9:7], 7'b0010011}; // C.SRLI
                            2'b01: inst_buffer = {7'b0100000, cinst[6:2], 2'b01, cinst[9:7], 3'b101, 2'b01, cinst[9:7], 7'b0010011}; // C.SRAI
                            2'b10: inst_buffer = {{6{cinst[12]}}, cinst[12], cinst[6:2], 2'b01, cinst[9:7], 3'b111, 2'b01, cinst[9:7], 7'b0010011}; // C.ANDI
                            2'b11: begin
                                case ({cinst[12], cinst[6:5]})
                                    3'b000: inst_buffer = {7'b0100000, 2'b01, cinst[4:2], 2'b01, cinst[9:7], 3'b000, 2'b01, cinst[9:7], 7'b0110011}; // C.SUB
                                    3'b001: inst_buffer = {7'b0000000, 2'b01, cinst[4:2], 2'b01, cinst[9:7], 3'b100, 2'b01, cinst[9:7], 7'b0110011}; // C.XOR
                                    3'b010: inst_buffer = {7'b0000000, 2'b01, cinst[4:2], 2'b01, cinst[9:7], 3'b110, 2'b01, cinst[9:7], 7'b0110011}; // C.OR
                                    3'b011: inst_buffer = {7'b0000000, 2'b01, cinst[4:2], 2'b01, cinst[9:7], 3'b111, 2'b01, cinst[9:7], 7'b0110011}; // C.AND
                                endcase
                            end
                        endcase
                    end
                endcase
            end

            2'b10: begin // Quadrant 2
                case (cfunct3)
                    3'b000: begin // C.SLLI
                        inst_buffer = {7'b0000000, cinst[6:2], cinst[11:7], 3'b001, cinst[11:7], 7'b0010011};
                    end
                    3'b010: begin // C.LWSP
                        inst_buffer = {4'b0000, cinst[3:2], cinst[12], cinst[6:4], 2'b00, 5'h02, 3'b010, cinst[11:7], 7'b0000011};
                    end
                    3'b110: begin // C.SWSP
                        inst_buffer = {4'b0000, cinst[8:7], cinst[12], cinst[6:2], 5'h02, 3'b010, cinst[11:9], 2'b00, 7'b0100011};
                    end
                    3'b100: begin
                        if (cinst[12] == 0) begin
                            if (cinst[6:2] == 0) begin // C.JR
                                inst_buffer = {12'h000, cinst[11:7], 3'b000, 5'h00, 7'b1100111};
                            end else begin // C.MV
                                inst_buffer = {7'b0000000, cinst[6:2], 5'h00, 3'b000, cinst[11:7], 7'b0110011};
                            end
                        end else begin
                            if (cinst[11:7] == 0 && cinst[6:2] == 0) begin // C.EBREAK
                                inst_buffer = 32'h00100073;
                            end else if (cinst[6:2] == 0) begin // C.JALR
                                inst_buffer = {12'h000, cinst[11:7], 3'b000, 5'h01, 7'b1100111};
                            end else begin // C.ADD
                                inst_buffer = {7'b0000000, cinst[6:2], cinst[11:7], 3'b000, cinst[11:7], 7'b0110011};
                            end
                        end
                    end
                endcase
            end
        endcase

        decode_instruction(inst_buffer);
    end
endtask

// Task to decode instruction
task decode_instruction;
    input [31:0] inst;
    begin
        opcode = inst[6:0];
        rd = inst[11:7];
        funct3 = inst[14:12];
        rs1 = inst[19:15];
        rs2 = inst[24:20];
        funct7 = inst[31:25];

        // Decode immediate based on type
        case (opcode)
            7'b0110111, 7'b0010111: imm = {inst[31:12], 12'h0}; // U-type
            7'b1101111: imm = {{12{inst[31]}}, inst[19:12], inst[20], inst[30:21], 1'b0}; // J-type
            7'b1100111, 7'b0000011, 7'b0010011: imm = {{20{inst[31]}}, inst[31:20]}; // I-type
            7'b1100011: imm = {{20{inst[31]}}, inst[7], inst[30:25], inst[11:8], 1'b0}; // B-type
            7'b0100011: imm = {{20{inst[31]}}, inst[31:25], inst[11:7]}; // S-type
            default: imm = 32'h0;
        endcase
    end
endtask

// Task to execute instruction
task execute_instruction;
    reg [31:0] op1, op2;
    begin
        op1 = regs[rs1];
        op2 = regs[rs2];
        result = 0;
        write_reg = 0;
        take_branch = 0;
        mem_reading = 0;
        mem_writing = 0;

        case (opcode)
            7'b0110111: begin // LUI
                result = imm;
                write_reg = 1;
            end
            7'b0010111: begin // AUIPC
                result = pc + imm;
                write_reg = 1;
            end
            7'b1101111: begin // JAL
                result = (is_compressed_inst ? pc + 2 : pc + 4);
                write_reg = 1;
                take_branch = 1;
                branch_target = pc + imm;
            end
            7'b1100111: begin // JALR
                result = (is_compressed_inst ? pc + 2 : pc + 4);
                write_reg = 1;
                take_branch = 1;
                branch_target = (op1 + imm) & ~32'h1;
            end
            7'b1100011: begin // Branch
                case (funct3)
                    3'b000: if (op1 == op2) take_branch = 1; // BEQ
                    3'b001: if (op1 != op2) take_branch = 1; // BNE
                    3'b100: if ($signed(op1) < $signed(op2)) take_branch = 1; // BLT
                    3'b101: if ($signed(op1) >= $signed(op2)) take_branch = 1; // BGE
                    3'b110: if (op1 < op2) take_branch = 1; // BLTU
                    3'b111: if (op1 >= op2) take_branch = 1; // BGEU
                endcase
                if (take_branch) branch_target = pc + imm;
            end
            7'b0000011: begin // Load
                mem_addr = op1 + imm;
                mem_op = funct3;
                mem_reading = 1;
                write_reg = 1;
            end
            7'b0100011: begin // Store
                mem_addr = op1 + imm;
                mem_wdata = op2;
                mem_op = funct3;
                mem_writing = 1;
            end
            7'b0010011: begin // I-type ALU
                case (funct3)
                    3'b000: result = op1 + imm; // ADDI
                    3'b010: result = ($signed(op1) < $signed(imm)) ? 1 : 0; // SLTI
                    3'b011: result = (op1 < imm) ? 1 : 0; // SLTIU
                    3'b100: result = op1 ^ imm; // XORI
                    3'b110: result = op1 | imm; // ORI
                    3'b111: result = op1 & imm; // ANDI
                    3'b001: result = op1 << imm[4:0]; // SLLI
                    3'b101: result = (funct7[5]) ? ($signed(op1) >>> imm[4:0]) : (op1 >> imm[4:0]); // SRLI/SRAI
                endcase
                write_reg = 1;
            end
            7'b0110011: begin // R-type ALU
                case (funct3)
                    3'b000: result = (funct7[5]) ? (op1 - op2) : (op1 + op2); // ADD/SUB
                    3'b001: result = op1 << op2[4:0]; // SLL
                    3'b010: result = ($signed(op1) < $signed(op2)) ? 1 : 0; // SLT
                    3'b011: result = (op1 < op2) ? 1 : 0; // SLTU
                    3'b100: result = op1 ^ op2; // XOR
                    3'b101: result = (funct7[5]) ? ($signed(op1) >>> op2[4:0]) : (op1 >> op2[4:0]); // SRL/SRA
                    3'b110: result = op1 | op2; // OR
                    3'b111: result = op1 & op2; // AND
                endcase
                write_reg = 1;
            end
        endcase
    end
endtask

// Task to handle memory read
task handle_memory_read;
    begin
        case (mem_op[1:0])
            2'b00: begin // Byte
                if (mem_bytes_accessed == 0) begin
                    mem_a <= mem_addr;
                    mem_wr <= 0;
                    mem_bytes_accessed <= 1;
                end else begin
                    if (mem_op[2]) // Unsigned
                        mem_rdata <= {24'h0, mem_din};
                    else
                        mem_rdata <= {{24{mem_din[7]}}, mem_din};
                    mem_bytes_accessed <= 0;
                    fetch_state <= MEM_WAIT;
                end
            end
            2'b01: begin // Half
                if (mem_bytes_accessed == 0) begin
                    mem_a <= mem_addr;
                    mem_wr <= 0;
                    mem_bytes_accessed <= 1;
                end else if (mem_bytes_accessed == 1) begin
                    mem_rdata[7:0] <= mem_din;
                    mem_a <= mem_addr + 1;
                    mem_bytes_accessed <= 2;
                end else begin
                    mem_rdata[15:8] <= mem_din;
                    if (mem_op[2]) // Unsigned
                        mem_rdata[31:16] <= 16'h0;
                    else
                        mem_rdata[31:16] <= {16{mem_rdata[15]}};
                    mem_bytes_accessed <= 0;
                    fetch_state <= MEM_WAIT;
                end
            end
            2'b10: begin // Word
                if (mem_bytes_accessed == 0) begin
                    mem_a <= mem_addr;
                    mem_wr <= 0;
                    mem_bytes_accessed <= 1;
                end else if (mem_bytes_accessed == 1) begin
                    mem_rdata[7:0] <= mem_din;
                    mem_a <= mem_addr + 1;
                    mem_bytes_accessed <= 2;
                end else if (mem_bytes_accessed == 2) begin
                    mem_rdata[15:8] <= mem_din;
                    mem_a <= mem_addr + 2;
                    mem_bytes_accessed <= 3;
                end else if (mem_bytes_accessed == 3) begin
                    mem_rdata[23:16] <= mem_din;
                    mem_a <= mem_addr + 3;
                    mem_bytes_accessed <= 4;
                end else begin
                    mem_rdata[31:24] <= mem_din;
                    mem_bytes_accessed <= 0;
                    fetch_state <= MEM_WAIT;
                end
            end
        endcase
    end
endtask

// Task to handle memory write
task handle_memory_write;
    begin
        case (mem_op[1:0])
            2'b00: begin // Byte
                if (mem_bytes_accessed == 0) begin
                    if (mem_addr == 32'h30000 && io_buffer_full) begin
                        // Wait for UART buffer
                    end else begin
                        mem_a <= mem_addr;
                        mem_dout <= mem_wdata[7:0];
                        mem_wr <= 1;
                        mem_bytes_accessed <= 1;
                    end
                end else begin
                    mem_wr <= 0;
                    mem_bytes_accessed <= 0;
                    pc <= is_compressed_inst ? pc + 2 : pc + 4;
                    fetch_state <= FETCH_INIT;
                    mem_writing <= 0;
                end
            end
            2'b01: begin // Half
                if (mem_bytes_accessed == 0) begin
                    mem_a <= mem_addr;
                    mem_dout <= mem_wdata[7:0];
                    mem_wr <= 1;
                    mem_bytes_accessed <= 1;
                end else if (mem_bytes_accessed == 1) begin
                    mem_a <= mem_addr + 1;
                    mem_dout <= mem_wdata[15:8];
                    mem_wr <= 1;
                    mem_bytes_accessed <= 2;
                end else begin
                    mem_wr <= 0;
                    mem_bytes_accessed <= 0;
                    pc <= is_compressed_inst ? pc + 2 : pc + 4;
                    fetch_state <= FETCH_INIT;
                    mem_writing <= 0;
                end
            end
            2'b10: begin // Word
                if (mem_bytes_accessed == 0) begin
                    mem_a <= mem_addr;
                    mem_dout <= mem_wdata[7:0];
                    mem_wr <= 1;
                    mem_bytes_accessed <= 1;
                end else if (mem_bytes_accessed == 1) begin
                    mem_a <= mem_addr + 1;
                    mem_dout <= mem_wdata[15:8];
                    mem_wr <= 1;
                    mem_bytes_accessed <= 2;
                end else if (mem_bytes_accessed == 2) begin
                    mem_a <= mem_addr + 2;
                    mem_dout <= mem_wdata[23:16];
                    mem_wr <= 1;
                    mem_bytes_accessed <= 3;
                end else if (mem_bytes_accessed == 3) begin
                    mem_a <= mem_addr + 3;
                    mem_dout <= mem_wdata[31:24];
                    mem_wr <= 1;
                    mem_bytes_accessed <= 4;
                end else begin
                    mem_wr <= 0;
                    mem_bytes_accessed <= 0;
                    pc <= is_compressed_inst ? pc + 2 : pc + 4;
                    fetch_state <= FETCH_INIT;
                    mem_writing <= 0;
                end
            end
        endcase
    end
endtask

assign dbgreg_dout = regs[10]; // a0 for testing

endmodule
