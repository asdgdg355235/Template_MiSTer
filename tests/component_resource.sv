// Both target emu modules drive CLK_VIDEO and the hps_io bus clock from clk_sys.
module component_resource(
    input clk, reset, selected, strobe, eligible, vs, hs, cs, de,
    input [15:0] din, input [23:0] rgb,
    output [15:0] reply, output [23:0] pins, output [3:0] sync
);
    wire enabled, wr, selected_out;
    wire [4:0] r,g,b;
    wire [35:0] value;
    component_upload u(clk,clk,reset,selected,strobe,din,vs,eligible,reply,enabled,wr,r,g,b,value,selected_out);
    component_video v(clk,clk,wr,enabled,eligible,r,g,b,value,hs,vs,cs,de,rgb,pins,
                      sync[3],sync[2],sync[1],sync[0],rgb,reset,selected_out);
endmodule
