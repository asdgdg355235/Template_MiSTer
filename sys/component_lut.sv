// 17^3 single-copy LUT. File and RAM word order (MSB first): Y, Pb, Pr.
module component_lut (
    input wire clk, wr_clk, wr,
    input wire [4:0] wr_r, wr_g, wr_b,
    input wire [35:0] wr_value,
    input wire [23:0] rgb,
    output wire [35:0] component
);
    // Each axis has nodes 0,16,...,240,255. The last cell is 15 codes wide.
    function automatic [8:0] fraction(input [7:0] x);
        reg [8:0] n;
        begin
            n = {5'b0,x[3:0]};
            fraction = (n << 4) + ((x[7:4] == 15) ? n + (n >= 8) : 9'd0);
        end
    endfunction

    wire [3:0] r = rgb[23:20], g = rgb[15:12], b = rgb[7:4];
    wire [8:0] fr = fraction(rgb[23:16]), fg = fraction(rgb[15:8]), fb = fraction(rgb[7:0]);
    wire [2:0] base_bank = {r[0],g[0],b[0]};
    reg [2:0] first, second;
    reg [8:0] high_f, mid_f, low_f;
    // The vertices form a monotone chain in descending fractional-axis order.
    always @* begin
        if (fr >= fg && fr >= fb) begin
            first=4; high_f=fr;
            if (fg >= fb) begin second=2; mid_f=fg; low_f=fb; end
            else begin second=1; mid_f=fb; low_f=fg; end
        end else if (fg >= fb) begin
            first=2; high_f=fg;
            if (fr >= fb) begin second=4; mid_f=fr; low_f=fb; end
            else begin second=1; mid_f=fb; low_f=fr; end
        end else begin
            first=1; high_f=fb;
            if (fr >= fg) begin second=4; mid_f=fr; low_f=fg; end
            else begin second=2; mid_f=fg; low_f=fr; end
        end
    end

    wire [35:0] bank_q[0:7];
    genvar i;
    for (i=0; i<8; i=i+1) begin : bank
        localparam NR = 9-((i>>2)&1), NG = 9-((i>>1)&1), NB = 9-(i&1);
        localparam AW = $clog2(NR*NG*NB);
        wire [3:0] rr = {1'b0,r[3:1]} + (r[0] && !(i&4));
        wire [3:0] gg = {1'b0,g[3:1]} + (g[0] && !(i&2));
        wire [3:0] bb = {1'b0,b[3:1]} + (b[0] && !(i&1));
        reg [AW-1:0] address;
        // Constant strides of 8 or 9 need shifts and at most one add each.
        function automatic [AW-1:0] linear(input [3:0] x, y, z);
            reg [6:0] row;
            begin
                row = {x,3'b0} + ((NG==9) ? x : 4'd0) + y;
                linear = {row,3'b0} + ((NB==9) ? row : 7'd0) + z;
            end
        endfunction
        wire [AW-1:0] write_address = linear(wr_r[4:1],wr_g[4:1],wr_b[4:1]);
        wire wen = wr && {wr_r[0],wr_g[0],wr_b[0]} == i;
        always @(posedge clk) address <= linear(rr,gg,bb);
`ifdef MISTER_COMPONENT_M10K
        // Write on clock0. Port B samples its address on clock1. One read edge.
        altsyncram #(
            .operation_mode("DUAL_PORT"), .intended_device_family("Cyclone V"),
            .ram_block_type("M10K"), .width_a(36), .width_b(36),
            .widthad_a(AW), .widthad_b(AW),
            .numwords_a(NR*NG*NB), .numwords_b(NR*NG*NB),
            .address_reg_b("CLOCK1"), .outdata_reg_b("UNREGISTERED"),
            .read_during_write_mode_mixed_ports("DONT_CARE")
        ) ram(.clock0(wr_clk), .clock1(clk), .address_a(write_address),
              .data_a(wr_value), .wren_a(wen), .address_b(address), .q_b(bank_q[i]),
              .clocken0(1'b1), .clocken1(1'b1), .rden_b(1'b1), .byteena_a(1'b1),
              .aclr0(1'b0), .aclr1(1'b0), .addressstall_a(1'b0), .addressstall_b(1'b0));
`else
        (* ramstyle="M10K, no_rw_check" *) reg [35:0] mem[0:NR*NG*NB-1];
        reg [35:0] q;
        always @(posedge wr_clk) if (wen) mem[write_address] <= wr_value;
        always @(posedge clk) q <= mem[address];
        assign bank_q[i] = q;
`endif
    end

    reg [11:0] order1, order2;
    reg [26:0] frac1, frac2, frac3, frac4;
    reg [35:0] vertex[0:3];
    always @(posedge clk) begin
        order1 <= {base_bank,base_bank^first,base_bank^first^second,~base_bank};
        order2 <= order1;
        frac1 <= {high_f,mid_f,low_f};
        frac2 <= frac1;
        frac3 <= frac2;
        frac4 <= frac3;
        vertex[0] <= bank_q[order2[11:9]];
        vertex[1] <= bank_q[order2[8:6]];
        vertex[2] <= bank_q[order2[5:3]];
        vertex[3] <= bank_q[order2[2:0]];
    end
    genvar ch;
    for (ch=0; ch<3; ch=ch+1) begin : channel
        reg signed [12:0] d[0:2];
        reg signed [22:0] p[0:2];
        reg [11:0] origin4, origin5;
        reg signed [22:0] pair_a, pair_b;
        integer j;
        always @(posedge clk) begin
            origin4 <= vertex[0][ch*12+:12];
            origin5 <= origin4;
            for (j=0; j<3; j=j+1) begin
                d[j] <= $signed({1'b0,vertex[j+1][ch*12+:12]}) - $signed({1'b0,vertex[j][ch*12+:12]});
                p[j] <= d[j] * $signed({1'b0,frac4[(2-j)*9+:9]});
            end
            pair_a <= $signed({1'b0,origin5,8'b0}) + p[0];
            pair_b <= p[1] + p[2];
        end
        wire signed [22:0] rounded = pair_a + pair_b + 23'sd128;
        reg [11:0] value;
        always @(posedge clk)
            value <= rounded < 0 ? 12'd0 : rounded >= 23'sd1048576 ? 12'hfff : rounded[19:8];
        assign component[ch*12+:12] = value;
    end
endmodule
