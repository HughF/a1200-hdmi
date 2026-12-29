// Shared check counters for the ctrl testbenches (included).
    integer npass;
    integer nfail;
    reg tb_failfast;
    initial begin npass = 0; nfail = 0; tb_failfast = $test$plusargs("failfast"); end

    task check;
        input        ok;
        input [639:0] msg;
        begin
            if (ok) npass = npass + 1;
            else begin
                nfail = nfail + 1;
                $display("FAIL %0s (t=%0t)", msg, $time);
                if (tb_failfast) begin
                    $display("FAIL stopping at the first failure (+failfast)");
                    $finish;
                end
            end
        end
    endtask

    task finish_tb;
        input [255:0] name;
        begin
            if (nfail == 0) begin
                $display("%0d checks passed", npass);
                $display("PASS %0s all", name);
            end else begin
                $display("FAIL %0s: %0d of %0d checks failed", name, nfail, npass + nfail);
            end
            $finish;
        end
    endtask
