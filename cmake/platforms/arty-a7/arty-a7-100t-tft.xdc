# Arty A7-100T rev D/E, Arduino UNO 8-bit TFT shield.
# https://github.com/Digilent/digilent-xdc/blob/master/Arty-A7-100-Master.xdc
# DB0..7 on IO8, IO9, IO2..7. SD is deselected on IO10.
set_property -dict {PACKAGE_PIN N15 IOSTANDARD LVCMOS33} [get_ports {tft_data[0]}]
set_property -dict {PACKAGE_PIN M16 IOSTANDARD LVCMOS33} [get_ports {tft_data[1]}]
set_property -dict {PACKAGE_PIN P14 IOSTANDARD LVCMOS33} [get_ports {tft_data[2]}]
set_property -dict {PACKAGE_PIN T11 IOSTANDARD LVCMOS33} [get_ports {tft_data[3]}]
set_property -dict {PACKAGE_PIN R12 IOSTANDARD LVCMOS33} [get_ports {tft_data[4]}]
set_property -dict {PACKAGE_PIN T14 IOSTANDARD LVCMOS33} [get_ports {tft_data[5]}]
set_property -dict {PACKAGE_PIN T15 IOSTANDARD LVCMOS33} [get_ports {tft_data[6]}]
set_property -dict {PACKAGE_PIN T16 IOSTANDARD LVCMOS33} [get_ports {tft_data[7]}]
set_property -dict {PACKAGE_PIN V17 IOSTANDARD LVCMOS33} [get_ports {sd_cs_n}]
# A0..4 use the digital pins, not the XADC inputs.
set_property -dict {PACKAGE_PIN F5 IOSTANDARD LVCMOS33} [get_ports {tft_rd_n}]
set_property -dict {PACKAGE_PIN D8 IOSTANDARD LVCMOS33} [get_ports {tft_wr_n}]
set_property -dict {PACKAGE_PIN C7 IOSTANDARD LVCMOS33} [get_ports {lcd_dc}]
set_property -dict {PACKAGE_PIN E7 IOSTANDARD LVCMOS33} [get_ports {lcd_cs_n}]
set_property -dict {PACKAGE_PIN D7 IOSTANDARD LVCMOS33} [get_ports {lcd_reset_n}]
