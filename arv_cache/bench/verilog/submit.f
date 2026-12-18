//----------------------------------------------------------------------------
// File Name          : submit.f
// Module Description : Simulation submit file (testbench + RTL sources).
//                      The SDRAM controller and its bench model are used in
//                      place (not copied); flatten_filelist.py emits the
//                      shared arv_primitives files once.
//----------------------------------------------------------------------------
+incdir+.
tb_arv_cache.v
ahb_lite_checker.v
ahb_dummy_sub.v
mem_native_model.v
../../../arv_sdram_controller/bench/verilog/sdram_model.v
+incdir+../../rtl/verilog/
arv_cache_ram.v
-f ../../rtl/verilog/filelist.f
-f ../../../arv_sdram_controller/rtl/verilog/filelist.f
