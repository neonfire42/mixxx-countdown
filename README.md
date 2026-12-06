# Mixxx Countdown for Pebble

See how much time is left on both Mixxx decks and feel two distinct vibration pulses when Mixxx raises its **end-of-track warning** for a playing deck. The countdown estimates time to the end at the current tempo. The app shows pauses, loops, and reverse playback. Keep the watch app open for warnings. Set the timing in **Mixxx → Preferences → Waveforms → End of track warning**. Mixxx samples the warning every 150 ms and the phone checks the bridge every 250 ms while the watch app is open. Update the controller mapping, bridge, and watch app together to enable the new warning.

Mixxx sends read-only deck updates to the bridge through a virtual MIDI port. Your phone reads them over local Wi-Fi, then sends them to Pebble over Bluetooth. The runtime works offline.

## Set up the bridge

| Computer running Mixxx | Bridge | Virtual MIDI |
| --- | --- | --- |
| macOS | Menu-bar app or Swift command line | Built-in IAC Driver |
| Linux | Python command line | ALSA sequencer through python-rtmidi |
| Windows | Python command line | A virtual MIDI cable with a port named `Pebble Countdown` |

### macOS

1. In **Audio MIDI Setup → Window → Show MIDI Studio → IAC Driver**, check **Device is online** and add a port called **Pebble Countdown**.
2. Open **Mixxx Bridge.app** from the macOS archive. Click **Mixxx** in the menu bar to see deck status and copy the bridge URL. Allow local network access if prompted. If an older bridge is running in Terminal, stop it first.
3. To build it yourself on macOS, install Xcode Command Line Tools with `xcode-select --install`, then run `sh mac/build-mac-app.sh` from the repo root. Open `dist/Mixxx Bridge.app`. The build targets the Mac’s architecture and macOS 13 or later. The downloadable app targets Apple silicon.

For the command-line version, run `swift mac/bridge.swift`. Use `--demo` to try simulated deck data or `--trace-http` to see incoming connections.

### Linux and Windows

The Python bridge is experimental. Its MIDI parser and HTTP endpoint have automated tests. Live MIDI routing on Linux and Windows still needs hardware testing.

On Debian or Ubuntu, install Python, ALSA development files and build tools, then start the bridge. Select its **Pebble Countdown** MIDI port in Mixxx.

```sh
sudo apt install python3-venv python3-dev build-essential libasound2-dev
python3 -m venv .venv
. .venv/bin/activate
python -m pip install -r portable/requirements.txt
python portable/bridge.py
```

On Windows, create a port named **Pebble Countdown** in a virtual MIDI cable utility, then start the bridge in PowerShell. If Windows Firewall asks, allow access on your private network.

```powershell
py -m venv .venv
.venv\Scripts\python.exe -m pip install -r portable\requirements.txt
.venv\Scripts\python.exe portable\bridge.py
```

### Configure Mixxx and verify the phone connection

1. In Mixxx, select **Preferences → Controllers → Open User Mapping Folder**. Copy both files from [mixxx](mixxx/) into that folder. Reopen Preferences and enable the **Pebble Countdown** mapping on the virtual MIDI port you created.
2. Open `http://127.0.0.1:8765/decks` on the computer. A connected mapping reports `"live":true` even with empty decks. A playing deck exposes `remaining` in seconds and `remainingPercent`, plus Mixxx’s `endOfTrack` warning state with the current mapping.
3. On your phone, open `http://BRIDGE_IP:8765/decks`, using the computer’s Wi-Fi IP. The phone and computer should be on the same trusted network. Allow local-network access for the Pebble phone app if prompted. Keep port 8765 off the public internet.

## Build and install the Pebble app

Set `BRIDGE_URL` in [pebble/src/pkjs/index.js](pebble/src/pkjs/index.js) to the URL that worked on the phone.

- **macOS:** Install Node.js and libpng, then [install uv](https://docs.astral.sh/uv/getting-started/installation/).
- **Ubuntu/Linux:** Install the packages for your distribution from the [Pebble SDK instructions](https://developer.repebble.com/sdk/), including Node.js and npm, and install uv.
- **Windows:** Install Ubuntu under WSL2. Run the Linux instructions inside Ubuntu and clone the project into its Linux filesystem. You can copy the resulting PBW to Windows or install it over LAN from WSL if the phone is reachable.

From the repo root:

```sh
uv tool install --python 3.13 pebble-tool
pebble sdk install 4.44
cd pebble
pebble build
```

In the Pebble phone app, enable **Settings → Phone → Connectivity → Use LAN developer connection**. In **Devices**, turn on **Dev Connection** for the connected watch and note the phone’s address. Run `pebble install --phone PHONE_IP` from the `pebble` directory. The build produces `pebble/build/pebble.pbw`. [Pebble developer connection instructions](https://developer.repebble.com/guides/tools-and-resources/developer-connection/)

## Tests

```sh
swift mac/bridge.swift --self-test
python -m unittest discover -s portable
```
