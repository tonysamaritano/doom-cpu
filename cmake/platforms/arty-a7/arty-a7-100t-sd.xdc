# Parallel display shield only. IO10 select belongs to the TFT constraints.
set_property -dict {PACKAGE_PIN U18 IOSTANDARD LVCMOS33} [get_ports {sd_mosi}]
set_property -dict {PACKAGE_PIN R17 IOSTANDARD LVCMOS33 PULLUP TRUE} [get_ports {sd_miso}]
set_property -dict {PACKAGE_PIN P17 IOSTANDARD LVCMOS33} [get_ports {sd_clk}]
