package Ddrc;

import RegIf::*;
import Ecc::*;
import DdrcRegs::*;

typedef struct {
  Bool ecc;
  Bool autoRef;
} DdrcCfg;

interface DfiPins;
  (* always_ready, result = "dfi_init_start" *)    method Bit#(1)  initStart;
  (* always_ready, result = "dfi_cs_n" *)          method Bit#(1)  csN;
  (* always_ready, result = "dfi_ras_n" *)         method Bit#(1)  rasN;
  (* always_ready, result = "dfi_cas_n" *)         method Bit#(1)  casN;
  (* always_ready, result = "dfi_we_n" *)          method Bit#(1)  weN;
  (* always_ready, result = "dfi_bank" *)          method Bit#(3)  bank;
  (* always_ready, result = "dfi_address" *)       method Bit#(14) address;
  (* always_ready, result = "dfi_wrdata_en" *)     method Bit#(1)  wrdataEn;
  (* always_ready, result = "dfi_wrdata" *)        method Bit#(32) wrdata;
  (* always_ready, result = "dfi_wrdata_mask" *)   method Bit#(4)  wrdataMask;
  (* always_ready, result = "dfi_wrdata_ecc" *)    method Bit#(7)  wrdataEcc;
  (* always_ready, result = "dfi_rddata_en" *)     method Bit#(1)  rddataEn;
  (* always_ready, always_enabled, prefix = "" *)
  method Action phy((* port = "dfi_init_complete" *) Bit#(1)  initComplete,
                    (* port = "dfi_rddata_valid" *)  Bit#(1)  rddataValid,
                    (* port = "dfi_rddata" *)        Bit#(32) rddata,
                    (* port = "dfi_rddata_ecc" *)    Bit#(7)  rddataEcc);
endinterface

interface DdrcIfc#(numeric type aw, numeric type dw,
                   numeric type rowBits, numeric type colBits, numeric type banks);
  interface RegIf#(aw, dw)     regs;
  interface RegTarget#(32, 32) mem;
  interface DfiPins            dfi;
  (* always_ready *) method Bool irq;
endinterface

typedef enum { DfiInit, Idle, ActWait, CmdIssue, WrWait, RdWait, RmwWait, PreWait, RefWait } DdrcSt
  deriving (Bits, Eq);

module mkDdrc#(DdrcCfg cfg)(DdrcIfc#(aw, dw, rowBits, colBits, banks))
    provisos (Mul#(TDiv#(dw, 8), 8, dw), Add#(_a, 8, aw),
              Add#(_b, 1, dw), Add#(_c, 2, dw), Add#(_d, 4, dw),
              Add#(_e, 8, dw), Add#(_f, 14, dw), Add#(_g, 16, dw), Add#(_h, 32, dw));

  DdrcRegsIfc#(aw, dw) r <- mkDdrcRegs(DdrcRegsCfg { ecc: cfg.ecc });

  Integer bkBits = (valueOf(banks) == 8) ? 3 : 2;
  Integer addrBits = 2 + valueOf(colBits) + valueOf(rowBits) + bkBits;
  Bit#(32) capMask = (addrBits >= 32) ? 32'hFFFF_FFFF : fromInteger((2 ** addrBits) - 1);

  Reg#(DdrcSt)      st       <- mkReg(DfiInit);
  Reg#(Bool)        initDone <- mkReg(False);
  Reg#(UInt#(8))    cnt      <- mkReg(0);
  Reg#(UInt#(16))   refTimer <- mkReg(0);
  Reg#(Bit#(14))    refCnt   <- mkReg(0);
  Reg#(RegReq#(32, 32)) reqR <- mkReg(unpack(0));
  Reg#(Bool)        ansV     <- mkReg(False);
  Reg#(RegRsp#(32)) ansR     <- mkReg(RegRsp { rdata: 0, err: False });

  Reg#(Bit#(4))     cmdR     <- mkReg(4'b0111);
  Reg#(Bit#(3))     bankR    <- mkReg(0);
  Reg#(Bit#(14))    addrR    <- mkReg(0);
  Reg#(Bit#(1))     wrEnR    <- mkReg(0);
  Reg#(Bit#(32))    wrDataR  <- mkReg(0);
  Reg#(Bit#(4))     wrMaskR  <- mkReg(4'hF);
  Reg#(Bit#(7))     wrEccR   <- mkReg(0);
  Reg#(Bit#(1))     rdEnR    <- mkReg(0);
  Reg#(Bool)        ueEv     <- mkReg(False);
  Reg#(Bool)        injPend[2] <- mkCReg(2, False);

  Wire#(Bit#(1))        phyInitDone <- mkBypassWire;
  Wire#(Bit#(1))        phyRdValid  <- mkBypassWire;
  Wire#(Bit#(32))       phyRdData   <- mkBypassWire;
  Wire#(Bit#(7))        phyRdEcc    <- mkBypassWire;
  Wire#(Bool)           takeV       <- mkDWire(False);
  Wire#(RegReq#(32, 32)) takeR      <- mkDWire(unpack(0));

  Bool canTake = initDone && st == Idle && !ansV && (r.ctrl_en == 1);

  function Bit#(3) bankOf(Bit#(32) a);
    Bit#(32) s = a >> (2 + valueOf(colBits) + valueOf(rowBits));
    return (valueOf(banks) == 8) ? s[2:0] : {1'b0, s[1:0]};
  endfunction

  function Bit#(14) rowOf(Bit#(32) a);
    Bit#(32) s = a >> (2 + valueOf(colBits));
    Bit#(14) m = (14'h3FFF >> (14 - valueOf(rowBits)));
    return truncate(s) & m;
  endfunction

  function Bit#(14) colOf(Bit#(32) a);
    Bit#(32) s = a >> 2;
    Bit#(14) m = (14'h3FFF >> (14 - valueOf(colBits)));
    return truncate(s) & m;
  endfunction

  function Bit#(7) parInj(Bit#(32) w);
    Bit#(39) cw = eccEncode32(w);
    Bit#(7)  m  = cfg.ecc ? ((r.ecc_inj == 2'd3) ? 7'h03 : ((r.ecc_inj == 2'd1) ? 7'h01 : 7'h00)) : 7'h00;
    return cw[38:32] ^ m;
  endfunction

  rule mark;
    if (r.irq_set_wr && r.irq_set_wr_val == 1) injPend[1] <= True;
  endrule

  rule show;
    r.sts_init_done_in(pack(initDone));
    r.sts_busy_in((st != Idle) ? 1 : 0);
    r.sts_ref_cnt_in(refCnt);
    if (ueEv) r.irq_sts_ue_set(1);
    if (injPend[0]) r.irq_sts_sw_int_set(1);
    r.arch_id_in(32'h0600_0027);
    r.cap_in({30'b0, pack(cfg.autoRef), pack(cfg.ecc)});
    r.version_in(32'h0003_0000);
  endrule

  rule step;
    DdrcSt    nst   = st;
    UInt#(8)  ncnt  = cnt;
    Bit#(4)   ncmd  = 4'b0111;
    Bit#(3)   nbk   = bankR;
    Bit#(14)  nad   = addrR;
    Bit#(1)   nwren = 0;
    Bit#(32)  nwrd  = wrDataR;
    Bit#(4)   nwrm  = wrMaskR;
    Bit#(7)   nwecc = wrEccR;
    Bit#(1)   nrden = 0;
    Bool      nans  = False;
    RegRsp#(32) nrsp = ansR;
    Bool      nueEv = False;
    UInt#(16) nrt   = (initDone && cfg.autoRef && r.ctrl_en == 1) ? ((refTimer == maxBound) ? refTimer : refTimer + 1) : 0;

    case (st)
      DfiInit: begin
        if (phyInitDone == 1) begin
          initDone <= True;
          nst = Idle;
        end
      end
      Idle: begin
        if (cfg.autoRef && r.ctrl_en == 1 && refTimer >= unpack(r.trefi)) begin
          ncmd = 4'b0001; // AUTO REFRESH
          nrt  = 0;
          refCnt <= refCnt + 1;
          ncnt = unpack(zeroExtend(r.timing_trfc));
          nst  = RefWait;
        end else if (takeV) begin
          if ((takeR.addr & ~capMask) != 0) begin
            nans = True;
            nrsp = RegRsp { rdata: 0, err: True };
          end else begin
            reqR <= takeR;
            ncmd = 4'b0011; // ACTIVE
            nbk  = bankOf(takeR.addr);
            nad  = rowOf(takeR.addr);
            ncnt = unpack(zeroExtend(r.timing_trcd));
            nst  = ActWait;
          end
        end
      end
      ActWait: begin
        if (cnt == 0) nst = CmdIssue;
        else ncnt = cnt - 1;
      end
      CmdIssue: begin
        nbk = bankOf(reqR.addr);
        nad = colOf(reqR.addr);
        if (reqR.write && (!cfg.ecc || r.ctrl_ecc_en == 0 || reqR.wstrb == 4'hF)) begin
          ncmd  = 4'b0100; // WRITE
          nwren = 1;
          nwrd  = reqR.wdata;
          nwrm  = ~reqR.wstrb;
          nwecc = (cfg.ecc && r.ctrl_ecc_en == 1) ? parInj(reqR.wdata) : 0;
          ncnt  = unpack(zeroExtend(r.timing_twl));
          nst   = WrWait;
        end else begin
          ncmd  = 4'b0101; // READ (also RMW first step when partial-strobe + ECC)
          nrden = 1;
          ncnt  = unpack(zeroExtend(r.timing_trl));
          nst   = (reqR.write) ? RmwWait : RdWait;
        end
      end
      RmwWait: begin
        if (phyRdValid == 1) begin
          match {.dec, .ce, .ue} = eccDecode32({phyRdEcc, phyRdData});
          if (ce) r.ecc_sts_ce_cnt_in(r.ecc_sts_ce_cnt + 1);
          if (ue) begin
            r.ecc_sts_ue_cnt_in(r.ecc_sts_ue_cnt + 1);
            nueEv = True;
          end
          Bit#(32) merged = applyStrb(dec, reqR.wdata, reqR.wstrb);
          ncmd  = 4'b0100; // WRITE merged
          nbk   = bankOf(reqR.addr);
          nad   = colOf(reqR.addr);
          nwren = 1;
          nwrd  = merged;
          nwrm  = 4'h0;
          nwecc = parInj(merged);
          ncnt  = unpack(zeroExtend(r.timing_twl));
          nst   = WrWait;
        end
      end
      WrWait: begin
        if (cnt == 0) begin
          nans = True;
          nrsp = RegRsp { rdata: 0, err: False };
          ncmd = 4'b0010; // PRECHARGE
          nad  = 14'h0400;
          ncnt = unpack(zeroExtend(r.timing_trp));
          nst  = PreWait;
        end else ncnt = cnt - 1;
      end
      RdWait: begin
        if (phyRdValid == 1) begin
          Bit#(32) rdat = phyRdData;
          Bool     rerr = False;
          if (cfg.ecc && r.ctrl_ecc_en == 1) begin
            match {.dec, .ce, .ue} = eccDecode32({phyRdEcc, phyRdData});
            rdat = dec;
            rerr = ue;
            if (ce) r.ecc_sts_ce_cnt_in(r.ecc_sts_ce_cnt + 1);
            if (ue) begin
              r.ecc_sts_ue_cnt_in(r.ecc_sts_ue_cnt + 1);
              nueEv = True;
            end
          end
          nans = True;
          nrsp = RegRsp { rdata: rdat, err: rerr };
          ncmd = 4'b0010; // PRECHARGE
          nad  = 14'h0400;
          ncnt = unpack(zeroExtend(r.timing_trp));
          nst  = PreWait;
        end
      end
      PreWait, RefWait: begin
        if (cnt == 0) nst = Idle;
        else ncnt = cnt - 1;
      end
    endcase

    st <= nst; cnt <= ncnt; refTimer <= nrt;
    cmdR <= ncmd; bankR <= nbk; addrR <= nad;
    wrEnR <= nwren; wrDataR <= nwrd; wrMaskR <= nwrm; wrEccR <= nwecc;
    rdEnR <= nrden;
    ansV <= nans; ansR <= nrsp;
    ueEv <= nueEv;
    injPend[0] <= False;
  endrule

  interface regs = r.regs;

  interface RegTarget mem;
    method Action req(Bool valid, RegReq#(32, 32) q);
      if (valid && canTake) begin
        takeV <= True;
        takeR <= q;
      end
    endmethod
    method Bool ready = canTake;
    method Bool rspValid = ansV;
    method RegRsp#(32) rsp = ansR;
  endinterface

  interface DfiPins dfi;
    method Bit#(1)  initStart  = (!initDone && r.ctrl_init_req == 1) ? 1 : 0;
    method Bit#(1)  csN        = cmdR[3];
    method Bit#(1)  rasN       = cmdR[2];
    method Bit#(1)  casN       = cmdR[1];
    method Bit#(1)  weN        = cmdR[0];
    method Bit#(3)  bank       = bankR;
    method Bit#(14) address    = addrR;
    method Bit#(1)  wrdataEn   = wrEnR;
    method Bit#(32) wrdata     = wrDataR;
    method Bit#(4)  wrdataMask = wrMaskR;
    method Bit#(7)  wrdataEcc  = wrEccR;
    method Bit#(1)  rddataEn   = rdEnR;
    method Action phy(Bit#(1) initComplete, Bit#(1) rddataValid, Bit#(32) rddata, Bit#(7) rddataEcc);
      phyInitDone <= initComplete;
      phyRdValid  <= rddataValid;
      phyRdData   <= rddata;
      phyRdEcc    <= rddataEcc;
    endmethod
  endinterface

  method Bool irq = (r.ctrl_irq_en == 1) && ((r.irq_sts_ue == 1) || (r.irq_sts_sw_int == 1));
endmodule

endpackage
