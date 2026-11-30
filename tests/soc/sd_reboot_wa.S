# tests/soc/sd_reboot_w.S with RB_W=1: a reboot in the middle of a CMD25, 100 bytes into a block. A program
# of its own name, as fpga/arty/fw/set2.sh builds tests/soc/<name>.S without per-program flags.
#define RB_W 1
#include "sd_reboot_w.S"
