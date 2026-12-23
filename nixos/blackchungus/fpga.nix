# FPGA tooling for the MicroPhase Z7-Nano (Zynq XC7Z020-2CLG400C, onboard USB-JTAG,
# CH340 UART). https://fpga-docs.microphase.cn/projects/documentation-of-microphase-fpga-board/en/latest/DEV_BOARD/Z7-NANO/Z7-NANO_Reference_Manual.html
# - Vivado/Vitis are installed by hand into ~/Xilinx; see pkgs/xilinx for the steps.
#   Device part for new projects: xc7z020clg400-2.
# - JTAG: a Digilent-programmed FT232H (0403:6014), so Vivado Hardware Manager sees it
#   natively. Without Vivado:
#   `openFPGALoader -c digilent_hs2 --detect` / `... -c digilent_hs2 design.bit`.
# - UART: the CH340 shows up as /dev/ttyUSB*, 115200 8N1 (`tio /dev/ttyUSB0`).
{ pkgs, ... }:
{
  environment.systemPackages = with pkgs; [
    xilinx
    openfpgaloader
    tio
  ];

  # JTAG cables/boards; dialout (for the UART) is set in default.nix
  services.udev.packages = [ pkgs.xilinx ];
}
