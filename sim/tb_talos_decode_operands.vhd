library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;

entity tb_talos_decode_operands is end entity;
architecture sim of tb_talos_decode_operands is
    signal instr : std_logic_vector(31 downto 0) := (others=>'0');
    signal packet, fp_packet : decode_pkt_t;
    signal clk : std_logic := '0';
    signal fetch_bundle : fetch_bundle_t := (others=>FETCH_PKT_ZERO);
    signal decoded_bundle : decode_bundle_t;
    signal pop_count : integer range 0 to FETCH_WIDTH;
begin
    decoder : entity work.talos_decoder port map(
        instr_valid=>'1',pc=>x"80000000",instr=>instr,
        pred_taken=>'0',pred_target=>(others=>'0'),dec_pkt=>packet);
    fp_decoder : entity work.talos_decoder generic map(ENABLE_FP_SUBSET=>true) port map(
        instr_valid=>'1',pc=>x"80000000",instr=>instr,
        pred_taken=>'0',pred_target=>(others=>'0'),dec_pkt=>fp_packet);
    clk <= not clk after 5 ns;
    stage : entity work.talos_decode_stage generic map(ENABLE_FP_SUBSET=>true) port map(
        clk=>clk,rst_n=>'1',flush=>'0',stall=>'0',fetch_bundle=>fetch_bundle,
        fetch_empty=>'0',decode_pop_count=>pop_count,decode_bundle=>decoded_bundle);
    process
        variable failures : natural := 0;
        procedure check(word : std_logic_vector(31 downto 0); a,b : natural; label_text : string) is
        begin
            instr<=word; wait for 2 ns;
            assert packet.valid='1' and packet.illegal_op='0'
                report label_text & " unexpectedly illegal" severity failure;
            if unsigned(packet.rs1_arch)/=a or unsigned(packet.rs2_arch)/=b then
                failures:=failures+1;
                report label_text & " source fields " & integer'image(to_integer(unsigned(packet.rs1_arch))) &
                    "," & integer'image(to_integer(unsigned(packet.rs2_arch))) &
                    " instead of " & integer'image(a) & "," & integer'image(b) severity warning;
            end if;
        end procedure;
        procedure check_illegal(word : std_logic_vector(31 downto 0); label_text : string) is
        begin
            instr<=word; wait for 2 ns;
            if packet.valid/='1' or packet.illegal_op/='1' or packet.fu_type/=FU_ALU0 or
               packet.has_dest/='0' or packet.is_branch/='0' or packet.is_jump/='0' or
               packet.is_load/='0' or packet.is_store/='0' or unsigned(packet.rs1_arch)/=0 or
               unsigned(packet.rs2_arch)/=0 then
                failures:=failures+1;
                report label_text & " reserved encoding accepted" severity warning;
            end if;
        end procedure;
        procedure check_fp(word : std_logic_vector(31 downto 0); op : fpu_op_t;
                           a,b,rd : natural; dest : std_logic; rm : std_logic_vector(2 downto 0); c : natural := 0) is
        begin
            instr<=word; wait for 2 ns;
            assert packet.illegal_op='1' and fp_packet.illegal_op='0' and fp_packet.fu_type=FU_FPU and
                   fp_packet.fpu_op=op and unsigned(fp_packet.rs1_arch)=a and
                   unsigned(fp_packet.rs2_arch)=b and unsigned(fp_packet.rs3_arch)=c and
                   unsigned(fp_packet.rd_arch)=rd and fp_packet.has_dest=dest and fp_packet.fp_rm=rm
                report "FP architectural operand roles or rounding mismatch" severity failure;
        end procedure;
        procedure check_fp_illegal(word : std_logic_vector(31 downto 0)) is
        begin
            instr<=word; wait for 2 ns;
            assert fp_packet.illegal_op='1' and fp_packet.fu_type=FU_ALU0 and fp_packet.has_dest='0'
                report "Unsupported FP encoding acquired architectural effects" severity failure;
        end procedure;
    begin
        check(x"01F30293",6,0,"ADDI x5,x6,31");
        check(x"01131293",6,0,"SLLI x5,x6,17");
        check(x"41735293",6,0,"SRAI x5,x6,23");
        check(x"01F32283",6,0,"LW x5,31(x6)");
        check(x"FFF34283",6,0,"LBU x5,-1(x6)");
        check(x"01F302E7",6,0,"JALR x5,31(x6)");
        check(x"ABCDE2B7",0,0,"LUI x5,0xABCDE");
        check(x"7FFFF297",0,0,"AUIPC x5,0x7FFFF");
        check(x"007302B3",6,7,"ADD x5,x6,x7");
        check(x"027342B3",6,7,"DIV x5,x6,x7");
        check(x"00730263",6,7,"BEQ x6,x7,+4");
        check(x"00732623",6,7,"SW x7,12(x6)");
        check(x"004002EF",0,0,"JAL x5,+4");
        check(x"300312F3",6,0,"CSRRW x5,mstatus,x6");
        check(x"300352F3",0,0,"CSRRWI x5,mstatus,6");
        check_illegal(x"02101293","Reserved SLLI funct7");
        check_illegal(x"40101293","Reserved alternate SLLI");
        check_illegal(x"02105293","Reserved right shift funct7");
        check_illegal(x"040002B3","Reserved OP funct7");
        check_illegal(x"407362B3","Reserved alternate OR");
        check_illegal(x"040092E7","Reserved JALR funct3");
        check_illegal(x"0100B283","Reserved load width");
        check_illegal(x"0050B823","Reserved store width");
        check_illegal(x"00002463","Reserved branch funct3");
        check_illegal(x"00000000","Unallocated zero word");
        check(x"0330000F",0,0,"FENCE rw,rw");
        assert packet.is_fence='1' and packet.is_csr='0' and packet.has_dest='0' severity failure;
        check(x"033F8F8F",0,0,"FENCE reserved register fields ignored");
        assert packet.is_fence='1' and packet.is_csr='0' and packet.has_dest='0' and
            unsigned(packet.rd_arch)=0 severity failure;
        check_illegal(x"0000100F","Unimplemented FENCE.I");
        check_illegal(x"0000700F","Reserved MISC-MEM funct3");
        check_illegal(x"002081D3","Unimplemented FADD.S");
        check_illegal(x"0020A187","Unimplemented FLW");
        check_illegal(x"0030A027","Unimplemented FSW");
        check_illegal(x"003021F3","Unimplemented fcsr");
        check_illegal(x"002021F3","Unimplemented frm");
        check_illegal(x"001021F3","Unimplemented fflags");
        check_illegal(x"00000001","Unsupported compressed instruction");
        assert failures=0 report integer'image(failures) & " incorrect decoded integer controls" severity failure;
        report "[PASS] tb_talos_decode_operands 17 source-role and nineteen reserved or unsupported encoding cases";
        check_fp(x"D0008053",FPU_CVT_S_W,1,0,32,'1',"000");
        check_fp(x"D00100D3",FPU_CVT_S_W,2,0,33,'1',"000");
        check_fp(x"00100153",FPU_ADD,32,33,34,'1',"000");
        check_fp(x"08100153",FPU_SUB,32,33,34,'1',"000");
        check_fp(x"101001D3",FPU_MUL,32,33,35,'1',"000");
        check_fp(x"C0010353",FPU_CVT_W_S,34,0,6,'1',"000");
        check_fp(x"C0010053",FPU_CVT_W_S,34,0,0,'0',"000");
        check_fp(x"A0009453",FPU_FLT,33,32,8,'1',"000");
        check_fp(x"D004F253",FPU_CVT_S_W,9,0,36,'1',"111");
        check_fp(x"28100153",FPU_FMIN,32,33,34,'1',"000");
        check_fp(x"28101053",FPU_FMAX,32,33,32,'1',"000");
        check_fp(x"20100053",FPU_FSGNJ,32,33,32,'1',"000");
        check_fp(x"20009153",FPU_FSGNJN,33,32,34,'1',"000");
        check_fp(x"2020A1D3",FPU_FSGNJX,33,34,35,'1',"000");
        check_fp(x"E00002D3",FPU_FMV_X_W,32,0,5,'1',"000");
        check_fp(x"E0000053",FPU_FMV_X_W,32,0,0,'0',"000");
        check_fp(x"E00F9053",FPU_FCLASS,63,0,0,'0',"000");
        check_fp(x"E0011353",FPU_FCLASS,34,0,6,'1',"000");
        check_fp(x"F0000053",FPU_FMV_W_X,0,0,32,'1',"000");
        check_fp(x"F0028FD3",FPU_FMV_W_X,5,0,63,'1',"000");
        check_fp_illegal(x"20103153");
        check_fp_illegal(x"20107153");
        check_fp_illegal(x"E01002D3");
        check_fp_illegal(x"E01012D3");
        check_fp_illegal(x"E00022D3");
        check_fp_illegal(x"F0128053");
        check_fp_illegal(x"F0029053");
        check_fp_illegal(x"28102153");
        check_fp_illegal(x"28107153");
        check_fp_illegal(x"00105153");
        check_fp_illegal(x"D0208053");
        check_fp_illegal(x"C0208353");
        check_fp(x"D0108053",FPU_CVT_S_WU,1,0,32,'1',"000");
        check_fp(x"C0110353",FPU_CVT_WU_S,34,0,6,'1',"000");
        check_fp(x"C0110053",FPU_CVT_WU_S,34,0,0,'0',"000");
        check_fp(x"D014F253",FPU_CVT_S_WU,9,0,36,'1',"111");
        check_illegal(x"18100153","Unimplemented FDIV.S in default ISA");
        check_fp(x"18100153",FPU_DIV,32,33,34,'1',"000");
        check_fp(x"18107053",FPU_DIV,32,33,32,'1',"111");
        check_fp_illegal(x"18105153");
        check_fp_illegal(x"18106153");
        check_illegal(x"58000153","Unimplemented FSQRT.S in default ISA");
        check_fp(x"58000153",FPU_SQRT,32,0,34,'1',"000");
        check_fp(x"5800F053",FPU_SQRT,33,0,32,'1',"111");
        check_fp_illegal(x"58100153");
        check_fp_illegal(x"58005153");
        check_fp_illegal(x"58006153");
        check_fp(x"1820F043",FPU_FMADD,33,34,32,'1',"111",35);
        check_fp(x"1820F047",FPU_FMSUB,33,34,32,'1',"111",35);
        check_fp(x"1820F04B",FPU_FNMSUB,33,34,32,'1',"111",35);
        check_fp(x"1820F04F",FPU_FNMADD,33,34,32,'1',"111",35);
        check_fp(x"000001C3",FPU_FMADD,32,32,35,'1',"000",32);
        check_fp_illegal(x"1820D043");
        check_fp_illegal(x"1820E043");
        check_fp_illegal(x"1A208043");
        check_fp_illegal(x"1C208043");
        check_fp_illegal(x"1E208043");
        instr<=x"0020A187"; wait for 2 ns;
        assert packet.illegal_op='1' and fp_packet.illegal_op='0' and fp_packet.fp_mem='1' and
               fp_packet.fu_type=FU_MEM and fp_packet.mem_op=MEM_LW and
               unsigned(fp_packet.rs1_arch)=1 and unsigned(fp_packet.rd_arch)=35 and
               fp_packet.has_dest='1' severity failure;
        instr<=x"0030A027"; wait for 2 ns;
        assert packet.illegal_op='1' and fp_packet.illegal_op='0' and fp_packet.fp_mem='1' and
               fp_packet.mem_op=MEM_SW and unsigned(fp_packet.rs2_arch)=35 and
               unsigned(fp_packet.rs1_arch)=1 and fp_packet.has_dest='0' severity failure;
        check_fp_illegal(x"0020B187");
        instr<=x"003021F3"; wait for 2 ns;
        assert packet.illegal_op='1' and fp_packet.is_csr='1' and fp_packet.illegal_op='0' severity failure;
        fetch_bundle(0).valid<='1'; fetch_bundle(0).instr<=x"00300093";
        fetch_bundle(1).valid<='1'; fetch_bundle(1).instr<=x"00100153"; wait for 2 ns;
        assert pop_count=1 report "FP candidate in lane 1 must wait" severity failure;
        wait until rising_edge(clk); wait for 1 ns;
        assert decoded_bundle(0).valid='1' and decoded_bundle(1).valid='0' severity failure;
        fetch_bundle(0).instr<=x"00100153"; fetch_bundle(1).instr<=x"00300093"; wait for 2 ns;
        assert pop_count=1 report "FP candidate serializes lane 0" severity failure;
        wait until rising_edge(clk); wait for 1 ns;
        assert decoded_bundle(0).fu_type=FU_FPU and decoded_bundle(1).valid='0' severity failure;
        fetch_bundle(0).instr<=x"00300093"; fetch_bundle(1).instr<=x"18105153"; wait for 2 ns;
        assert pop_count=1 report "Illegal instruction must not enter exceptionless lane 1" severity failure;
        report "[PASS] experimental FP decoder register banks, rounding, illegal forms and lane arbitration";
        stop;
    end process;
end architecture;
