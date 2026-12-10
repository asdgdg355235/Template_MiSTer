`timescale 1ns/1ps
module component_tb;
    reg sys=0, vid=0, reset=1, sel=0, strobe=0;
    reg video_running=1;
    integer sys_half=5, vid_half=7, vid_phase=0;
    initial begin
        if ($value$plusargs("sys_half=%d",sys_half)) begin end
        forever #(sys_half) sys=~sys;
    end
    initial begin
        if ($value$plusargs("vid_half=%d",vid_half)) begin end
        if ($value$plusargs("vid_phase=%d",vid_phase)) begin end
        #(vid_phase);
        forever #(vid_half) if (video_running) vid=~vid;
    end
    reg [15:0] din=0;
    reg vs=0, eligible=1;
    wire wr, enabled, selected_out;
    wire [15:0] reply;
    wire [4:0] r,g,b;
    wire [35:0] value;
    component_upload u(sys,vid,reset,sel,strobe,din,vs,eligible,reply,enabled,wr,r,g,b,value,selected_out);
    reg [23:0] rgb=0;
    reg [3:0] ctrl=0;
    wire [23:0] pins;
    wire [3:0] control_o;
    component_video v(vid,sys,wr,enabled,1'b1,r,g,b,value,
                      ctrl[3],ctrl[2],ctrl[1],ctrl[0],rgb,pins,
                      control_o[3],control_o[2],control_o[1],control_o[0],rgb,reset,selected_out);
    always @(posedge sys) if (wr && selected_out) $fatal(1,"write while displaying LUT");
    task word(input [15:0] data);
        begin @(negedge sys); sel=1; strobe=1; din=data; @(posedge sys); #1; end
    endtask
    task finish_cmd;
        begin @(negedge sys); strobe=0;sel=0; @(posedge sys); #1; end
    endtask
    task field_edge;
        begin repeat(5) @(negedge vid); vs=1; @(negedge vid); vs=0; repeat(12) @(negedge vid); repeat(6) @(negedge sys); end
    endtask
    task check_status(input [4:0] expected);
        begin word('h6e); if(reply[4:0]!==expected) $fatal(1,"status %h expected %h",reply,expected); finish_cmd(); end
    endtask
    integer trace_fd, vectors_fd, cmd, size, response, data, j, scan, count=0, pixel, i;
    reg [35:0] q, q_delay[0:6];
    reg [3:0] control_delay[0:6], flags;
    reg [23:0] expected;
    reg [31:0] packed_rgb;
    reg [1023:0] filename;
    wire [23:0] legacy_rgb;
    wire [3:0] legacy_ctrl;
    vga_out legacy(vid,1'b1,ctrl[3],ctrl[2],ctrl[1],ctrl[0],rgb,legacy_rgb,
                   legacy_ctrl[3],legacy_ctrl[2],legacy_ctrl[1],legacy_ctrl[0]);
    reg [27:0] previous[0:3];
    integer pass;
    initial begin
        repeat(6) @(negedge vid); repeat(6) @(negedge sys); reset=0; repeat(3) @(negedge sys);
        word('h6f); finish_cmd(); word('h70);word(0);word(33);finish_cmd();check_status(18);
        word('h6f);finish_cmd();word('h70);word(1);finish_cmd();check_status(18);
        word('h6f);finish_cmd();word('h71);word(0);word(0);finish_cmd();check_status(18);
        word('h6f); finish_cmd(); word('h70); word(0); word('h1000); finish_cmd(); check_status(18);
        if(!$value$plusargs("trace=%s",filename)) $fatal;
        // Corrupt only the first commit CRC; the second pass sends the ARM trace unchanged.
        for (pass=0;pass<2;pass=pass+1) begin
            trace_fd=$fopen(filename,"r"); if(!trace_fd) $fatal;
            while($fscanf(trace_fd,"%d %d %d",cmd,size,response)==3) begin
                word(cmd);
                if(cmd=='h6d && reply!==response) $fatal(1,"capability");
                if(cmd=='h6e && ((reply & (response==9 ? 25:2)) !== response) &&
                   !(pass==0 && response==9 && reply[4:0]==18)) $fatal(1,"ARM status %h",reply);
                for(j=0;j<size;j=j+1) begin
                    scan=$fscanf(trace_fd,"%d",data); if(scan!=1) $fatal;
                    word(data ^ (pass==0 && cmd=='h71 && j==0));
                end
                finish_cmd();
                if (cmd=='h71 || cmd=='h72) field_edge();
            end
            $fclose(trace_fd);
            if(enabled!==pass[0]) $fatal(1,"activation");
        end
        // Keep the CRC-validated table across output mode changes and v2 soft toggles.
        eligible=0; field_edge();
        word('h6e); if (reply!==16'hc329 || enabled) $fatal(1,"mode bypass %h",reply); finish_cmd();
        eligible=1; field_edge();
        word('h6e); if (reply!==16'hc3e9 || !selected_out) $fatal(1,"physical selection %h",reply); finish_cmd();
        word('h6d); word('h4f46); finish_cmd();
        if (!enabled) $fatal(1,"mid-field disable");
        field_edge(); word('h6e); if (reply!==16'hc34a || selected_out) $fatal(1,"hold %h",reply); finish_cmd();
        word('h6d); word('h4f4e); finish_cmd();
        if (enabled) $fatal(1,"mid-field enable");
        field_edge();
        word('h6d); word('h4f46); finish_cmd(); field_edge();
        word('h6d); word('h4f4e); finish_cmd();
        word('h6d); word('h4f46); finish_cmd();
        word('h6e); if(reply[1]) $fatal(1,"premature grant on cancel"); finish_cmd();
        field_edge(); field_edge(); check_status(10);
        word('h6d); word('h4f4e); finish_cmd(); field_edge();
        if(!$value$plusargs("vectors=%s",filename)) $fatal;
        vectors_fd=$fopen(filename,"r"); if(!vectors_fd) $fatal;
        while($fscanf(vectors_fd,"%h %h %h",packed_rgb,flags,q)==3) begin
            @(negedge vid); rgb=packed_rgb[23:0]; ctrl=flags;
            for(i=6;i>0;i=i-1) begin q_delay[i]=q_delay[i-1];control_delay[i]=control_delay[i-1]; end
            q_delay[0]=q;control_delay[0]=flags;
            @(posedge vid); #1;
            expected=control_delay[6][0] ? {q_delay[6][11:4],q_delay[6][35:28],q_delay[6][23:16]} : 24'h800080;
            if(count>=6 && (v.corrected!==q_delay[6] || control_o!==control_delay[6] || pins!==expected))
                $fatal(1,"pixel %d got %h expected %h ctrl %h/%h",count,v.corrected,q_delay[6],control_o,control_delay[6]);
            if (count>=6 && {pins[23:18],pins[15:10],pins[7:2]} !==
                {expected[23:18],expected[15:10],expected[7:2]}) $fatal(1,"six-bit DAC");
            count=count+1;
        end
        if(count<4919) $fatal;
        // Reset while the video clock is stopped; clear outstanding pixel selects
        // before allowing system-clock writes. A partial table must stay invisible.
        @(negedge vid); video_running=0; reset=1; repeat(5) @(negedge sys);
        if(selected_out || enabled) $fatal(1,"stopped clock reset");
        reset=0; repeat(5) @(negedge sys); check_status(2);
        word('h6f); finish_cmd(); word('h70);word(0);word(1);word(2);word(3);finish_cmd();
        video_running=1; field_edge(); if(selected_out) $fatal(1,"partial table");
        word('h72); finish_cmd(); field_edge(); check_status(2);
        for(i=0;i<300;i=i+1) begin
            @(negedge vid); rgb=$random; ctrl=$random;
            for(j=3;j>0;j=j-1) previous[j]=previous[j-1];
            previous[0]={legacy_ctrl,legacy_rgb};
            @(posedge vid); #1;
            if(i>10 && {control_o,pins}!==previous[3]) $fatal(1,"bypass mismatch");
        end
        word('h6f); finish_cmd(); word('h70);word(0);word(1);word(2);word(3);finish_cmd();
        reset=1; repeat(5) @(negedge vid); reset=0; repeat(3) @(negedge sys); check_status(2);
        $display("PASS %0d consecutive pixel comparisons",count-6);
        $finish;
    end
endmodule
