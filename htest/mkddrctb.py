"""ddrc 的行为测试台：DFI PHY + 多 Bank DRAM 模型（DFI 初始化握手、时序间隔、字节选通写读、自动刷新、Hsiao ECC SBE/DBE、IRQ_SET）。"""
import json
import pathlib
import sys

out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".")
out.mkdir(parents=True, exist_ok=True)
cfg = json.loads(sys.argv[2]) if len(sys.argv) > 2 else {}
label = cfg.get("label", "")
k = cfg.get("knobs", {})
rb = int(k.get("rowBits", 13))
cb = int(k.get("colBits", 10))
banks = int(k.get("banks", 8))
ecc = bool(k.get("ecc", False))
auto_ref = bool(k.get("autoRef", True))
cap_val = (int(auto_ref) << 1) | int(ecc)
cap_bytes = 1 << (2 + cb + rb + (3 if banks == 8 else 2))

txt = f'''package Ddrc{label}Tb;

import Vector::*;
import StmtFSM::*;
import RegIf::*;
import Ddrc::*;

(* synthesize *)
module mkDdrc{label}Tb(Empty);
  DdrcIfc#(8, 32, {rb}, {cb}, {banks}) dut <- mkDdrc(DdrcCfg {{
    ecc: {str(ecc).title()},
    autoRef: {str(auto_ref).title()}
  }});

  // DFI PHY + DRAM behavioral model
  Reg#(UInt#(4))  initCnt  <- mkReg(0);
  Reg#(Bool)      initDone <- mkReg(False);
  Vector#(8, Reg#(Bit#(14))) activeRow <- replicateM(mkReg(0));
  Vector#(8, Reg#(Bool))     rowOpen   <- replicateM(mkReg(False));
  Vector#(16, Reg#(Maybe#(Tuple2#(Bit#(28), Bit#(39))))) memStore <- replicateM(mkReg(tagged Invalid));
  Reg#(UInt#(4))  nextSlot <- mkReg(0);
  Reg#(Bit#(1))   rdPipeV0 <- mkReg(0);
  Reg#(Bit#(1))   rdPipeV1 <- mkReg(0);
  Reg#(Bit#(39))  rdPipeD0 <- mkReg(0);
  Reg#(Bit#(39))  rdPipeD1 <- mkReg(0);
  Reg#(UInt#(16)) refSeen  <- mkReg(0);
  Reg#(Bool)      phyBad   <- mkReg(False);

  function Maybe#(UInt#(4)) findSlot(Bit#(28) key);
    Maybe#(UInt#(4)) f = tagged Invalid;
    for (Integer i = 0; i < 16; i = i + 1)
      if (memStore[i] matches tagged Valid {{.k, .v}} &&& k == key) f = tagged Valid fromInteger(i);
    return f;
  endfunction

  rule dfi_phy;
    if (!initDone) begin
      if (dut.dfi.initStart == 1) begin
        if (initCnt == 4) initDone <= True;
        else initCnt <= initCnt + 1;
      end
    end

    Bit#(4) c = {{dut.dfi.csN, dut.dfi.rasN, dut.dfi.casN, dut.dfi.weN}};
    Bit#(3) bk = dut.dfi.bank;
    Bit#(14) ad = dut.dfi.address;
    Bit#(1)  nrv = 0;
    Bit#(39) nrd = 0;

    case (c)
      4'b0011: begin // ACTIVE
        rowOpen[bk]   <= True;
        activeRow[bk] <= ad;
      end
      4'b0010: begin // PRECHARGE
        if (ad[10] == 1) begin
          for (Integer i = 0; i < 8; i = i + 1) rowOpen[i] <= False;
        end else rowOpen[bk] <= False;
      end
      4'b0001: begin // AUTO REFRESH
        refSeen <= refSeen + 1;
      end
      4'b0100: begin // WRITE
        if (!rowOpen[bk]) phyBad <= True;
        Bit#(28) key = {{bk, activeRow[bk], ad[10:0]}};
        Maybe#(UInt#(4)) ix = findSlot(key);
        Bit#(39) old = isValid(ix) ? tpl_2(fromMaybe(?, memStore[fromMaybe(0, ix)])) : 39'h0;
        Bit#(32) oldD = old[31:0];
        Bit#(4)  m = dut.dfi.wrdataMask;
        Bit#(32) w = dut.dfi.wrdata;
        Bit#(32) nv = {{m[3] == 1 ? oldD[31:24] : w[31:24],
                       m[2] == 1 ? oldD[23:16] : w[23:16],
                       m[1] == 1 ? oldD[15:8]  : w[15:8],
                       m[0] == 1 ? oldD[7:0]   : w[7:0]}};
        Bit#(39) packedW = {{dut.dfi.wrdataEcc, nv}};
        memStore[fromMaybe(nextSlot, ix)] <= tagged Valid tuple2(key, packedW);
        if (!isValid(ix)) nextSlot <= nextSlot + 1;
      end
      4'b0101: begin // READ
        if (!rowOpen[bk]) phyBad <= True;
        Bit#(28) key = {{bk, activeRow[bk], ad[10:0]}};
        Maybe#(UInt#(4)) ix = findSlot(key);
        nrv = 1;
        nrd = isValid(ix) ? tpl_2(fromMaybe(?, memStore[fromMaybe(0, ix)])) : 39'h0;
      end
    endcase

    rdPipeV0 <= nrv;
    rdPipeV1 <= rdPipeV0;
    rdPipeD0 <= nrd;
    rdPipeD1 <= rdPipeD0;

    dut.dfi.phy(pack(initDone), rdPipeV1, rdPipeD1[31:0], rdPipeD1[38:32]);
  endrule

  Reg#(Bool)            hold[2] <- mkCReg(2, False);
  Reg#(Bool)            got[2]  <- mkCReg(2, False);
  Reg#(RegReq#(32, 32)) mq      <- mkReg(unpack(0));
  Reg#(RegRsp#(32))     mrsp    <- mkReg(unpack(0));
  Reg#(Bit#(32))        rv      <- mkReg(0);
  Reg#(Bool)            bad     <- mkReg(False);
  Reg#(Bit#(32))        cyc     <- mkReg(0);

  rule drive_mem;
    dut.mem.req(hold[0] && !dut.mem.rspValid, mq);
  endrule

  rule take_mem (hold[0] && dut.mem.rspValid);
    mrsp    <= dut.mem.rsp;
    hold[0] <= False;
    got[0]  <= True;
  endrule

  function Stmt xfer(Bit#(32) a, Bool w, Bit#(32) d, Bit#(4) s) = seq
    action
      mq      <= RegReq {{ addr: a, write: w, wdata: d, wstrb: s }};
      hold[1] <= True;
      got[1]  <= False;
    endaction
    await(got[1]);
  endseq;

  function Action wr(Bit#(8) a, Bit#(32) v) = action
    let _ <- dut.regs.access(RegReq {{ addr: a, write: True, wdata: v, wstrb: 4'hF }});
  endaction;
  function Action rd(Bit#(8) a) = action
    let x <- dut.regs.access(RegReq {{ addr: a, write: False, wdata: 0, wstrb: 4'hF }});
    rv <= x.rdata;
  endaction;
  function Action chk(String what, Bit#(32) gotv, Bit#(32) want) = action
    if (gotv != want) begin
      $display("FAIL %s: got %08h want %08h", what, gotv, want);
      bad <= True;
    end
  endaction;

  Stmt test = seq
    rd(8'hF4); chk("arch_id", rv, 32'h0600_0027);
    rd(8'hF8); chk("cap", rv, 32'h{cap_val:08X});
    rd(8'hFC); chk("version", rv, 32'h0003_0000);

    await(dut.mem.ready);
    rd(8'h0C); chk("init_done", rv & 1, 1);

    // Enable IRQ
    wr(8'h00, 32'h0000_000F);

    // Write & read bank 0 and bank {banks - 1} with byte strobes
    xfer(32'h0000_0000, True, 32'h1122_3344, 4'hF);
    xfer(32'h0000_0000, True, 32'hAA00_BB00, 4'b1010);
    xfer(32'h0000_0000, False, 0, 4'hF);
    chk("bank0 masked rw", mrsp.rdata, 32'hAA22_BB44);

    xfer(32'h{(banks - 1) << (2 + cb + rb):08X}, True, 32'hDEAD_BEEF, 4'hF);
    xfer(32'h{(banks - 1) << (2 + cb + rb):08X}, False, 0, 4'hF);
    chk("top bank rw", mrsp.rdata, 32'hDEAD_BEEF);

    // OOB check
    xfer(32'h{cap_bytes:08X}, False, 0, 4'hF);
    chk("oob err", zeroExtend(pack(mrsp.err)), 1);

    // ECC SBE/DBE test
    if ({str(ecc).title()}) seq
      wr(8'h14, 1);
      xfer(32'h0000_0004, True, 32'hCAFE_1234, 4'hF);
      wr(8'h14, 0);
      xfer(32'h0000_0004, False, 0, 4'hF);
      chk("ecc sbe data", mrsp.rdata, 32'hCAFE_1234);
      chk("ecc sbe no err", zeroExtend(pack(mrsp.err)), 0);
      rd(8'h10); chk("ecc ce_cnt", rv & 32'h0000_FFFF, 1);

      wr(8'h14, 3);
      xfer(32'h0000_0008, True, 32'h5566_7788, 4'hF);
      wr(8'h14, 0);
      xfer(32'h0000_0008, False, 0, 4'hF);
      chk("ecc dbe err", zeroExtend(pack(mrsp.err)), 1);
      rd(8'h10); chk("ecc ue_cnt", rv >> 16, 1);
      chk("ecc ue irq", zeroExtend(pack(dut.irq)), 1);
      wr(8'h18, 1);
    endseq

    // Auto-refresh check
    if ({str(auto_ref).title()}) seq
      wr(8'h08, 32'h0000_0020);
      delay(80);
      rd(8'h0C);
      action if ((rv >> 2) == 0) begin
        $display("FAIL autoRef ref_cnt=0");
        bad <= True;
      end endaction
    endseq

    // IRQ_SET test
    wr(8'h18, 3);
    chk("irq low", zeroExtend(pack(dut.irq)), 0);
    wr(8'h1C, 1);
    delay(1);
    chk("irq high", zeroExtend(pack(dut.irq)), 1);
    wr(8'h18, 2);
    chk("irq cleared", zeroExtend(pack(dut.irq)), 0);
  endseq;

  FSM fsm <- mkFSM(test);
  Reg#(Bool) started <- mkReg(False);

  rule go (!started);
    started <= True;
    fsm.start;
  endrule

  rule tick;
    cyc <= cyc + 1;
    if (cyc > 200000) begin
      $display("TIMEOUT");
      $finish(1);
    end
  endrule

  rule fin (started && fsm.done);
    if (bad || phyBad) $display("FAILED");
    else $display("PASS ddrc rb={rb} cb={cb} banks={banks} ecc={ecc} autoRef={auto_ref}");
    $finish((bad || phyBad) ? 1 : 0);
  endrule
endmodule

endpackage
'''
(out / f"Ddrc{label}Tb.bsv").write_text(txt, encoding="utf-8")
print(f"  ddrc 行为测试台就位：rb={rb} cb={cb} banks={banks} ecc={ecc} autoRef={auto_ref}")
