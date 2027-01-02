-- ==============================================================================
-- Talos: Synthesizable Dual-Issue Out-of-Order RISC-V Processor Core
-- Commit: Top-Level Integration (ROB, CSR Bank, Trap Controller)
-- Standard: VHDL-2008
-- ==============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.talos_pkg.all;

entity talos_commit_top is
    generic (ENABLE_FP_STATE : boolean := false);
    port (
        clk                 : in  std_logic;
        rst_n               : in  std_logic;
        flush               : in  std_logic;

        -- Allocation Interface from Dispatch
        alloc_val0          : in  std_logic;
        alloc_pc0           : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        alloc_rd_arch0      : in  std_logic_vector(ARCH_REG_BITS-1 downto 0);
        alloc_rd_phys0      : in  std_logic_vector(PHYS_REG_BITS-1 downto 0);
        alloc_old_phys0     : in  std_logic_vector(PHYS_REG_BITS-1 downto 0);
        alloc_has_dest0     : in  std_logic;
        alloc_is_fpu0       : in std_logic := '0';
        alloc_is_store0     : in  std_logic;
        alloc_is_branch0    : in  std_logic;
        alloc_is_jump0      : in  std_logic := '0';
        alloc_ckpt_id0      : in  std_logic_vector(CKPT_ID_BITS-1 downto 0);
        alloc_ras0          : in ras_update_t := RAS_UPDATE_ZERO;
        alloc_ghr0          : in std_logic_vector(9 downto 0) := (others=>'0');

        alloc_val1          : in  std_logic;
        alloc_pc1           : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        alloc_rd_arch1      : in  std_logic_vector(ARCH_REG_BITS-1 downto 0);
        alloc_rd_phys1      : in  std_logic_vector(PHYS_REG_BITS-1 downto 0);
        alloc_old_phys1     : in  std_logic_vector(PHYS_REG_BITS-1 downto 0);
        alloc_has_dest1     : in  std_logic;
        alloc_is_fpu1       : in std_logic := '0';
        alloc_is_store1     : in  std_logic;
        alloc_is_branch1    : in  std_logic;
        alloc_is_jump1      : in  std_logic := '0';
        alloc_ckpt_id1      : in  std_logic_vector(CKPT_ID_BITS-1 downto 0);
        alloc_ras1          : in ras_update_t := RAS_UPDATE_ZERO;
        alloc_ghr1          : in std_logic_vector(9 downto 0) := (others=>'0');

        rob_has_space1      : out std_logic;
        rob_has_space2      : out std_logic;
        alloc_idx0_out      : out std_logic_vector(ROB_INDEX_BITS-1 downto 0);
        alloc_idx1_out      : out std_logic_vector(ROB_INDEX_BITS-1 downto 0);
        rob_empty           : out std_logic := '0';
        commit_idx0         : out std_logic_vector(ROB_INDEX_BITS-1 downto 0) := (others => '0');
        commit_idx1         : out std_logic_vector(ROB_INDEX_BITS-1 downto 0) := (others => '0');

        -- CDB Completion Snooping
        cdb_bus             : in  cdb_bus_t;
        mem_fault_addr      : in std_logic_vector(ADDR_WIDTH-1 downto 0) := (others=>'0');
        instr_fault_addr    : in std_logic_vector(ADDR_WIDTH-1 downto 0) := (others=>'0');

        -- Branch Unit Resolution
        branch_resolved     : in  std_logic;
        branch_rob_idx      : in  std_logic_vector(ROB_INDEX_BITS-1 downto 0);
        branch_mispred      : in  std_logic;
        branch_actual_taken : in std_logic := '0';
        branch_target_pc    : in  std_logic_vector(ADDR_WIDTH-1 downto 0);
        branch_predict_target : in std_logic_vector(ADDR_WIDTH-1 downto 0) := (others=>'0');

        -- In-Order Retirement Interface to Free List & cRAT
        commit_val0         : out std_logic;
        commit_fp_flags0    : out std_logic_vector(4 downto 0) := (others => '0');
        commit_fp0          : out std_logic := '0';
        commit_rd_arch0     : out std_logic_vector(ARCH_REG_BITS-1 downto 0);
        commit_rd_phys0     : out std_logic_vector(PHYS_REG_BITS-1 downto 0);
        commit_old_phys0    : out std_logic_vector(PHYS_REG_BITS-1 downto 0);
        commit_is_store0    : out std_logic;
        commit_is_branch0   : out std_logic;
        commit_ckpt_id0     : out std_logic_vector(CKPT_ID_BITS-1 downto 0);
        commit_ras0         : out ras_update_t := RAS_UPDATE_ZERO;
        commit_btb0         : out btb_update_t := BTB_UPDATE_ZERO;
        commit_taken0       : out std_logic := '0';
        commit_pc0          : out std_logic_vector(ADDR_WIDTH-1 downto 0) := (others=>'0');
        commit_ghr0         : out std_logic_vector(9 downto 0) := (others=>'0');

        commit_val1         : out std_logic;
        commit_fp_flags1    : out std_logic_vector(4 downto 0) := (others => '0');
        commit_fp1          : out std_logic := '0';
        commit_rd_arch1     : out std_logic_vector(ARCH_REG_BITS-1 downto 0);
        commit_rd_phys1     : out std_logic_vector(PHYS_REG_BITS-1 downto 0);
        commit_old_phys1    : out std_logic_vector(PHYS_REG_BITS-1 downto 0);
        commit_is_store1    : out std_logic;
        commit_is_branch1   : out std_logic;
        commit_ckpt_id1     : out std_logic_vector(CKPT_ID_BITS-1 downto 0);
        commit_ras1         : out ras_update_t := RAS_UPDATE_ZERO;
        commit_btb1         : out btb_update_t := BTB_UPDATE_ZERO;
        commit_taken1       : out std_logic := '0';
        commit_pc1          : out std_logic_vector(ADDR_WIDTH-1 downto 0) := (others=>'0');
        commit_ghr1         : out std_logic_vector(9 downto 0) := (others=>'0');

        -- CSR Instruction Port
        csr_en              : in  std_logic;
        csr_addr            : in  std_logic_vector(11 downto 0);
        csr_wdata           : in  std_logic_vector(XLEN-1 downto 0);
        csr_op              : in  std_logic_vector(1 downto 0);
        csr_rdata           : out std_logic_vector(XLEN-1 downto 0);
        fp_active           : out std_logic := '0';
        fp_frm              : out std_logic_vector(2 downto 0) := (others=>'0');
        mret_val            : in  std_logic;

        -- Interrupt Lines
        ext_int             : in  std_logic;
        timer_int           : in  std_logic;
        sw_int              : in  std_logic;
        interrupt_safe      : in std_logic := '1';

        -- Front-End Pipeline Redirects
        trap_redirect_valid : out std_logic;
        trap_redirect_pc    : out std_logic_vector(ADDR_WIDTH-1 downto 0);
        branch_mispred_valid: out std_logic;
        branch_mispred_pc   : out std_logic_vector(ADDR_WIDTH-1 downto 0);
        branch_mispred_ckpt : out std_logic_vector(CKPT_ID_BITS-1 downto 0)
    );
end entity talos_commit_top;

architecture rtl of talos_commit_top is

    signal rob_trap_val   : std_logic;
    signal rob_trap_pc    : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal rob_trap_cause : std_logic_vector(4 downto 0);
    signal rob_trap_epc   : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal rob_trap_tval  : std_logic_vector(ADDR_WIDTH-1 downto 0);

    signal csr_int_pend   : std_logic;
    signal csr_ext_pend, csr_timer_pend, csr_sw_pend : std_logic;
    signal trap_interrupt : std_logic;
    signal architectural_next_pc : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal irq_eligible : std_logic;
    signal trap_vector    : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal mret_pc        : std_logic_vector(ADDR_WIDTH-1 downto 0);

    signal trap_fire_val  : std_logic;
    signal trap_fire_pc   : std_logic_vector(ADDR_WIDTH-1 downto 0);
    signal trap_fire_cau  : std_logic_vector(4 downto 0);
    signal trap_fire_tval : std_logic_vector(XLEN-1 downto 0);

begin

    irq_eligible <= csr_int_pend and interrupt_safe and not mret_val;

    -- 1. Reorder Buffer
    u_rob : entity work.talos_rob
        port map (
            clk                 => clk,
            rst_n               => rst_n,
            flush               => flush or trap_fire_val or mret_val,
            alloc_val0          => alloc_val0,
            alloc_pc0           => alloc_pc0,
            alloc_rd_arch0      => alloc_rd_arch0,
            alloc_rd_phys0      => alloc_rd_phys0,
            alloc_old_phys0     => alloc_old_phys0,
            alloc_has_dest0     => alloc_has_dest0,
            alloc_is_fpu0       => alloc_is_fpu0,
            alloc_is_store0     => alloc_is_store0,
            alloc_is_branch0    => alloc_is_branch0,
            alloc_is_jump0      => alloc_is_jump0,
            alloc_ckpt_id0      => alloc_ckpt_id0,
            alloc_ras0          => alloc_ras0,
            alloc_ghr0          => alloc_ghr0,
            alloc_val1          => alloc_val1,
            alloc_pc1           => alloc_pc1,
            alloc_rd_arch1      => alloc_rd_arch1,
            alloc_rd_phys1      => alloc_rd_phys1,
            alloc_old_phys1     => alloc_old_phys1,
            alloc_has_dest1     => alloc_has_dest1,
            alloc_is_fpu1       => alloc_is_fpu1,
            alloc_is_store1     => alloc_is_store1,
            alloc_is_branch1    => alloc_is_branch1,
            alloc_is_jump1      => alloc_is_jump1,
            alloc_ckpt_id1      => alloc_ckpt_id1,
            alloc_ras1          => alloc_ras1,
            alloc_ghr1          => alloc_ghr1,
            rob_has_space1      => rob_has_space1,
            rob_has_space2      => rob_has_space2,
            alloc_idx0_out      => alloc_idx0_out,
            alloc_idx1_out      => alloc_idx1_out,
            rob_empty           => rob_empty,
            commit_idx0         => commit_idx0,
            commit_idx1         => commit_idx1,
            cdb_bus             => cdb_bus,
            mem_fault_addr      => mem_fault_addr,
            instr_fault_addr    => instr_fault_addr,
            branch_resolved     => branch_resolved,
            branch_rob_idx      => branch_rob_idx,
            branch_mispred      => branch_mispred,
            branch_actual_taken => branch_actual_taken,
            branch_target_pc    => branch_target_pc,
            branch_predict_target => branch_predict_target,
            commit_val0         => commit_val0,
            commit_fp_flags0    => commit_fp_flags0,
            commit_fp0          => commit_fp0,
            commit_rd_arch0     => commit_rd_arch0,
            commit_rd_phys0     => commit_rd_phys0,
            commit_old_phys0    => commit_old_phys0,
            commit_is_store0    => commit_is_store0,
            commit_is_branch0   => commit_is_branch0,
            commit_ckpt_id0     => commit_ckpt_id0,
            commit_ras0         => commit_ras0,
            commit_btb0         => commit_btb0,
            commit_taken0       => commit_taken0,
            commit_pc0          => commit_pc0,
            commit_ghr0         => commit_ghr0,
            commit_val1         => commit_val1,
            commit_fp_flags1    => commit_fp_flags1,
            commit_fp1          => commit_fp1,
            commit_rd_arch1     => commit_rd_arch1,
            commit_rd_phys1     => commit_rd_phys1,
            commit_old_phys1    => commit_old_phys1,
            commit_is_store1    => commit_is_store1,
            commit_is_branch1   => commit_is_branch1,
            commit_ckpt_id1     => commit_ckpt_id1,
            commit_ras1         => commit_ras1,
            commit_btb1         => commit_btb1,
            commit_taken1       => commit_taken1,
            commit_pc1          => commit_pc1,
            commit_ghr1         => commit_ghr1,
            trap_val            => rob_trap_val,
            trap_pc             => rob_trap_pc,
            trap_cause          => rob_trap_cause,
            trap_epc            => rob_trap_epc,
            trap_tval           => rob_trap_tval,
            mispred_val         => branch_mispred_valid,
            mispred_pc          => branch_mispred_pc,
            mispred_ckpt_id     => branch_mispred_ckpt,
            arch_redirect_valid => trap_redirect_valid,
            arch_redirect_pc    => trap_redirect_pc,
            arch_next_pc        => architectural_next_pc
        );

    -- 2. Trap Controller
    u_trap_ctrl : entity work.talos_trap_ctrl
        port map (
            rob_trap_val    => rob_trap_val,
            rob_trap_cause  => rob_trap_cause,
            rob_trap_pc     => rob_trap_epc,
            rob_trap_tval   => rob_trap_tval,
            csr_int_pending => irq_eligible,
            irq_resume_pc   => architectural_next_pc,
            ext_int         => csr_ext_pend,
            timer_int       => csr_timer_pend,
            sw_int          => csr_sw_pend,
            trap_fire_val   => trap_fire_val,
            trap_fire_pc    => trap_fire_pc,
            trap_fire_cause => trap_fire_cau,
            trap_fire_tval  => trap_fire_tval,
            is_interrupt    => trap_interrupt
        );

    -- 3. CSR Bank
    u_csr : entity work.talos_csr
        generic map (ENABLE_FP_STATE => ENABLE_FP_STATE)
        port map (
            clk          => clk,
            rst_n        => rst_n,
            retire0      => commit_val0,
            retire_fp0   => commit_fp0 or commit_rd_arch0(5),
            retire_flags0 => commit_fp_flags0,
            retire1      => commit_val1,
            retire_fp1   => commit_fp1 or commit_rd_arch1(5),
            retire_flags1 => commit_fp_flags1,
            csr_en       => csr_en,
            csr_addr     => csr_addr,
            csr_wdata    => csr_wdata,
            csr_op       => csr_op,
            csr_rdata    => csr_rdata,
            fp_active    => fp_active,
            fp_frm       => fp_frm,
            trap_in_val  => trap_fire_val,
            trap_in_pc   => trap_fire_pc,
            trap_in_cau  => trap_fire_cau,
            trap_in_interrupt => trap_interrupt,
            trap_in_tval => trap_fire_tval,
            mret_val     => mret_val,
            mret_pc      => mret_pc,
            ext_int      => ext_int,
            timer_int    => timer_int,
            sw_int       => sw_int,
            trap_vector  => trap_vector,
            int_pending  => csr_int_pend,
            ext_pending => csr_ext_pend,
            timer_pending => csr_timer_pend,
            sw_pending => csr_sw_pend
        );

    -- Redirect arbitration: MRET or Trap
    process(mret_val, mret_pc, trap_fire_val, trap_vector)
    begin
        if mret_val = '1' then
            trap_redirect_valid <= '1';
            trap_redirect_pc    <= mret_pc;
        elsif trap_fire_val = '1' then
            trap_redirect_valid <= '1';
            trap_redirect_pc    <= trap_vector;
        else
            trap_redirect_valid <= '0';
            trap_redirect_pc    <= (others => '0');
        end if;
    end process;

end architecture rtl;
