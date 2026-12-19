module top_module#
(parameter DBIT=8, SB_TICK=16, DVSR=163, DVSR_BIT=8)
(
input logic reset,
input logic clk,
input logic [7:0] w_data,
output logic [7:0] r_data,
input logic rx,
output logic tx,
input logic rd_uart,
input logic wr_uart,
output logic tx_full,
output logic rx_empty
);

logic tick, rx_done_tick, tx_done_tick;
logic tx_empty, tx_fifo_not_empty;
logic [7:0] tx_fifo_out, rx_data_out;
	baudrategenerator#(.N(DVSR)) baudrategen (.clk(clk),.reset(reset), .tick(tick));
	UART_Reciever#(.DBIT(DBIT), .SB_TICK(SB_TICK)) uart_rx(.rx(rx), .s_tick(tick), .clk(clk), .reset(reset), .rx_done_tick(rx_done_tick), .dout(rx_data_out));
	fifo #(.W(8)) rx_fifo (.clk(clk), .reset(reset), .rd(rd_uart), .wr(rx_done_tick), .w_data(rx_data_out), .empty(rx_empty), .full(), .r_data(r_data));
	fifo #(.W(8)) tx_fifo (.clk(clk), .reset(reset), .rd(tx_done_tick), .wr(wr_uart), .w_data(w_data), .empty(tx_empty), .full(tx_full), .r_data(tx_fifo_out));
	UART_Transmitter#(.DBIT(DBIT), .SB_TICK(SB_TICK)) uart_tx(.tx(tx), .tx_start(tx_fifo_not_empty), .s_tick(tick), .clk(clk), .reset(reset), .tx_done_tick(tx_done_tick), .din(tx_fifo_out));
assign tx_fifo_not_empty=~tx_empty;
endmodule
module baudrategenerator#(
parameter N=163)
(input logic clk,
input logic reset,
output logic tick
);
logic [7:0] counter=0;
	always_ff @(posedge clk)begin
		if(reset)begin
			tick<='0;
			counter<='0;
		end else if(counter==N-1)begin
			tick<='1;
			counter<='0;
		end else begin
			counter<=counter+1;
			tick<='0;
		end
	end
endmodule
module UART_Reciever#
(parameter DBIT=8, SB_TICK=16)(
input logic rx,
input logic s_tick,
input logic clk,
input logic reset,
output logic rx_done_tick,
output logic [7:0] dout
);
logic [1:0] c, c_next;
logic [3:0] s, s_next;	
logic [2:0] n, n_next;
logic [7:0] b, b_next;
logic [1:0] i=0;
logic [1:0] i_next;
typedef enum logic[1:0]{
	idle,
	start,
	data,
	stop
} state_t;
state_t next_state, state;
always_ff @(posedge clk)begin
	if(reset)begin
		state<=idle;
		s<='0;
		n<='0;
		b<='0;
		i<=0;
		c<=0;
	end else begin
		state<=next_state;
		s<=s_next;
		n<=n_next;
		b<=b_next;
		i<=i_next;
		c<=c_next;
	end
end
//logic now//
always_comb begin
rx_done_tick='0;
next_state=state;
s_next=s;
b_next=b;
n_next=n;
i_next=i;
c_next=c;
case (state)
	idle: begin
	b_next='0;
		if(rx==0)begin
			next_state=start;
			s_next='0;
		end else begin
			next_state=idle;
		end
	end
	start: begin
		if(s_tick==0)begin
			next_state=start;
		end else begin
			if(s!=7)begin
				s_next=s+1;
				next_state=start;
			end else if(rx == 0 && s==7) begin 
			    s_next='0; 
			    n_next='0; 
			    next_state=data; 
			end else begin
            s_next = '0;
            next_state = idle;   
        end
		end
	end
	data: begin
		i_next=i;
		if(s_tick==0)begin
			next_state=data;
		end else begin
			if(s!=15&&s!=14&&s!=13)begin
				s_next=s+1;
				next_state=data;
			end else if(s==14||s==13) begin
				s_next=s+1;
				i_next=i+1;
				c_next[i]=rx;
			end else begin
				if((b != 8'b11111111)&&(~(c[0]^c[1])&&~(c[0]^rx)&&~(c[1]^rx)))begin
					s_next='0;
					i_next='0;
					b_next={rx, b[7:1]};
					if(n==DBIT-1)begin
						next_state=stop;
					end else begin 
						n_next=n+1;
						next_state=data;
				end
			end else begin
				b_next=8'b11111111;
				i_next=0;
				s_next=0;
				if(n==DBIT-1)begin
						next_state=stop;
					end else begin 
						n_next=n+1;
						next_state=data;
				end
			end
		end
	end
	end
	stop: begin
	if(s_tick==0)begin
		next_state=stop;
	end else begin
			if(b != 8'b11111111 && rx==0 && s==13)begin
				b_next=8'b11111110;
				s_next=s+1;
				next_state=stop;
			end else begin
				if(s==SB_TICK-1)begin
				rx_done_tick='1;
				next_state=idle;
			end else begin
			    s_next=s+1;
				next_state=stop;
		end
	end
	end
end
endcase
end
assign dout= b;
endmodule
module fifo#(parameter W=8)
(
input logic clk,
input logic reset,
input logic wr,
input logic rd,
input logic [W-1:0] w_data,
output logic empty,
output logic full,
output logic [W-1:0] r_data
);

logic fifo_full='0, fifo_empty='0;
logic [7:0][7:0] fifoarray;
logic [3:0] rdptr='0;
logic [3:0] wtptr='0;
always_ff @(posedge clk) begin
	if(reset)begin
		rdptr<='0;
		wtptr<='0;
	end else begin
	if(wr==='1 && !fifo_full)begin
		fifoarray[wtptr[2:0]]<=w_data;
		wtptr<=wtptr+1;
	end
	if(rd==='1 && !fifo_empty)begin
		rdptr<=rdptr+1;
end
end
end
always_comb begin
	if(rdptr===wtptr)begin
		fifo_empty='1;
		empty='1;
		full='0;
		fifo_full='0;
	end else if(rdptr[3]^wtptr[3] &&(rdptr[2:0]==wtptr[2:0]))begin
		fifo_full='1;
		full='1;
		empty='0;
		fifo_empty='0;
	end else begin
		fifo_full='0;
		full='0;
		empty='0;
		fifo_empty='0;
	end
end
assign r_data=fifoarray[rdptr[2:0]]; 
endmodule
module UART_Transmitter#
(parameter DBIT=8, SB_TICK=16)(
input logic [7:0] din,
input logic tx_start,
input logic s_tick,
input logic clk,
input logic reset,
output logic tx_done_tick,
output logic tx
);	

logic [2:0] n, n_next;
logic [7:0] b, b_next;
logic [3:0] s, s_next;
logic tx_next;
typedef enum logic[2:0]{
	idle,
	start,
	data,
	stop
	} state_t;
state_t next_state, state;
always_ff @(posedge clk)begin
	if(reset)begin
		n<='0;
		s<='0;
		b<=0;
		tx<='1;
		state<=idle;
	end else begin
		n<=n_next;
		s<=s_next;
		b<=b_next;
		tx<=tx_next;
		state<=next_state;
	end
end
always_comb begin
next_state=state;
n_next=n;
s_next=s;
b_next=b;
tx_next=tx;
tx_done_tick='0;
	case(state)
		idle: begin
			tx_next='1;
			if(tx_start)begin
				next_state=start;
				s_next='0;
				b_next=din;
			end else begin
				next_state=idle;
			end
		end
		start: begin
			tx_next='0;
			if(s_tick) begin
				if(s==15)begin
				next_state=data;
				s_next=0;
				n_next=0;
			end else begin
				s_next=s+1;
				next_state=start;
			end
		end
		end
		data: begin
			tx_next=b[0];
			if(s_tick) begin
				if(s==15)begin
					s_next=0;
					b_next=b>>1;
					if(n==DBIT-1)begin
						next_state=stop;
					end else begin
						n_next=n+1;
					end
				end else begin
					s_next=s+1;
				end
			end
		end
		stop: begin
			tx_next='1;
			if(s_tick)begin
				if(s==15)begin
					tx_done_tick='1;
					next_state=idle;
				end else begin
					s_next=s+1;
				end
			end
		end
	endcase
end
endmodule