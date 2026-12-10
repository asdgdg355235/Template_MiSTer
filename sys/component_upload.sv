// System UIO 0x6d..0x72. Transactions use little-endian 16-bit words.
module component_upload (
    input wire sys_clk, vid_clk, reset, selected, strobe,
    input wire [15:0] din,
    input wire vs, eligible,
    output reg [15:0] reply,
    output reg enabled,
    output wire wr,
    output reg [4:0] r, g, b,
    output wire [35:0] value,
    input wire output_selected
);
    initial begin reply=0; enabled=0; r=0; g=0; b=0; end
    localparam CAP=8'h6d, STATUS=8'h6e, BEGIN_LUT=8'h6f, DATA=8'h70,
               COMMIT=8'h71, DISABLE=8'h72;
    reg request = 0, applied = 0, stopping = 0;
    (* altera_attribute="-name SYNCHRONIZER_IDENTIFICATION FORCED" *) reg [1:0] req_sync=0, ack_sync=0, mode_sync=0;
    // Assert reset asynchronously and release through two video-clock edges.
    (* altera_attribute="-name SYNCHRONIZER_IDENTIFICATION FORCED" *) reg [1:0] vid_reset=3;
    always @(posedge vid_clk or posedge reset)
        if (reset) vid_reset<=3; else vid_reset<={vid_reset[0],1'b0};
    (* altera_attribute="-name SYNCHRONIZER_IDENTIFICATION FORCED" *) reg [1:0] sys_reset=3;
    always @(posedge sys_clk or posedge reset)
        if (reset) sys_reset<=3; else sys_reset<={sys_reset[0],1'b0};
    reg last_vs=0;
    reg [5:0] draining=0;
    always @(posedge vid_clk or posedge vid_reset[1]) begin
        if (vid_reset[1]) begin
            req_sync <= 0; mode_sync <= 0; last_vs <= 0;
            applied <= 0; enabled <= 0; draining <= 0;
        end else begin
            req_sync <= {req_sync[0],request};
            mode_sync <= {mode_sync[0],eligible};
            last_vs <= vs;
            draining <= {draining[4:0],applied};
            if (vs && !last_vs) begin
                applied <= req_sync[1];
                enabled <= req_sync[1] && mode_sync[1];
            end
        end
    end
    // Bit 0 acknowledges the frame-boundary request even on an ineligible route.
    // Report the route and the video enable separately from this acknowledgement.
    (* altera_attribute="-name SYNCHRONIZER_IDENTIFICATION FORCED" *) reg [1:0] active_sync=0, route_sync=0;
    reg active_video=0;
    always @(posedge vid_clk) active_video <= output_selected && mode_sync[1] && !vid_reset[1];
    reg acknowledged=0;
    always @(posedge vid_clk or posedge vid_reset[1])
        if (vid_reset[1]) acknowledged <= 0;
        else acknowledged <= applied || (|draining);
    always @(posedge sys_clk) begin
        ack_sync <= {ack_sync[0],acknowledged};
        active_sync <= {active_sync[0],active_video};
        route_sync <= {route_sync[0],mode_sync[1]};
    end

    function automatic [31:0] crc_word(input [31:0] crc, input [15:0] word_in);
        integer k;
        reg [31:0] v;
        begin
            v=crc;
            for (k=0;k<16;k=k+1)
                v=(v>>1) ^ ((v[0]^word_in[k]) ? 32'hedb88320 : 0);
            crc_word=v;
        end
    endfunction
    reg [7:0] cmd=0;
    reg header=1, loading=0, failed=0, valid=0;
    reg [7:0] pos=0; // 1 address + up to 32 triples
    reg [1:0] channel=0;
    reg [11:0] y, pb;
    reg [12:0] count=0;
    reg [31:0] crc;
    reg [15:0] crc_lo, crc_hi;
    wire ready = !request && !ack_sync[1] && !stopping;
    wire payload = selected && strobe && !header && cmd==DATA && loading &&
                   ready && pos>=1 && pos<=96 && count<4913 && din[15:12]==0;
    assign wr = payload && channel==2 && !reset && !sys_reset[1];
    assign value = {y,pb,din[11:0]};
    always @(posedge sys_clk) begin
        if (stopping && request==ack_sync[1]) begin request<=0; stopping<=0; end
        if (sys_reset[1] || reset) begin
            reply<=0; stopping<=0; header<=1; request<=0; loading<=0; valid<=0; failed<=0; cmd<=0;
        end else if (!selected) begin
            if (!header && cmd==DATA && loading && (channel!=0 || pos<=1)) begin
                loading<=0; failed<=1;
            end
            if (!header && cmd==COMMIT) begin
                loading<=0;
                if (pos==2 && loading && ready && count==4913 && {crc_hi,crc_lo}==~crc) begin
                    valid<=1; request<=1;
                end else begin
                    failed<=1; valid<=0;
                    stopping<=request!=ack_sync[1];
                    if (request==ack_sync[1]) request<=0;
                end
            end
            reply<=0; header<=1;
        end else if (strobe) begin
            reply<=0;
            if (header) begin
                header<=0; cmd<=din[15:8]==0 ? din[7:0] : 0; pos<=0; channel<=0;
                case (din)
                    CAP: reply<=16'hc301;
                    STATUS: reply<={8'hc3,active_sync[1],route_sync[1],request,failed,valid,loading,ready,ack_sync[1]};
                    DISABLE: begin failed<=0; stopping<=request!=ack_sync[1]; if (request==ack_sync[1]) request<=0; loading<=0; valid<=0; end
                    BEGIN_LUT: begin
                        // Caller first requests DISABLE and polls until bypassed.
                        loading<=ready; failed<=!ready; valid<=0;
                        if (!ready) begin
                            stopping<=request!=ack_sync[1];
                            if (request==ack_sync[1]) request<=0;
                        end
                        count<=0; r<=0; g<=0; b<=0; crc<=32'hffffffff;
                    end
                    default: ;
                endcase
            end else begin
                if (pos!=255) pos<=pos+1'b1;
                // Optional CAP payload on extended hardware. DISABLE still invalidates.
                if (cmd==CAP && pos==0 && valid) begin
                    if (din==16'h4f46) begin
                        stopping<=request!=ack_sync[1];
                        if (request==ack_sync[1]) request<=0;
                    end
                    if (din==16'h4f4e && ready) request<=1;
                end
                if (cmd==DATA) begin
                    if (pos==0) begin
                        if (!loading || !ready || din!={3'b0,count}) begin loading<=0; failed<=1; end
                    end else if (!payload) begin loading<=0; failed<=1; end
                    else begin
                        crc<=crc_word(crc,din);
                        case(channel)
                            0: begin y<=din[11:0]; channel<=1; end
                            1: begin pb<=din[11:0]; channel<=2; end
                            2: begin
                                channel<=0; count<=count+1'b1;
                                if (b==16) begin
                                    b<=0;
                                    if (g==16) begin g<=0; r<=r+1'b1; end
                                    else g<=g+1'b1;
                                end else b<=b+1'b1;
                            end
                        endcase
                    end
                end
                if (cmd==COMMIT && pos==0) crc_lo<=din;
                if (cmd==COMMIT && pos==1) crc_hi<=din;
            end
        end
    end
endmodule
