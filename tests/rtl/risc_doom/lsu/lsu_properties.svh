// A shift-register scoreboard independent of the hardware's three ring
// pointers. It accepts arbitrary operand packets and in-order bus responses.
localparam FORMAL_COUNT_BITS = $clog2(OUTSTANDING + 1);
reg [FORMAL_COUNT_BITS - 1 : 0] f_count;
reg f_started = 0;
wire [OUTSTANDING - 1 : 0] f_waiting, f_serial, f_response;
wire [31 : 0] f_address[0 : OUTSTANDING - 1];
wire [31 : 0] f_word[0 : OUTSTANDING - 1];
wire [31 : 0] f_next_word[0 : OUTSTANDING - 1];
wire [3 : 0] f_op[0 : OUTSTANDING - 1];
wire [OUTSTANDING - 1 : 0] f_store, f_illegal, f_misaligned, f_fault,
                           f_next_fault;

wire f_bad_op = issue_operation > (issue_store ? 4'd2 : 4'd4);
wire f_bad_align =
         !f_bad_op &&
         (((issue_operation == 1 || issue_operation == 4) && issue_addr[0]) ||
          (issue_operation == 2 && |issue_addr[1 : 0]));
wire f_local = f_bad_op || f_bad_align;
wire f_space = !reset && f_count < OUTSTANDING && !(|f_serial);
wire f_bus_candidate = issue_valid && f_space && !f_local;
reg f_staged;
wire f_offer_ready = LSU_OFFER != 0 || f_staged;
wire f_issue_ready =
         f_space && (f_local ? f_count == 0 : f_offer_ready && req_ready);
wire f_push = issue_valid && f_issue_ready;
wire f_bypass = LOAD_BYPASS != 0 && f_response[0];
wire f_out = !reset && f_count != 0 && (!f_waiting[0] || f_bypass);
wire f_pop = f_out && out_ready;
wire [FORMAL_COUNT_BITS - 1 : 0] f_remaining = f_count - f_pop;
localparam FORMAL_RING_BITS = INDEX_BITS + 1;
function [INDEX_BITS - 1 : 0] f_slot;
    input [FORMAL_RING_BITS - 1 : 0] offset;
    reg [FORMAL_RING_BITS - 1 : 0] sum;
    begin
        sum = head + offset;
        f_slot = sum >= OUTSTANDING ? sum - OUTSTANDING : sum;
    end
endfunction
wire [31 : 0] f_out_word = f_bypass ? rsp_data : f_word[0];
wire [7 : 0] f_byte = f_out_word[8 * f_address[0][1 : 0] +: 8];
wire [15 : 0] f_half =
                  f_address[0][1] ? f_out_word[31 : 16] : f_out_word[15 : 0];
reg [31 : 0] f_result;
always @*
begin
    case (f_op[0])
        0:
            f_result = {{24{f_byte[7]}}, f_byte};
        1:
            f_result = {{16{f_half[15]}}, f_half};
        3:
            f_result = {24'b0, f_byte};
        4:
            f_result = {16'b0, f_half};
        default:
            f_result = f_out_word;
    endcase
end

for (genvar i = 0; i < OUTSTANDING; i = i + 1)
begin : scoreboard
    reg waits, serial, store, bad_op, bad_align, access_fault;
    reg [3 : 0] op;
    reg [31 : 0] address, payload;
    wire earlier_waits;
    if (i == 0)
        assign earlier_waits = 0;
    else
        assign earlier_waits = |f_waiting[i - 1 : 0];

    assign f_waiting[i] = waits;
    assign f_serial[i] = serial;
    assign f_store[i] = store;
    assign f_illegal[i] = bad_op;
    assign f_misaligned[i] = bad_align;
    assign f_fault[i] = access_fault;
    assign f_address[i] = address;
    assign f_word[i] = payload;
    assign f_op[i] = op;
    assign f_response[i] = !reset && rsp_valid && waits && !earlier_waits;
    assign f_next_word[i] = f_response[i] ? rsp_data : payload;
    assign f_next_fault[i] = f_response[i] ? rsp_fault : access_fault;

    wire [INDEX_BITS - 1 : 0] slot = f_slot(i);
    always @(posedge clk)
    begin
        if (f_started)
        begin
            assert (pending[slot] == (i < f_count));
            assert (waiting[slot] == waits);
            if (i >= f_count)
                assert (!waits && !serial);
            if (serial)
                assert (serial_slot == slot && i + 1 == f_count);
            if (waits)
                assert (i >= f_count - $countones(f_waiting));
            if (i < f_count)
            begin
                assert (bad_op == (op > (store ? 4'd2 : 4'd4)));
                assert (bad_align ==
                        (!bad_op && (((op == 1 || op == 4) && address[0]) ||
                                     (op == 2 && |address[1 : 0]))));
                if (bad_op || bad_align)
                    assert (serial && !waits && !access_fault);
                assert (addresses[slot] == address && operations[slot] == op);
                assert ({stores[slot], illegal_ops[slot], misaligned_ops[slot],
                         access_faults[slot]} ==
                        {store, bad_op, bad_align, access_fault});
                if (!waits && !bad_op && !bad_align)
                    assert (responses[slot] == payload);
            end
        end
    end

    always @(posedge clk)
    begin
        if (reset)
        begin
            waits <= 0;
            serial <= 0;
        end
        else if (f_push && f_remaining == i)
        begin
            waits <= !f_local;
            serial <= f_local || issue_can_fault;
            store <= issue_store;
            bad_op <= f_bad_op;
            bad_align <= f_bad_align;
            access_fault <= 0;
            address <= issue_addr;
            op <= issue_operation;
        end
        else if (f_pop)
        begin
            if (i + 1 == OUTSTANDING)
            begin
                waits <= 0;
                serial <= 0;
            end
            else
            begin
                waits <= f_waiting[i + 1] && !f_response[i + 1];
                serial <= f_serial[i + 1];
                store <= f_store[i + 1];
                bad_op <= f_illegal[i + 1];
                bad_align <= f_misaligned[i + 1];
                access_fault <= f_next_fault[i + 1];
                address <= f_address[i + 1];
                op <= f_op[i + 1];
                payload <= f_next_word[i + 1];
            end
        end
        else if (f_response[i])
        begin
            waits <= 0;
            access_fault <= rsp_fault;
            payload <= rsp_data;
        end
    end
end

always @(posedge clk)
begin
    f_started <= 1;
    if (!f_started)
        assume (reset);
    if (reset)
        f_count <= 0;
    else
        f_count <= f_remaining + f_push;

    f_staged <= f_bus_candidate && !(f_staged && req_ready);
    if (f_started && !reset && LSU_OFFER == 0 && f_staged && issue_valid)
        assume ({issue_store, issue_can_fault, issue_operation, issue_addr,
                 issue_data} ==
                $past({issue_store, issue_can_fault, issue_operation,
                       issue_addr, issue_data}));

    if (f_started)
    begin
        assert (f_count <= OUTSTANDING);
        assert (f_count == $countones(pending));
        assert (head < OUTSTANDING && tail < OUTSTANDING &&
                response_slot < OUTSTANDING);
        assert (tail == f_slot(f_count));
        assert (response_slot == f_slot(f_count - $countones(f_waiting)));
        assert (serializing == (|f_serial));
        assert (busy == (f_count != 0));
        assert (issue_available ==
                (f_count < OUTSTANDING && !(|f_serial) &&
                 (f_local ? f_count == 0 : f_offer_ready && req_ready)));
        assert (issue_ready == f_issue_ready);
        assert (req_valid == (f_bus_candidate && f_offer_ready));
        if (req_valid)
        begin
            assert (req_addr == {issue_addr[31 : 2], 2'b0});
            assert (req_write == issue_store);
            assert (req_mask == (access_mask << issue_addr[1 : 0]));
            assert (req_data == (issue_data << {issue_addr[1 : 0], 3'b0}));
        end
        assert ((req_valid && req_ready) == (f_push && !f_local));
        assert (out_valid == f_out);
        assert (response_arrived == (|f_response));
        if (f_out)
        begin
            assert (out_addr == f_address[0]);
            assert (out_illegal == f_illegal[0]);
            assert (out_misaligned == f_misaligned[0]);
            assert (out_access_fault == f_next_fault[0]);
            assert (out_data == (f_store[0] || f_illegal[0] ||
                                         f_misaligned[0] || f_next_fault[0]
                                     ? 32'b0
                                     : f_result));
        end
        if (!reset && $past(out_valid && !out_ready))
        begin
            assert (out_valid);
            assert ({out_addr, out_data, out_illegal, out_misaligned,
                     out_access_fault} ==
                    $past({out_addr, out_data, out_illegal, out_misaligned,
                           out_access_fault}));
        end
    end
end
