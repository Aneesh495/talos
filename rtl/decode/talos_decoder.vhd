-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Decode: Architectural RV32IM Instruction Decoder
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.talos_pkg.all;
use work.talos_rv32_pkg.all;

entity talos_decoder is
    generic (ENABLE_FP_SUBSET : boolean := false);
    port (
        instr_valid : in  std_logic;
        pc          : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        instr       : in  std_logic_vector(INSTR_WIDTH-1 downto 0);
        pred_taken  : in  std_logic;
        pred_target : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        pred_ghr    : in std_logic_vector(9 downto 0) := (others=>'0');
        instr_fault : in std_logic := '0';
        dec_pkt     : out decode_pkt_t
    );
end entity talos_decoder;

architecture rtl of talos_decoder is

    signal imm_i : std_logic_vector(XLEN-1 downto 0);
    signal imm_s : std_logic_vector(XLEN-1 downto 0);
    signal imm_b : std_logic_vector(XLEN-1 downto 0);
    signal imm_u : std_logic_vector(XLEN-1 downto 0);
    signal imm_j : std_logic_vector(XLEN-1 downto 0);
    signal imm_z : std_logic_vector(XLEN-1 downto 0);

begin

    u_imm_gen : entity work.talos_imm_gen
        port map (
            instr => instr,
            imm_i => imm_i,
            imm_s => imm_s,
            imm_b => imm_b,
            imm_u => imm_u,
            imm_j => imm_j,
            imm_z => imm_z
        );

    process(instr_valid, pc, instr, pred_taken, pred_target, pred_ghr, instr_fault,
            imm_i, imm_s, imm_b, imm_u, imm_j, imm_z)
        variable pkt    : decode_pkt_t;
        variable opcode : std_logic_vector(6 downto 0);
        variable funct3 : std_logic_vector(2 downto 0);
        variable funct7 : std_logic_vector(6 downto 0);
        variable rd     : std_logic_vector(4 downto 0);
        variable rs1    : std_logic_vector(4 downto 0);
        variable rs2    : std_logic_vector(4 downto 0);
    begin
        pkt := DECODE_PKT_ZERO;

        if instr_valid = '1' then
            opcode := instr(6 downto 0);
            funct3 := instr(14 downto 12);
            funct7 := instr(31 downto 25);
            rd     := instr(11 downto 7);
            rs1    := instr(19 downto 15);
            rs2    := instr(24 downto 20);

            pkt.valid       := '1';
            pkt.pc          := pc;
            pkt.instr       := instr;
            pkt.rs1_arch    := std_logic_vector(resize(unsigned(rs1), ARCH_REG_BITS));
            pkt.rs2_arch    := std_logic_vector(resize(unsigned(rs2), ARCH_REG_BITS));
            pkt.rs3_arch    := (others => '0'); -- no third source outside R4
            pkt.rd_arch     := std_logic_vector(resize(unsigned(rd), ARCH_REG_BITS));
            pkt.pred_taken  := pred_taken;
            pkt.pred_target := pred_target;
            pkt.pred_ghr := pred_ghr;

            case opcode is

                -- -------------------------------------------------------------
                -- Integer Register-Immediate ALU Operations (OPC_OP_IMM)
                -- -------------------------------------------------------------
                when OPC_OP_IMM =>
                    pkt.rs2_arch := (others => '0'); -- I-format immediate, not rs2
                    pkt.fu_type  := FU_ALU0;
                    pkt.use_imm  := '1';
                    pkt.imm      := imm_i;
                    pkt.has_dest := bool_to_sl(rd /= "00000");

                    case funct3 is
                        when FUNCT3_ADD_SUB => pkt.alu_op := ALU_ADD;
                        when FUNCT3_SLL     =>
                            pkt.alu_op := ALU_SLL;
                            if funct7 /= FUNCT7_BASE then pkt.illegal_op := '1'; end if;
                        when FUNCT3_SLT     => pkt.alu_op := ALU_SLT;
                        when FUNCT3_SLTU    => pkt.alu_op := ALU_SLTU;
                        when FUNCT3_XOR     => pkt.alu_op := ALU_XOR;
                        when FUNCT3_SRL_SRA =>
                            if funct7 /= FUNCT7_BASE and funct7 /= FUNCT7_ALT then
                                pkt.illegal_op := '1';
                            end if;
                            if funct7(5) = '1' then
                                pkt.alu_op := ALU_SRA;
                            else
                                pkt.alu_op := ALU_SRL;
                            end if;
                        when FUNCT3_OR      => pkt.alu_op := ALU_OR;
                        when FUNCT3_AND     => pkt.alu_op := ALU_AND;
                        when others         => pkt.illegal_op := '1';
                    end case;

                -- -------------------------------------------------------------
                -- Integer Register-Register Operations (OPC_OP)
                -- -------------------------------------------------------------
                when OPC_OP =>
                    pkt.has_dest := bool_to_sl(rd /= "00000");

                    if funct7 = FUNCT7_MULDIV then
                        -- RV32M Multiply/Divide Extension
                        pkt.fu_type := FU_MULDIV;
                        case funct3 is
                            when FUNCT3_MUL    => pkt.md_op := MD_MUL;
                            when FUNCT3_MULH   => pkt.md_op := MD_MULH;
                            when FUNCT3_MULHSU => pkt.md_op := MD_MULHSU;
                            when FUNCT3_MULHU  => pkt.md_op := MD_MULHU;
                            when FUNCT3_DIV    => pkt.md_op := MD_DIV;
                            when FUNCT3_DIVU   => pkt.md_op := MD_DIVU;
                            when FUNCT3_REM    => pkt.md_op := MD_REM;
                            when FUNCT3_REMU   => pkt.md_op := MD_REMU;
                            when others        => pkt.illegal_op := '1';
                        end case;
                    else
                        -- Standard Base ALU: the alternate funct7 is defined
                        -- only for SUB and SRA, not other integer operations.
                        pkt.fu_type := FU_ALU0;
                        if funct7 /= FUNCT7_BASE and
                           not (funct7 = FUNCT7_ALT and
                                (funct3 = FUNCT3_ADD_SUB or funct3 = FUNCT3_SRL_SRA)) then
                            pkt.illegal_op := '1';
                        end if;
                        case funct3 is
                            when FUNCT3_ADD_SUB =>
                                if funct7(5) = '1' then
                                    pkt.alu_op := ALU_SUB;
                                else
                                    pkt.alu_op := ALU_ADD;
                                end if;
                            when FUNCT3_SLL     => pkt.alu_op := ALU_SLL;
                            when FUNCT3_SLT     => pkt.alu_op := ALU_SLT;
                            when FUNCT3_SLTU    => pkt.alu_op := ALU_SLTU;
                            when FUNCT3_XOR     => pkt.alu_op := ALU_XOR;
                            when FUNCT3_SRL_SRA =>
                                if funct7(5) = '1' then
                                    pkt.alu_op := ALU_SRA;
                                else
                                    pkt.alu_op := ALU_SRL;
                                end if;
                            when FUNCT3_OR      => pkt.alu_op := ALU_OR;
                            when FUNCT3_AND     => pkt.alu_op := ALU_AND;
                            when others         => pkt.illegal_op := '1';
                        end case;
                    end if;

                -- -------------------------------------------------------------
                -- Upper Immediates (LUI, AUIPC)
                -- -------------------------------------------------------------
                when OPC_LUI =>
                    pkt.rs1_arch := (others => '0');
                    pkt.rs2_arch := (others => '0');
                    pkt.fu_type  := FU_ALU0;
                    pkt.alu_op   := ALU_LUI;
                    pkt.use_imm  := '1';
                    pkt.imm      := imm_u;
                    pkt.has_dest := bool_to_sl(rd /= "00000");

                when OPC_AUIPC =>
                    pkt.rs1_arch := (others => '0');
                    pkt.rs2_arch := (others => '0');
                    pkt.fu_type  := FU_ALU0;
                    pkt.alu_op   := ALU_AUIPC;
                    pkt.use_imm  := '1';
                    pkt.imm      := imm_u;
                    pkt.has_dest := bool_to_sl(rd /= "00000");

                -- -------------------------------------------------------------
                -- Control Transfer: Conditional Branches (OPC_BRANCH)
                -- -------------------------------------------------------------
                when OPC_BRANCH =>
                    pkt.fu_type   := FU_BRANCH;
                    pkt.is_branch := '1';
                    pkt.use_imm   := '1';
                    pkt.imm       := imm_b;

                    case funct3 is
                        when FUNCT3_BEQ  => pkt.br_op := BR_BEQ;
                        when FUNCT3_BNE  => pkt.br_op := BR_BNE;
                        when FUNCT3_BLT  => pkt.br_op := BR_BLT;
                        when FUNCT3_BGE  => pkt.br_op := BR_BGE;
                        when FUNCT3_BLTU => pkt.br_op := BR_BLTU;
                        when FUNCT3_BGEU => pkt.br_op := BR_BGEU;
                        when others      => pkt.illegal_op := '1';
                    end case;

                -- -------------------------------------------------------------
                -- Control Transfer: Unconditional Jumps (JAL, JALR)
                -- -------------------------------------------------------------
                when OPC_JAL =>
                    -- J-format bits in the register-field positions are immediate bits.
                    -- They must not introduce artificial dependencies in rename/issue.
                    pkt.rs1_arch := (others => '0');
                    pkt.rs2_arch := (others => '0');
                    pkt.fu_type   := FU_BRANCH;
                    pkt.br_op     := BR_JAL;
                    pkt.is_jump   := '1';
                    pkt.use_imm   := '1';
                    pkt.imm       := imm_j;
                    pkt.has_dest  := bool_to_sl(rd /= "00000");

                when OPC_JALR =>
                    if funct3 /= "000" then pkt.illegal_op := '1'; end if;
                    pkt.rs2_arch := (others => '0'); -- I-format immediate, not rs2
                    pkt.fu_type   := FU_BRANCH;
                    pkt.br_op     := BR_JALR;
                    pkt.is_jump   := '1';
                    pkt.use_imm   := '1';
                    pkt.imm       := imm_i;
                    pkt.has_dest  := bool_to_sl(rd /= "00000");

                -- -------------------------------------------------------------
                -- Load Operations (OPC_LOAD)
                -- -------------------------------------------------------------
                when OPC_LOAD =>
                    pkt.rs2_arch := (others => '0'); -- I-format immediate, not rs2
                    pkt.fu_type  := FU_MEM;
                    pkt.is_load  := '1';
                    pkt.use_imm  := '1';
                    pkt.imm      := imm_i;
                    pkt.has_dest := bool_to_sl(rd /= "00000");

                    case funct3 is
                        when FUNCT3_LB  => pkt.mem_op := MEM_LB;
                        when FUNCT3_LH  => pkt.mem_op := MEM_LH;
                        when FUNCT3_LW  => pkt.mem_op := MEM_LW;
                        when FUNCT3_LBU => pkt.mem_op := MEM_LBU;
                        when FUNCT3_LHU => pkt.mem_op := MEM_LHU;
                        when others     => pkt.illegal_op := '1';
                    end case;

                -- -------------------------------------------------------------
                -- Store Operations (OPC_STORE)
                -- -------------------------------------------------------------
                when OPC_STORE =>
                    pkt.fu_type  := FU_MEM;
                    pkt.is_store := '1';
                    pkt.use_imm  := '1';
                    pkt.imm      := imm_s;

                    case funct3 is
                        when FUNCT3_SB => pkt.mem_op := MEM_SB;
                        when FUNCT3_SH => pkt.mem_op := MEM_SH;
                        when FUNCT3_SW => pkt.mem_op := MEM_SW;
                        when others    => pkt.illegal_op := '1';
                    end case;

                -- -------------------------------------------------------------
                -- Privileged System & CSR Operations (OPC_SYSTEM)
                -- -------------------------------------------------------------
                when OPC_SYSTEM =>
                    pkt.fu_type  := FU_CSR;
                    pkt.is_csr   := '1';
                    pkt.has_dest := bool_to_sl(rd /= "00000");
                    -- CSR execution metadata is not a sign-extended ALU immediate.
                    -- [11:0] address, [13:12] RMW op, [18:14] encoded source.
                    pkt.imm(11 downto 0) := instr(31 downto 20);
                    pkt.imm(13 downto 12) := funct3(1 downto 0);
                    pkt.imm(18 downto 14) := rs1;
                    pkt.rs2_arch := (others => '0');

                    case funct3 is
                        when FUNCT3_PRIV =>
                            -- Only exact RV32 machine forms; malformed SYSTEM encodings are illegal.
                            pkt.use_imm := '0';
                            pkt.has_dest := '0';
                            pkt.rs1_arch := (others => '0');
                            if rd /= "00000" or rs1 /= "00000" or
                               (instr(31 downto 20) /= x"000" and instr(31 downto 20) /= x"001" and
                                instr(31 downto 20) /= x"302") then
                                pkt.illegal_op := '1';
                            end if;
                        when FUNCT3_CSRRW | FUNCT3_CSRRS | FUNCT3_CSRRC =>
                            pkt.use_imm := '0';
                        when FUNCT3_CSRRWI | FUNCT3_CSRRSI | FUNCT3_CSRRCI =>
                            pkt.use_imm := '1';
                            pkt.rs1_arch := (others => '0');
                        when others =>
                            pkt.illegal_op := '1';
                    end case;
                    -- Unimplemented CSRs have no bank or architectural
                    -- destination. Validate before dependencies are allocated;
                    -- execution also retains its defensive CSR checks.
                    if funct3 /= FUNCT3_PRIV and not csr_implemented(instr(31 downto 20)) and
                       not (ENABLE_FP_SUBSET and (instr(31 downto 20)=CSR_FFLAGS or
                            instr(31 downto 20)=CSR_FRM or instr(31 downto 20)=CSR_FCSR)) then
                        pkt.illegal_op := '1';
                    end if;

                -- -------------------------------------------------------------
                -- Memory Fences (OPC_MISC_MEM)
                -- -------------------------------------------------------------
                when OPC_MISC_MEM =>
                    -- Base FENCE is a local ordering boundary. Pred/succ
                    -- and reserved register fields do not create dependencies.
                    if funct3 = "000" then
                        pkt.fu_type := FU_ALU0;
                        pkt.alu_op := ALU_ADD;
                        pkt.is_fence := '1';
                        pkt.has_dest := '0';
                        pkt.rs1_arch := (others=>'0');
                        pkt.rs2_arch := (others=>'0');
                        pkt.rd_arch := (others=>'0');
                    else
                        -- FENCE.I and other unimplemented MISC-MEM forms trap.
                        pkt.illegal_op := '1';
                    end if;

                -- -------------------------------------------------------------
                -- Opt-in scalar FP subset. The architectural register-bank
                -- index is distinct even for f0. Dynamic rm is preserved for
                -- later resolution against committed frm; default RV32IM
                -- decoding still rejects every FP instruction.
                when OPC_OP_FP =>
                    if not ENABLE_FP_SUBSET then
                        pkt.illegal_op := '1';
                    else
                        pkt.fu_type := FU_FPU;
                        pkt.rs1_arch := '1' & rs1;
                        pkt.rs2_arch := '1' & rs2;
                        pkt.rs3_arch := (others=>'0');
                        pkt.rd_arch := '1' & rd;
                        pkt.has_dest := '1';
                        pkt.fp_rm := funct3;
                        case funct7 is
                            when "0000000" => pkt.fpu_op := FPU_ADD;
                            when "0000100" => pkt.fpu_op := FPU_SUB;
                            when "0001000" => pkt.fpu_op := FPU_MUL;
                            when "0001100" => pkt.fpu_op := FPU_DIV;
                            when "0101100" =>
                                pkt.fpu_op := FPU_SQRT;
                                pkt.rs2_arch := (others=>'0');
                                if rs2/="00000" then pkt.illegal_op := '1'; end if;
                            when "1100000" =>
                                if rs2="00000" then pkt.fpu_op := FPU_CVT_W_S;
                                elsif rs2="00001" then pkt.fpu_op := FPU_CVT_WU_S;
                                else pkt.illegal_op := '1'; end if;
                                pkt.rs2_arch := (others=>'0');
                                pkt.rd_arch := '0' & rd;
                                pkt.has_dest := bool_to_sl(rd/="00000");
                            when "1101000" =>
                                if rs2="00000" then pkt.fpu_op := FPU_CVT_S_W;
                                elsif rs2="00001" then pkt.fpu_op := FPU_CVT_S_WU;
                                else pkt.illegal_op := '1'; end if;
                                pkt.rs1_arch := '0' & rs1;
                                pkt.rs2_arch := (others=>'0');
                            when "0010000" =>
                                pkt.fp_rm := "000"; -- sign operation selector
                                case funct3 is
                                    when "000" => pkt.fpu_op := FPU_FSGNJ;
                                    when "001" => pkt.fpu_op := FPU_FSGNJN;
                                    when "010" => pkt.fpu_op := FPU_FSGNJX;
                                    when others => pkt.illegal_op := '1';
                                end case;
                            when "1110000" =>
                                pkt.rs2_arch := (others=>'0');
                                pkt.rd_arch := '0' & rd;
                                pkt.has_dest := bool_to_sl(rd/="00000");
                                pkt.fp_rm := "000";
                                if rs2/="00000" then pkt.illegal_op := '1'; end if;
                                case funct3 is
                                    when "000" => pkt.fpu_op := FPU_FMV_X_W;
                                    when "001" => pkt.fpu_op := FPU_FCLASS;
                                    when others => pkt.illegal_op := '1';
                                end case;
                            when "1111000" =>
                                pkt.fpu_op := FPU_FMV_W_X;
                                pkt.rs1_arch := '0' & rs1;
                                pkt.rs2_arch := (others=>'0');
                                pkt.fp_rm := "000";
                                if rs2/="00000" or funct3/="000" then pkt.illegal_op := '1'; end if;
                            when "0010100" =>
                                pkt.fp_rm := "000"; -- funct3 selects min/max, not a rounding mode
                                case funct3 is
                                    when "000" => pkt.fpu_op := FPU_FMIN;
                                    when "001" => pkt.fpu_op := FPU_FMAX;
                                    when others => pkt.illegal_op := '1';
                                end case;
                            when "1010000" =>
                                pkt.rd_arch := '0' & rd;
                                pkt.has_dest := bool_to_sl(rd/="00000");
                                pkt.fp_rm := "000";
                                case funct3 is
                                    when "000" => pkt.fpu_op := FPU_FLE;
                                    when "001" => pkt.fpu_op := FPU_FLT;
                                    when "010" => pkt.fpu_op := FPU_FEQ;
                                    when others => pkt.illegal_op := '1';
                                end case;
                            when others =>
                                pkt.illegal_op := '1';
                        end case;
                        if (funct7="0000000" or funct7="0000100" or funct7="0001000" or funct7="0001100" or funct7="0101100" or
                            funct7="1100000" or funct7="1101000") and funct3/="111" and unsigned(funct3)>4 then
                            pkt.illegal_op := '1';
                        end if;
                    end if;

                when OPC_FMADD | OPC_FMSUB | OPC_FNMSUB | OPC_FNMADD =>
                    if ENABLE_FP_SUBSET and instr(26 downto 25)="00" and
                       (funct3="111" or unsigned(funct3)<=4) then
                        pkt.fu_type := FU_FPU;
                        pkt.rs1_arch := '1' & rs1;
                        pkt.rs2_arch := '1' & rs2;
                        pkt.rs3_arch := '1' & instr(31 downto 27);
                        pkt.rd_arch := '1' & rd;
                        pkt.has_dest := '1';
                        pkt.fp_rm := funct3;
                        case opcode is
                            when OPC_FMADD => pkt.fpu_op := FPU_FMADD;
                            when OPC_FMSUB => pkt.fpu_op := FPU_FMSUB;
                            when OPC_FNMSUB => pkt.fpu_op := FPU_FNMSUB;
                            when others => pkt.fpu_op := FPU_FNMADD;
                        end case;
                    else
                        pkt.illegal_op := '1';
                    end if;

                when OPC_LOAD_FP =>
                    if ENABLE_FP_SUBSET and funct3=FUNCT3_LW then
                        pkt.fu_type := FU_MEM;
                        pkt.mem_op := MEM_LW;
                        pkt.fp_mem := '1';
                        pkt.is_load := '1';
                        pkt.use_imm := '1';
                        pkt.imm := imm_i;
                        pkt.rs2_arch := (others=>'0');
                        pkt.rs3_arch := (others=>'0');
                        pkt.rd_arch := '1' & rd;
                        pkt.has_dest := '1';
                    else
                        pkt.illegal_op := '1';
                    end if;
                when OPC_STORE_FP =>
                    if ENABLE_FP_SUBSET and funct3=FUNCT3_SW then
                        pkt.fu_type := FU_MEM;
                        pkt.mem_op := MEM_SW;
                        pkt.fp_mem := '1';
                        pkt.is_store := '1';
                        pkt.use_imm := '1';
                        pkt.imm := imm_s;
                        pkt.rs2_arch := '1' & rs2;
                        pkt.rs3_arch := (others=>'0');
                        pkt.rd_arch := (others=>'0');
                    else
                        pkt.illegal_op := '1';
                    end if;

                when others =>
                    pkt.illegal_op := '1';

            end case;
        end if;

        if instr_valid='1' and pkt.illegal_op='1' then
            -- Illegal encodings occupy a real ROB entry but are not normal
            -- ALU, branch, memory, CSR or FPU operations. They have no source
            -- dependencies, destination allocation or speculative side effects.
            pkt := DECODE_PKT_ZERO;
            pkt.valid := '1'; pkt.pc := pc; pkt.instr := instr;
            pkt.fu_type := FU_ALU0; pkt.illegal_op := '1';
        end if;

        if instr_valid='1' and instr_fault='1' then
            -- A fault token occupies a real retirement slot; never decode
            -- the placeholder bytes as an architectural instruction.
            pkt := DECODE_PKT_ZERO;
            pkt.valid := '1'; pkt.pc := pc;
            pkt.fu_type := FU_ALU0;
            pkt.instr_fault := '1';
        end if;
        dec_pkt <= pkt;
    end process;

end architecture rtl;
