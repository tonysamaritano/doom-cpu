# Active-high BTN0 on the Arty itself, independent of RESET and the LCD keys.
set_property -dict {PACKAGE_PIN D9 IOSTANDARD LVCMOS33} [get_ports {btn0}]
