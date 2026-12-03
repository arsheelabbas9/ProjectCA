#!/bin/sh
# Icarus Verilog runner (Vivado users: see README for the xsim flow)
#   ./run_sim.sh tb_task1_fsm
#   ./run_sim.sh tb_task2_reaction -DTIMING_TEST
cd "$(dirname "$0")"
TB=${1:-tb_task1_fsm}; shift
iverilog -g2005 "$@" -o "$TB.out" "../../testbench/$TB.v" ../../rtl/*.v && vvp -n "$TB.out"
