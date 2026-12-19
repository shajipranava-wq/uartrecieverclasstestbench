interface uart#(parameter DBIT=8, SB_TICK=16, DVSR=163, DVSR_BIT=8)(input logic clk);
logic reset;
logic [7:0] w_data;
logic [7:0] r_data;
logic rx;
logic tx;
logic rd_uart;
logic wr_uart;
logic tx_full;
logic rx_empty;
endinterface
typedef enum logic[3:0]{
	SLOW,
	VERY_SLOW,
	FAST,
	VERY_FAST,
	GLITCHED,
	BAD_STOP,
	NONE
	} errortype_t;
class packet;
	rand logic [7:0] data;
	rand errortype_t errortypes;
	rand int bit_clk;
	constraint c_clk{
		(errortypes==FAST) -> bit_clk inside {[2342:2607]};
		(errortypes==VERY_FAST) -> bit_clk inside {1304};
		(errortypes==SLOW) -> bit_clk inside {[2609:2869]};
		(errortypes==VERY_SLOW) -> bit_clk inside {5216};
		(errortypes==GLITCHED||errortypes==BAD_STOP||errortypes==NONE) -> bit_clk inside {2608};
		}
	rand int glitched_bit;
	constraint c_bit{(errortypes==GLITCHED) -> glitched_bit inside {[0:7]};}
	rand logic backtoback;
	constraint c_backtoback{backtoback dist {1:=1, 0:=99};}
endclass
class packet2;
	logic [7:0] data;
endclass
class generator;
	mailbox #(packet) mbxd;
	mailbox #(packet) mbxs;
	function new(mailbox #(packet) md, mailbox #(packet) ms);
		mbxd=md;
		mbxs=ms;
	endfunction
	task run();
		packet p;
		repeat(1000) begin
		p=new();
		void'(p.randomize()with {
		backtoback == '0;
		(errortypes inside {VERY_SLOW});
		});
		mbxd.put(p);
		mbxs.put(p);
		end
	endtask
endclass
class driver;
    int wait_cycles;
	mailbox #(packet) mbxd;
	virtual uart vif;
	function new(mailbox #(packet) md, virtual uart v);
		mbxd=md;
		vif=v;
	endfunction
	task run();
		packet p;
		localparam int TICK = 163;
		localparam int SLOT = 26080;
			int pre=7*TICK;
			int flip=TICK;
			int post;
			int frame, slot;
		vif.rx='1;
		repeat(1000) begin
		mbxd.get(p);
		post = p.bit_clk-pre-flip;
		vif.rx='0;
		repeat (p.bit_clk) @(negedge vif.clk);
		if(p.errortypes==GLITCHED)begin
			for(int k=0; k<p.glitched_bit; k++)begin
				vif.rx=p.data[k];
				repeat (p.bit_clk) @(negedge vif.clk);
				end 
				vif.rx=p.data[p.glitched_bit];
				repeat(pre) @(negedge vif.clk);
				vif.rx=~p.data[p.glitched_bit];
				repeat(flip) @(negedge vif.clk);
				vif.rx=p.data[p.glitched_bit];
				repeat(post) @(negedge vif.clk);
			for(int k=p.glitched_bit+1; k<8; k++) begin
				vif.rx=p.data[k];
				repeat (p.bit_clk) @(negedge vif.clk);
				end
		end else begin
		for (int k=0; k<8; k++) begin
		vif.rx=p.data[k];
		repeat (p.bit_clk) @(negedge vif.clk);
		end
		end
		if(p.errortypes==BAD_STOP) begin
			vif.rx='0;
		repeat (p.bit_clk-163) @(negedge vif.clk);
			vif.rx='1;
		repeat(163) @(negedge vif.clk);
		end else begin
			vif.rx='1;
			repeat (p.bit_clk) @(negedge vif.clk);
		end
		if(!p.backtoback)begin
		frame = 10 * p.bit_clk;
		wait_cycles = SLOT - frame;
		for (int i = 2; wait_cycles <= 0; i++) begin
		wait_cycles = (i * SLOT) - frame;
		end
		repeat (wait_cycles) @(negedge vif.clk);
	end
	end
endtask
endclass
class monitor;
    int count;
	mailbox #(packet2) mbx;
	virtual uart vif;
	function new(mailbox #(packet2) m, virtual uart v);
    mbx=m;
    vif=v;
  endfunction
  task run();
		packet2 p;
		vif.rd_uart='0;
		forever begin
		p=new();
		if(vif.rx_empty==0) begin
			p.data=vif.r_data;
			vif.rd_uart='1;
			@(negedge vif.clk);
			vif.rd_uart = 0;
			mbx.put(p);
			count++;
		end
		else @(negedge vif.clk) begin
			continue;
		end
		end
	endtask
endclass

class scoreboard;
  mailbox #(packet)  mbxs;
  mailbox #(packet2) mbxm;
	
	function new(mailbox #(packet) ms, mailbox #(packet2) mm);
		mbxs = ms;
		mbxm = mm;
	endfunction
  int total_cnt[int];
  int clean_cnt[int];

  typedef enum {CLEAN, FLAGGED, GARBAGE} result_t;

  function result_t classify(packet p, packet2 p2);
    if (p2.data == p.data)               return CLEAN;
    if (p2.data inside {8'hFF, 8'hFE})   return FLAGGED;
    return GARBAGE;
  endfunction

  task run();
    packet p; packet2 p2;
    repeat(1000) begin
      mbxs.get(p);
      mbxm.get(p2);
      $display("data_fed: %d data_recieved: %d errortype: %s bit_clk: %d",p.data, p2.data, p.errortypes.name(), p.bit_clk);
      total_cnt[p.bit_clk] += 1;
      clean_cnt[p.bit_clk] += (classify(p, p2) == CLEAN);
    end
  endtask

  function void report();
    foreach (total_cnt[k])
      $display("bit_clk %0d: %0d of %0d clean", k, clean_cnt[k], total_cnt[k]);
  endfunction
endclass

class env;
	generator gen;
	driver drv;
	monitor mon;
	scoreboard sb;
	mailbox #(packet) mbxs, mbxd;
	mailbox #(packet2) mbxm;
	
	virtual uart vif;
	function new(virtual uart v);
		vif=v;
		mbxd=new();
		mbxs=new();
		mbxm=new();
		gen=new(mbxd, mbxs);
      drv=new(mbxd, vif);
      mon=new(mbxm, vif);
      sb=new(mbxs, mbxm);
	endfunction
	
	  task run();
    fork
      gen.run();
      drv.run();
      mon.run();
    join_none
		sb.run();
  endtask
endclass
module tb_top;
	logic clk=0;
	always #5 clk=~clk;
	
	uart u(clk);
	
	top_module dut(
    .clk(clk),
    .reset(u.reset),
    .rd_uart(u.rd_uart),
    .wr_uart(u.wr_uart),
    .rx(u.rx),
    .w_data(u.w_data),
    .tx_full(u.tx_full),
    .rx_empty(u.rx_empty),
    .r_data(u.r_data),
    .tx(u.tx)
  );
  
  env e;

  initial begin
    u.reset   = 1;
    u.wr_uart = 0;
    u.w_data  = 0;
    repeat (5) @(negedge clk);
    u.reset = 0;
    e = new(u);
    e.run();
    e.sb.report();
    repeat (1000*26080) @(negedge clk);
    $display("sent=1000 monitor_got=%0d", e.mon.count);
	 $finish;
  end
endmodule