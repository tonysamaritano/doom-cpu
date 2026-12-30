# Direct Ethernet client

Use [the console guide](../../firmware/nuttx/README.md#ethernet-game) for setup. `doom://10.0.0.1` is a client argument. It does not register a system URL handler. The Mac client binds the direct /30 interface. Keep the cable private. Neither the stream nor the separate Telnet shell authenticates users.

For a live throughput check, run `build/targets/doom-stream/doom-stream --headless doom://10.0.0.1` from the repository root. It sends neutral input and exits after 1,051 complete pictures. FPS covers the 1,050 intervals between them. Skips count gaps in the transmitted frame numbers. This excludes draws the board skipped before transmission. The game continues when the client disconnects.

## Browser viewer

Build `doom-stream` first. Use Python with `websockets` installed (tested with Python 3.11 and websockets 12.0). Start one [local bridge](viewer.py) from the repository root and open [the player](http://127.0.0.1:5029/).

```sh
python3.11 src/doom-stream/viewer.py
```

For the [UAC launchers](../../firmware/nuttx/README.md#watching-the-console), one connection follows the display from Home through launch, pause and return. The active page also sends its current controls when a complete picture arrives and the regular timer is overdue. This keeps a background tab connected while it can still process video.

For a recorded simulation, append `--replay build/targets/nuttx-doom-stream/demo1/short.mii` after [building the recording](../../firmware/nuttx/README.md#ethernet-game). Replay loops at 35 FPS with input disabled.

The bridge uses the SDL client's native decoder. Each WebSocket picture carries the frame number, RGB565 palette and 64,000 indices. The return message carries the last three input fields [below](#protocol-version-1). Closing the last tab releases the game connection. Stop the bridge with Ctrl+C before running the SDL client.

Click the picture to capture the mouse. Escape releases it. Use M for the menu and Tab for the map with the picture focused. Gamepads use the SDL window.

### Play from a phone

The bridge defaults to loopback. To share the same game with one phone, start it with the Mac's Wi-Fi address and network prefix. For example, on a private /24 network run

```sh
python3.11 src/doom-stream/viewer.py --lan 192.168.1.8/24
```

Open the printed phone link on the same Wi-Fi. Keep it private. The link gives control over plain HTTP and changes when the bridge restarts. Leave the Arty on its direct cable. The Mac shares decoded pictures and game input only.

Rotate to landscape for controls beside the picture. Drag the left stick to move and strafe. Push to the rim to run. Swipe the picture or drag Fire to turn, or hold either arrow. Use opens doors. Arms selects a weapon. In menus use the stick vertically and Fire to confirm.

The Mac watches while the phone plays. Hide or close the phone tab to return control. The [relay](relay.py) releases held buttons on each handoff and keeps only the newest queued picture per viewer.

## Player controls

| Action | Keyboard and mouse | SDL gamepad |
|---|---|---|
| Move forward or back | W/S or up/down | Left stick or D-pad up/down |
| Strafe | A/D, or Alt and turn | Left stick or shoulders |
| Turn | Mouse or left/right | Right stick or D-pad left/right |
| Fire or confirm | Left click or Space | A or right trigger |
| Use | Right click or E | B |
| Run | Shift | X |
| Map | Tab | Y |
| Menu, pause | Escape, P | Start, Back |
| Weapon | 1–7 | Keyboard |

Enter confirms, Backspace backs up and Y/N answer prompts. F10 or closing the window disconnects the client. Losing focus releases held controls. Reconnect to resume the running game.

## Protocol, version 1

One board at `10.0.0.1` and one client at `10.0.0.2`. Integers use network byte order. Sequence numbers wrap modulo 2³². The [shared header](protocol.h) defines field sizes and control bit positions.

1. Bind client UDP port 5027 before opening TCP port 5026 on the board. Send `DCS1` and a fresh 32-bit session ID. Expect `IDX1` and the same ID. Leave TCP open. The game runs on the panel before you connect. The board resolves the peer through NuttX ARP and enables video after sending the complete reply.
2. Each video datagram from UDP 5027 starts with `IDX1`, session, frame number and a 16-bit part. Parts 0–49 each carry four consecutive rows of 320 indices. Part 50 carries all 256 RGB565 colors. The [receiver](frame.hpp) holds two frame numbers, ignores duplicates and displays only complete frames, scaled to 4∶3. There is no retransmission, audio or dependence on the previous picture.
3. Send UDP to port 5028. Each 24-byte packet contains `INP1` followed by five 32-bit fields — session, sequence, held buttons, press toggles and cumulative horizontal mouse motion. Toggle a button’s bit on every press. One short tap survives a lost packet, two presses between samples can cancel. Later state repairs a lost release. The client sends changes immediately, limits motion updates to about 35 Hz and repeats idle state every 80 ms.
4. Only newer, matching input from the direct peer renews the lease. The game samples up to four packets per tic. It releases controls after 200 ms without valid input and frees the session after a closed connection or two seconds of silence.

See the [hardware path](../../docs/architecture/arty-a7-soc.md#indexed-ethernet-video) and [measurements](../../docs/results/arty-stream.md).
