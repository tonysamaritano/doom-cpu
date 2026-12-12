# Shot keys

Generated from [shot-keys.js](../../tools/viewer/shot-keys.js) by `node tools/film/keys.mjs --write`. Do not edit by hand.

Every value a shot sets on the camera or the renderer. Each value interpolates across only the keys that set it;
an unset value takes its default. A shot with an unknown key or an out-of-range value fails to build.

## Film camera keys (`camera`)

| Key | Group | Range | Default | Meaning |
|---|---|---|---|---|
| `t` | Timing | ≥ 0 s |  | Time of the key. Keys are in increasing time. |
| `anchor` | Pose | string |  | Aim at a layout target: `die`, `pad:<name>`, `pin:<name>`, `macro:<name>`, `cell:<instance>`, `subsystem:<id>`, `art:doom`. Needs `distance`; resolves to `pos` and `look`. |
| `distance` | Pose | > 0 µm |  | Camera distance from the anchor. Between two posed keys the zoom is exponential. |
| `azimuth` | Pose | any ° | `0` | Heading around the anchor. 0 places the camera south of it. |
| `elevation` | Pose | ≥ 0, ≤ 90 ° | `55` | Angle above the die plane. 90 looks straight down. |
| `targetHeight` | Pose | any µm | `0` | Height of the aim point above the substrate. |
| `pos` | Pose | vec3 [DEF x µm, DEF y µm, height] |  | Literal eye position. Set with `look`, or use `anchor`. |
| `look` | Pose | vec3 [DEF x µm, DEF y µm, height] |  | Literal aim point. Set with `pos`. |
| `fov` | Lens | > 0, ≤ 179 ° | `40` | Vertical field of view. |
| `screen` | Lens | ≥ -1, ≤ 1 | `0` | Where the aim point sits across the frame: -1 left edge, 0 centre, 1 right edge. Shifts the lens, so perspective is unchanged. |
| `through` | Motion | flag |  | A middle key of one continuous flight. The runtime replaces its time. |
| `flight` | Motion | flag |  | Fly to the next posed key as a one-mark flight. |
| `ramp` | Motion | > 0, ≤ 0.5 |  | On a flight's first key: each end's share of the easing. |
| `ease` | Motion | flag |  | false makes the span after this key linear (a hard cut uses it). |
| `mode` | Scene | any viewer mode |  | Viewer mode from this key on: silicon, stack, subsystems, io, cycle, power-up, die, wafer. Holds until the next key that sets it. |
| `dissolve` | Scene | > 0 s |  | On a `mode` key: crossfade from the previous mode over this time. Holds until the next key that sets it. |
| `io` | Scene | string |  | I/O mode: the `pad:` or `pin:` anchor to follow. Holds until the next key that sets it. |
| `spacing` | Scene | > 0 | `1` | Vertical exaggeration of the metal stack. Ease it; never jump it near the camera. |
| `strip` | Scene | > 0 µm | `1000` | Delayering height: metal and dielectric above it are etched away. 12 is above every layer, 0.36 leaves the transistors. Stack modes only. |
| `explode` | Scene | ≥ 0, ≤ 1 | `0` | Lift each subsystem onto its own layer. |
| `progress` | Scene | ≥ 0, ≤ 1 | `0` | Power-up mode: how far power has spread. |
| `live` | Scene | ≥ 0, ≤ 1 | `0` | Mix the recorded switching into the subsystem colours. |
| `fade` | Renderer | ≥ 0, ≤ 1 | `1` | Fade from black: 0 black, 1 full picture. |
| `bloom` | Renderer | ≥ 0 | `1` | Bloom strength. |
| `haze` | Renderer | ≥ 0 | `1` | Atmospheric haze strength. |
| `power` | Renderer | ≥ 0 | `1` | Switching glow intensity in the stack. |
| `gain` | Renderer | > 0 |  | Exposure gain. Unset follows `spacing`. |
| `fog` | Renderer | ≥ 0 |  | Depth fog density. Unset uses the stack's own. |
| `focus` | Stages | stages | `[1,1,1,1,1,1,1]` | Visibility per stage (fetch, decode, execute, memory, write back, register file, other). Under 0.01 removes a stage. |
| `lift` | Stages | stages scene units | `[0,0,0,0,0,0,0]` | Height per stage, for an exploded view of the stages. |
| `tint` | Stages | ≥ 0, ≤ 1 | `0` | Switching and held light take the stage colours. |
| `wash` | Stages | ≥ 0 | `0` | Steady glow in each stage's colour. |
| `surface` | Stages | ≥ 0 | `1` | Brightness of bare metal and silicon. Lower it so stage light reads. |
| `dieLight` | Look | ≥ 0, ≤ 1 turns | `0` | Phase of the rotating die light. |
| `texel` | Look | ≥ 0, ≤ 1 | `0` | Texel-pipeline highlight strength. |
| `scope` | Look | ≥ 0, ≤ 1 | `0` | Digital scope opacity. |
| `grid` | Stages | ≥ 0 |  | Visibility of power straps and fill. Unset follows the last `focus` value. |

## Lineup ring keys (`ring`)

| Key | Group | Range | Default | Meaning |
|---|---|---|---|---|
| `t` | Timing | ≥ 0 s |  | Time of the key. Keys are in increasing time. |
| `spin` | Ring | any ° | `0` | Turntable angle. Chip i sits at spin + 360·i/n; 0 faces the camera. |
| `radius` | Ring | > 0 | `2.7` | Ring radius (ring units). |
| `tilt` | Ring | ≥ -90, ≤ 90 ° | `24` | How far the ring camera looks down. |
| `distance` | Ring | > 0 | `9` | Ring camera distance (ring units). |
| `scale` | Ring | > 0 | `2.2` | Sprite size on the ring. |
| `lift` | Ring | any | `0.7` | Raises the ring in frame. |
| `card` | Ring | > 0 | `0.42` | Card size on the ring (1 is the comparison size). |
| `compare` | Ring | ≥ 0, ≤ 1 | `0` | 0 in the lineup, 1 lifted side by side. |
| `callout` | Ring | ≥ 0, ≤ 1 | `0` | Comparison callout reveal. |
| `rowScale` | Row | > 0, ≤ 1 | `0.96` | Horizontal row width as a fraction of the safe frame. Dies share one scale. |
| `rowY` | Row | ≥ 0, ≤ 1 frame heights | `0.66` | Bottom edge of the row's chips, above the cards. |
| `fade` | Renderer | ≥ 0, ≤ 1 | `1` | Fade from black: 0 black, 1 full picture. |

## Lineup chip view keys (`views.<chip>`)

| Key | Group | Range | Default | Meaning |
|---|---|---|---|---|
| `t` | Timing | ≥ 0 s |  | Time of the key. Keys are in increasing time. |
| `mode` | Chip view | die, subsystems |  | die or subsystems. Holds until the next key that sets it. |
| `dissolve` | Scene | > 0 s |  | On a `mode` key: crossfade from the previous mode over this time. Holds until the next key that sets it. |
| `azimuth` | Chip view | any ° | `0` | Heading around the chip. |
| `elevation` | Chip view | ≥ 0, ≤ 90 ° | `90` | Angle above the die plane. |
| `distance` | Chip view | > 0 die spans | `1.75` | Camera distance in die widths (not µm: every chip is framed to its own die). |
| `explode` | Scene | ≥ 0, ≤ 1 | `0` | Lift each subsystem onto its own layer. |
| `emphasis` | Chip view | ≥ 0, ≤ 1 | `0` | Brighten the highlighted subsystem and dim the rest. |
| `select` | Chip view | ≥ 0, ≤ 1 | `0` | Selection pop before the chip lifts out. |
| `redactName` | Chip view | ≥ 0, ≤ 1 |  | Pixelate the name (default: 1 if the chip's `redact` lists it). |
| `redactStats` | Chip view | ≥ 0, ≤ 1 |  | Pixelate the stats line. |
| `redactFps` | Chip view | ≥ 0, ≤ 1 |  | Pixelate the frame rate. |
| `stage` | Placement | ≥ 0, ≤ 1 | `0` | Blend from the lineup or comparison place to the stage rect (stageX, stageY, stageSize). |
| `stageX` | Placement | any frame widths | `0.5` | Die centre on stage. Below 0 or above 1 is off screen. |
| `stageY` | Placement | any frame heights | `0.44` | Die centre on stage. |
| `stageSize` | Placement | > 0 frame heights | `0.6` | Die size on stage. |
| `focus` | Chip view | ≥ 0, ≤ 1 | `0` | Frame the logic core (the non-structural subsystems) instead of the whole die. The sprite holds that region; stageSize sizes it. |
| `aim` | Chip view | ≥ 0, ≤ 1 | `0` | Move the framing onto the comparison's highlighted subsystem, at its layer's height. stageSize then sizes that block. |
| `opacity` | Placement | ≥ 0, ≤ 1 | `1` | Chip and card opacity. |
| `card` | Card | ≥ 0, ≤ 1 | `1` | Card (stats, name and frame rate) opacity. |
| `rate` | Card | ≥ 0, ≤ 1 | `1` | Frame-rate opacity. A chip's `note` replaces its stats line as the rate shows. |

