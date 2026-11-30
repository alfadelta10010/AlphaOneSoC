# tests/soc/sd_reboot_w.S with RB_W=2: a reboot in the middle of a CMD25, in the token wait after a whole block. A program
# of its own name, as fpga/arty/fw/set2.sh builds tests/soc/<name>.S without per-program flags.
#define RB_W 2
#include "sd_reboot_w.S"
