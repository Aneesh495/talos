library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.talos_pkg.all;

entity tb_talos_decode_operands is end entity;
architecture sim of tb_talos_decode_operands is
    signal instr : std_logic_vector(31 downto 0) := (others=>'0');
    signal packet : decode_pkt_t;
begin
    decoder : entity work.talos_decoder port map(
        instr_valid=>'1',pc=>x"80000000",instr=>instr,
        pred_taken=>'0',pred_target=>(others=>'0'),dec_pkt=>packet);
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
        stop;
    end process;
end architecture;
