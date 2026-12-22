# bedside-omarchy

An iStat Menus–style hardware monitor bar widget and rich popup panel for [Omarchy](https://omarchy.org), powered by the [bedside](https://github.com/theontho/bedside) daemon.

## Features

- **Customizable Top-Bar Widget**:
  - Defaults to a smart readout showing **CPU** and **Memory**, while conditionally revealing **GPU**, **GPU VRAM**, **NPU**, and **Temperature** only when active or warm.
  - **Right-click** the bar widget to cycle presets (`Smart`, `Compute`, `Full`, `CPU+RAM`, `Icon`).
  - **Middle-click** to launch or focus the full `bedside` TUI.
  - Built-in **Settings (`󰒓` or `,`)** with a live bar preview, per-metric `Off` / `Auto` / `Always` visibility rules, label styles (`Compact`, `Tagged`, `Icons`), memory units (`GiB` / `%`), and bar poll interval — persisted directly to `~/.config/omarchy/shell.json`.
- **6-Tab Hardware Panel**:
  1. **Overview (`1`)**: KPI tiles, CPU & Memory sparklines, hybrid E/P/S core clusters, GPU & NPU cards, Power & 24h energy/cost summary (including `+W` charging badges), and dual-channel Disk R/W + Network ▼/▲ graphs across `1m` / `15m` / `1h` / `24h`.
  2. **Procs (`2`)**: Top processes from `bedside top` sortable by CPU, RAM, Disk, and GPU (with per-process GPU % and VRAM).
  3. **Sensors (`3` / `s`)**: Live grouped hardware sensors queried directly from `bedside`'s read-only Protocol 4 socket (`CPU`, `GPU`, `NPU`, `Core Clocks`, `SoC`, `Memory`, `Drives`, `Battery`, `Board & PMIC`, `Fans`, `Power`) with instant search and category filters.
  4. **Silicon (`4`)**: Per-core grid with E/P/S tier tags and per-core temperatures, detailed GPU/NPU sparklines, and thermals/fans.
  5. **Fleet (`5` / `f`)**: Parallel live overview of your local machine and all `[hosts]` configured in `~/.config/bedside/config.toml` with total fleet wattage, sort chips, and 1-click drill-down into any remote host.
  6. **System (`6`)**: Filesystems, dual-channel Disk & Network history graphs, Block Devices & SMART health, Network Interfaces & Wi-Fi PHY stats, deduplicated Listening Ports, Timeline Marks (plus inline `󰃄` / `m` mark composer), and Daemon/History DB info.

## Requirements

- [Omarchy](https://omarchy.org) desktop (`omarchy-shell`)
- [bedside](https://github.com/theontho/bedside) installed in `PATH` with `bedside service enable` running
- Python 3 (stdlib only, used by `helpers/bedside-bridge.py` for Protocol 4 sensors and parallel fleet polling)

## Install

```sh
omarchy plugin add https://github.com/theontho/bedside-omarchy.git --enable
```

Update later with:

```sh
omarchy plugin update theontho.bedside
```

Move it anywhere on the bar with:

```sh
omarchy bar move theontho.bedside --before omarchy.monitor
```

## Keyboard Shortcuts (when panel is open)

- `1`–`6` or `←`/`→`: switch tabs (`s` = Sensors, `f` = Fleet)
- `,`: toggle top-bar Settings
- `m`: drop a timeline mark (`bedside mark`)
- `r`: refresh immediately
- `t`: open `bedside` TUI for the active host
- `Tab` / `Shift+Tab`: switch to neighboring Omarchy bar panels
- `Esc`: close settings/search/panel

## Development & Tests

```sh
omarchy plugin validate .
node tests/model.test.js
python3 tests/bridge.test.py
omarchy agent look plugin .
```

## License

MIT, see [LICENSE](LICENSE).
