module component_video #(parameter SEPARATE_RGB = 0) (
    input wire clk, wr_clk, wr, enable, ypbpr_en,
    input wire [4:0] wr_r, wr_g, wr_b,
    input wire [35:0] wr_value,
    input wire hsync, vsync, csync, de,
    input wire [23:0] din,
    output wire [23:0] dout,
    output wire hsync_o, vsync_o, csync_o, de_o,
    input wire [23:0] uncorrected_rgb,
    input wire reset,
    output wire selected
);
    wire [35:0] corrected;
    component_lut lut(.clk(clk), .wr_clk(wr_clk), .wr(wr), .wr_r(wr_r),
        .wr_g(wr_g), .wr_b(wr_b), .wr_value(wr_value), .rgb(SEPARATE_RGB ? uncorrected_rgb : din), .component(corrected));
    wire [27:0] legacy;
    vga_out original(.clk(clk), .ypbpr_en(ypbpr_en), .din(din), .dout(legacy[23:0]),
        .hsync(hsync), .vsync(vsync), .csync(csync), .de(de),
        .hsync_o(legacy[27]), .vsync_o(legacy[26]), .csync_o(legacy[25]), .de_o(legacy[24]));
    reg [27:0] delay_line[0:3];
    reg [6:0] select_pipe=0;
    integer i;
    // Asynchronous assertion also clears stale selects if the video PLL is stopped.
    (* altera_attribute="-name SYNCHRONIZER_IDENTIFICATION FORCED" *) reg [1:0] reset_sync=3;
    always @(posedge clk or posedge reset)
        if (reset) reset_sync<=3; else reset_sync<={reset_sync[0],1'b0};
    always @(posedge clk or posedge reset_sync[1])
        if (reset_sync[1]) select_pipe <= 0;
        else select_pipe <= {select_pipe[5:0],enable && ypbpr_en};
    always @(posedge clk) begin
        delay_line[0] <= legacy;
        for (i=1;i<4;i=i+1) delay_line[i] <= delay_line[i-1];
    end
    assign {hsync_o,vsync_o,csync_o,de_o}=delay_line[3][27:24];
    // 12-bit unsigned component code uses four fractional bits per DAC byte.
    assign selected = select_pipe[6] && ypbpr_en;
    assign dout = selected ? (de_o ? {corrected[11:4],corrected[35:28],corrected[23:16]}
                                            : 24'h800080) : delay_line[3][23:0];
endmodule
