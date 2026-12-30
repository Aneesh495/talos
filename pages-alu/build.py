from pathlib import Path
import json, re, shutil, subprocess, tempfile

root=Path(__file__).resolve().parents[1]
out=root/"build-demo";out.mkdir(exist_ok=True)
ops=("ADD","SUB","SLL","SLT","SLTU","XOR","SRL","SRA","OR","AND","LUI","AUIPC")
vectors=[
 ("Small integers",15,27,0x1000,0x2000),
 ("Equal operands",100,100,0x0,0x0),
 ("Wraparound",0xFFFFFFFF,1,0xFFFFFFFC,8),
 ("Signed minimum",0x80000000,2,0x80001000,0x2000),
 ("Signed comparison",0xFFFFFFF6,5,0,0xFF000000),
 ("Shift boundary",0x80000001,31,0x1,0xFFFFFFFE),
 ("Masked shift",0x12345678,33,0x7FFFFFFF,1),
 ("Alternating bits",0x00FF00FF,0x0F0F0F0F,0xABC00000,0x01200000),
]
MASK=(1<<32)-1
def signed(x):return x if x<1<<31 else x-(1<<32)
def expected(op,a,b,pc,imm):
    return {"ADD":lambda:a+b,"SUB":lambda:a-b,"SLL":lambda:a<<(b&31),"SLT":lambda:int(signed(a)<signed(b)),"SLTU":lambda:int(a<b),"XOR":lambda:a^b,"SRL":lambda:a>>(b&31),"SRA":lambda:signed(a)>>(b&31),"OR":lambda:a|b,"AND":lambda:a&b,"LUI":lambda:imm,"AUIPC":lambda:pc+imm}[op]()&MASK
def hx(x):return f'{x&MASK:08X}'
rows=[];body=[]
for op in ops:
    for i,(label,a,b,pc,imm) in enumerate(vectors):
        want=expected(op,a,b,pc,imm);flag=int(want==0)
        rows.append(dict(op=op,scenario=i,label=label,a=hx(a),b=hx(b),pc=hx(pc),imm=hx(imm),want=hx(want),zero=flag))
        body.extend([f'alu_op <= ALU_{op}; a <= x"{hx(a)}"; b <= x"{hx(b)}"; pc <= x"{hx(pc)}"; imm <= x"{hx(imm)}"; wait for 10 ns;',
                     f'assert res = x"{hx(want)}" and zero = \'{flag}\' report "incorrect ALU case {op}/{i}" severity failure;',
                     f'report "RECEIPT|{op}|{i}|" & to_hstring(res) & "|" & std_logic\'image(zero);'])
bench="""library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.talos_pkg.all;
entity tb_pages_alu is end entity;
architecture sim of tb_pages_alu is
 signal alu_op: alu_op_t := ALU_ADD;
 signal a,b,pc,imm,res: std_logic_vector(31 downto 0) := (others=>'0');
 signal zero: std_logic;
begin
 dut: entity work.talos_alu port map(alu_op,a,b,pc,imm,res,zero);
 process begin
 """+"\n".join(body)+"""
 wait; end process;
end architecture;
"""
with tempfile.TemporaryDirectory(prefix="talos-alu-") as tmp:
    work=Path(tmp)
    tb=work/"tb_pages_alu.vhd";tb.write_text(bench)
    nvc=["nvc","--std=2008",f"--work=work:{work/'work'}"]
    subprocess.run([*nvc,"-a",str(root/"rtl/pkg/talos_pkg.vhd"),str(root/"rtl/exec/talos_alu.vhd"),str(tb)],check=True)
    subprocess.run([*nvc,"-e","tb_pages_alu"],check=True)
    done=subprocess.run([*nvc,"-r","--stop-time=2us","tb_pages_alu"],capture_output=True,text=True,check=True)
    found=re.findall(r"RECEIPT\|([A-Z]+)\|(\d+)\|([0-9A-Fa-f]{8})\|'([01])'",done.stdout+"\n"+done.stderr)
    assert len(found)==len(rows)==96
    for row,(op,i,result,zero) in zip(rows,found,strict=True):
        assert (op,int(i),result.upper(),int(zero))==(row["op"],row["scenario"],row["want"],row["zero"])
        row["native"]=result.upper()
        del row["want"]
(out/"native.json").write_text(json.dumps(rows),encoding="utf-8")
for name in ["index.html","style.css","app.mjs"]:shutil.copy(root/"pages-alu"/name,out/name)
print("96 actual original VHDL ALU cases verified against independent exact arithmetic and zero flags.")
