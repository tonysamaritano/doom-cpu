# OpenROAD-flow-scripts Nangate45 platform at an immutable upstream revision.
# Upstream license:
# https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts/blob/58710a4b342a6f8b3e4b1a87b51def0e2121bcc6/flow/platforms/nangate45/LICENSE
set(platform_revision 58710a4b342a6f8b3e4b1a87b51def0e2121bcc6)
set(platform_base_url
    "https://raw.githubusercontent.com/The-OpenROAD-Project/OpenROAD-flow-scripts/${platform_revision}/flow/platforms/nangate45"
)

set(platform_asset_roles LIBERTY TECH_LEF CELL_LEF)
set(platform_asset_lef_roles TECH_LEF CELL_LEF)
set(platform_asset_LIBERTY_path "lib/NangateOpenCellLibrary_typical.lib")
set(platform_asset_LIBERTY_sha256 8d540a4d4cf6d09d27c87ad067857a9c0c2eeb023ab7a56e058cd3113db4e9b1)
set(platform_asset_TECH_LEF_path "lef/NangateOpenCellLibrary.tech.lef")
set(platform_asset_TECH_LEF_sha256 834a79295054cd4209178d1bade67c353863c47bb4b3c22ee38b862b7cec37f2)
set(platform_asset_CELL_LEF_path "lef/NangateOpenCellLibrary.macro.lef")
set(platform_asset_CELL_LEF_sha256 840b01e500826096d1edcc752350834da647fdbf360798f243f8122b52b357c3)
