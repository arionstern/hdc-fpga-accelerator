# Read-only checks for the KV260 AXI control path in Vivado 2025.2.1.
# Expected AXI topology: HPM0 -> AXI bridge -> one MMIO peripheral at 0xA0000000/1M.
# Application clocks (for example, PL1/clk2 in CDC labs) are outside this check.
# Open the base project and block design, then source this file in Tcl Console.
# This checks project settings and wiring; it does not prove RTL correctness.

namespace eval ::kv260_check {
    variable failures 0

    proc check {id ok message} {
        variable failures
        if {$ok} {
            puts "PASS ($id): $message"
        } else {
            incr failures
            puts "FAIL ($id): $message"
        }
    }

    proc same_net {a b {interface 0}} {
        if {$interface} {
            set a [get_bd_intf_pins -quiet $a]
            set b [get_bd_intf_pins -quiet $b]
            if {[llength $a] != 1 || [llength $b] != 1} { return 0 }
            set an [get_bd_intf_nets -quiet -of_objects $a]
            set bn [get_bd_intf_nets -quiet -of_objects $b]
        } else {
            set a [get_bd_pins -quiet $a]
            set b [get_bd_pins -quiet $b]
            if {[llength $a] != 1 || [llength $b] != 1} { return 0 }
            set an [get_bd_nets -quiet -of_objects $a]
            set bn [get_bd_nets -quiet -of_objects $b]
        }
        return [expr {[llength $an] == 1 && $an eq $bn}]
    }

    proc run {} {
        variable failures
        set failures 0
        if {[current_project -quiet] eq ""} {
            error "Open the base KV260 project before running this checker."
        }
        if {[current_bd_design -quiet] eq ""} {
            error "Open your block design before running this checker."
        }
        puts "Checking KV260 AXI block design: [current_bd_design]"
        check tool [expr {[version -short] eq "2025.2.1"}] "Use Vivado 2025.2.1."
        check part [expr {[get_property PART [current_project]] eq "xck26-sfvc784-2LV-c"}] \
            "Project part must be xck26-sfvc784-2LV-c."
        check board [expr {[get_property BOARD_PART [current_project]] eq "xilinx.com:kv260_som:part0:1.4"}] \
            "Select the Kria KV260 board (xilinx.com:kv260_som:part0:1.4)."
        set impl [current_run -implementation]
        set bin_enabled 0
        if {[llength $impl] == 1} {
            set bin_enabled [get_property STEPS.WRITE_BITSTREAM.ARGS.BIN_FILE $impl]
        }
        check bin $bin_enabled "Enable -bin_file for the current implementation run ($impl)."

        set ps [get_bd_cells -quiet -hierarchical -filter {VLNV =~ xilinx.com:ip:zynq_ultra_ps_e:*}]
        set resets [get_bd_cells -quiet -hierarchical -filter {VLNV =~ xilinx.com:ip:proc_sys_reset:*}]
        set bridges [get_bd_cells -quiet -hierarchical -filter {VLNV =~ xilinx.com:ip:smartconnect:* || VLNV =~ xilinx.com:ip:axi_interconnect:*}]
        check ps [expr {[llength $ps] == 1}] "The KV260 AXI design needs one Zynq UltraScale+ MPSoC."
        # Identify the peripheral by its AXI slave interface, not its IP name,
        # vendor, entity, or instance name. Exclude the PS and AXI infrastructure.
        set slaves {}
        foreach pin [get_bd_intf_pins -quiet -hierarchical -filter {VLNV =~ xilinx.com:interface:aximm_rtl:* && MODE == Slave}] {
            set cell [get_bd_cells -of_objects $pin]
            if {$cell ne $ps && [lsearch -exact $bridges $cell] < 0} { lappend slaves $pin }
        }
        check peripheral [expr {[llength $slaves] == 1}] "The shared course topology needs one application AXI slave interface."
        check bridge [expr {[llength $bridges] == 1}] "Use one AXI SmartConnect/interconnect between HPM0 and the peripheral."
        if {[llength $ps] != 1 || [llength $slaves] != 1 || [llength $bridges] != 1} {
            error "Cannot check all wiring until the required blocks are present."
        }
        set slave [lindex $slaves 0]
        set peripheral [get_bd_cells -of_objects $slave]
        set bridge [lindex $bridges 0]
        set axi_clocks {}
        foreach pin [get_bd_pins -quiet -of_objects $peripheral -filter {TYPE == clk && DIR == I}] {
            set buses [split [get_property CONFIG.ASSOCIATED_BUSIF $pin] :]
            if {[get_property NAME $slave] in $buses} { lappend axi_clocks $pin }
        }
        check clock_metadata [expr {[llength $axi_clocks] == 1}] "Associate exactly one clock with $slave in the IP package."
        if {[llength $axi_clocks] != 1} { error "Cannot identify the AXI clock from the IP's ASSOCIATED_BUSIF metadata." }
        set axi_clock [lindex $axi_clocks 0]
        set axi_resets {}
        foreach name [split [get_property CONFIG.ASSOCIATED_RESET $axi_clock] :] {
            if {$name ne ""} {
                foreach pin [get_bd_pins -quiet $peripheral/$name] { lappend axi_resets $pin }
            }
        }
        check reset_metadata [expr {[llength $axi_resets] == 1}] "Associate one reset pin with $axi_clock in the IP package."
        if {[llength $axi_resets] != 1} { error "Cannot identify the AXI reset from the IP's ASSOCIATED_RESET metadata." }
        set axi_reset [lindex $axi_resets 0]

        # Other clock domains may have their own reset blocks. Select the one
        # actually driving this AXI slave's reset.
        set reset {}
        foreach candidate $resets {
            if {[same_net $axi_reset $candidate/peripheral_aresetn]} { lappend reset $candidate }
        }
        check peripheral_reset [expr {[llength $reset] == 1}] "Connect $axi_reset to a Processor System Reset peripheral_aresetn output."
        foreach {prop expected id message} {
            CONFIG.PSU__USE__M_AXI_GP0 1 hpm0 {Enable AXI HPM0 FPD in the PS configuration.}
            CONFIG.PSU__USE__M_AXI_GP1 0 hpm1 {Disable AXI HPM1 FPD in the PS configuration.}
            CONFIG.PSU__USE__M_AXI_GP2 0 hpm_lpd {Leave AXI HPM0 LPD disabled for KV260 AXI.}
            CONFIG.PSU__FPGA_PL0_ENABLE 1 pl0 {Enable the PS PL0 clock.}
        } {
            check $id [expr {[get_property $prop $ps] == $expected}] $message
        }
        set freq [get_property CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ $ps]
        check frequency [expr {abs($freq - 100.0) < 0.01}] \
            "Keep the board preset's requested PL0 frequency at 100 MHz (actual frequency may be slightly lower)."

        # Only the AXI control domain must use PL0. Do not constrain unrelated
        # application clocks, such as clk2 on PL1 in the CDC labs.
        set clocks [list [get_bd_pins $ps/maxihpm0_fpd_aclk] $axi_clock]
        foreach pin [get_bd_pins -quiet -of_objects $bridge -filter {TYPE == clk && DIR == I}] { lappend clocks $pin }
        if {[llength $reset] == 1} { lappend clocks [get_bd_pins $reset/slowest_sync_clk] }
        foreach pin $clocks {
            check clock [same_net $pin $ps/pl_clk0] "Connect AXI-domain clock $pin to $ps/pl_clk0."
        }
        if {[llength $reset] == 1} {
            check reset_source [same_net $reset/ext_reset_in $ps/pl_resetn0] \
                "Connect the AXI reset block's ext_reset_in to PS pl_resetn0."
            check reset_polarity [expr {[get_property CONFIG.C_EXT_RESET_HIGH $reset] == 0}] \
                "The AXI reset block's external reset must be active low."
            foreach pin [get_bd_pins -quiet -of_objects $bridge -filter {TYPE == rst && DIR == I}] {
                set ok [expr {[same_net $pin $reset/peripheral_aresetn] || [same_net $pin $reset/interconnect_aresetn]}]
                check bridge_reset $ok "Connect $pin to a synchronized active-low output of $reset."
            }
        }

        set upstream 0
        set downstream 0
        foreach pin [get_bd_intf_pins -quiet -of_objects $bridge] {
            if {[get_property MODE $pin] eq "Slave" && [same_net $pin $ps/M_AXI_HPM0_FPD 1]} { set upstream 1 }
            if {[get_property MODE $pin] eq "Master" && [same_net $pin $slave 1]} { set downstream 1 }
        }
        check axi_master $upstream "Connect PS M_AXI_HPM0_FPD to the AXI bridge's slave interface."
        check axi_slave $downstream "Connect the AXI bridge's master interface to $slave."

        set mappings 0
        foreach seg [get_bd_addr_segs -quiet -of_objects [get_bd_addr_spaces $ps/Data]] {
            foreach target [get_bd_addr_segs -quiet -of_objects $seg] {
                if {[string match "$slave/*" $target]} {
                    incr mappings
                    check address [expr {[get_property OFFSET $seg] == 0xA0000000}] \
                        "Set the peripheral base address to 0xA0000000 in Address Editor."
                    check range [expr {[get_property RANGE $seg] == 0x00100000}] \
                        "Set the peripheral address range to 1M in Address Editor."
                }
            }
        }
        check mapping [expr {$mappings == 1}] "Map the peripheral once into the PS Data address space."
        if {$failures} { error "KV260 AXI check failed: $failures issue(s). Fix the FAIL messages and run it again." }
        puts "KV260 AXI check PASSED. Also run Validate Design and simulate your RTL before generating the bitstream."
        return 0
    }
}

::kv260_check::run
