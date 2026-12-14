# Program the Alveo U280 over JTAG, selecting it by part.
#
#   vivado -mode batch -nolog -nojournal -notrace -source program_u280.tcl -tclargs <bitstream>
#
# The testbed nodes have a second Xilinx card (a Versal V80) on another JTAG
# target, so the first device on the first target is not necessarily the U280.

set bitpath  [lindex $argv 0]
set part_pat "xcu280*"

if {![file exists $bitpath]} {
    puts "ERROR: bitstream not found: $bitpath"
    exit 1
}

open_hw_manager
connect_hw_server -allow_non_jtag

set dev ""
foreach t [get_hw_targets] {
    current_hw_target $t
    open_hw_target
    foreach d [get_hw_devices] {
        if {[string match $part_pat [get_property PART $d]]} {
            set dev $d
            break
        }
    }
    if {$dev ne ""} break
    close_hw_target
}
if {$dev eq ""} {
    puts "ERROR: no device matching '$part_pat' on any JTAG target"
    exit 1
}
puts "SELECTED: $dev (part [get_property PART $dev]) on target [current_hw_target]"

current_hw_device $dev
refresh_hw_device -update_hw_probes false $dev
set_property PROBES.FILE {} $dev
set_property FULL_PROBES.FILE {} $dev
set_property PROGRAM.FILE $bitpath $dev
program_hw_devices $dev
refresh_hw_device $dev
puts "PROGRAMMED: $bitpath"
close_hw_target
