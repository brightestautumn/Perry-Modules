# Perry-Modules

External sandboxed **Luau** device modules for **[Perry](https://github.com/brightestautumn/Perry-Peripheral-Manager)**.

Modules execute inside Perry's isolated **`perry-module-host`** subprocess with brokered HID access — no native compilation, no `.so` libraries, no filesystem access, and no network usage.

---

## How It Works

1. Perry scans installed module directories for `manifest.json` files and matches attached USB/HID devices via `libudev` (see [Installation](https://github.com/brightestautumn/Perry-Peripheral-Manager#installation)).
2. Opening a device spawns `perry-module-host` with the module's `module.luau` script inside a strict Luau sandbox (`16 MiB` RAM cap, `2M`-op watchdog, `PR_SET_NO_NEW_PRIVS`, `RLIMIT_FSIZE=0`) — see [Architecture & Security Model](https://github.com/brightestautumn/Perry-Peripheral-Manager/blob/main/docs/ARCHITECTURE.md).
3. Modules declare device capabilities, artwork, controls, lighting, and performance items via `M.describe(ctx)`. Perry renders the entire UI natively in Rust — see [UI Guide](https://github.com/brightestautumn/Perry-Peripheral-Manager/blob/main/docs/UI_GUIDE.md).
4. Hardware packets flow through Perry's HID broker (`perry.send_feature`, `perry.get_feature`, `perry.write_output`, `perry.read_input`) and must pass `allowed_report_ids` and packet safety checks — see [API Reference](https://github.com/brightestautumn/Perry-Peripheral-Manager/blob/main/docs/API_REFERENCE.md).

---

## Repository Layout

```text
Perry-Modules/
├── catalogue.json              # Module index (updated automatically only on merge to main)
├── init_module.py              # Local helper to validate manifest.json & scaffold module.luau
├── perry.d.luau                # Luau type definitions for editor autocomplete (luau-lsp)
├── docs/
│   └── CONTRIBUTING.md         # Module rules (no bloat, images, no network, status, PR flow)
├── .github/
│   ├── scripts/build_catalogue.py
│   └── workflows/catalogue.yml
└── <device-slug>/
    ├── manifest.json           # VID/PID rules, category, runtime="luau", status, permissions
    ├── module.luau             # Sandboxed Luau driver
    └── assets/
        └── device.png          # Optional lightweight artwork (.svg, .png, .jpg, or .webp)
```

---

## Included Modules & Support Status

| Device | Folder | Type | Status |
|---|---|---|---|
| **EvoFox Phantom Air** | `evofox-phantom-air/` | `mouse` | **Tested** (green) |

> Only `mouse` has a hardware-verified module right now. `keyboard`, `gamepad`, `headset`, `speaker`, `mic`, `monitor`, and `other` categories are **experimental** — mark any unverified submission `"untested"` (yellow) or `"unverified"` (red **Placeholder**). Full matrix: [Supported Devices & Status](https://github.com/brightestautumn/Perry-Peripheral-Manager/blob/main/docs/SUPPORTED_DEVICES.md).

---

## Quick Start

1. Create `<device-slug>/manifest.json` with `"runtime": "luau"`, `"sdk_abi": "1.0"`, `"requires_internet": false`, and mandatory `"status"` (`"tested"` | `"untested"` | `"unverified"`).
2. Scaffold and validate locally (does **not** touch `catalogue.json`):

   ```bash
   ./init_module.py <device-slug> --check
   ```

3. Verify, simulate, and calibrate anchors with Perry:

   ```bash
   perry-modctl validate ./<device-slug>
   perry-modctl simulate ./<device-slug>
   perry-modctl pick-anchors ./<device-slug>
   ```

4. Read [docs/CONTRIBUTING.md](docs/CONTRIBUTING.md) and open a PR against `main`. CI validates PRs with `--validate-only`, and regenerates `catalogue.json` automatically only after merge to `main`.

---

## Documentation

| Document | Contents |
| --- | --- |
| [Module Contributor Rules](docs/CONTRIBUTING.md) | Hard rules (Luau-only, zero network, mandatory `status`, artwork limits, no local `catalogue.json` edits) |
| [Luau Type Definitions (`perry.d.luau`)](perry.d.luau) | Autocomplete & types for `perry.*`, `PerryContext`, `PerryState`, and `PerryDescriptor` |
| [Module Developer Guide](https://github.com/brightestautumn/Perry-Peripheral-Manager/blob/main/docs/MODULE_GUIDE.md) | Package layout, `manifest.json`, `init_module.py`, `module.luau`, anchor calibration, CI |
| [API Reference](https://github.com/brightestautumn/Perry-Peripheral-Manager/blob/main/docs/API_REFERENCE.md) | Exact `manifest.json`, `perry.*`, `M.*` hooks, descriptors, timeouts, broker policy |
| [UI Architecture & Module UI Guide](https://github.com/brightestautumn/Perry-Peripheral-Manager/blob/main/docs/UI_GUIDE.md) | How Perry renders UI and how modules declare controls, lighting, and performance UI |
| [Supported Devices & Status](https://github.com/brightestautumn/Perry-Peripheral-Manager/blob/main/docs/SUPPORTED_DEVICES.md) | Verified hardware table and experimental category/widget matrix |
| [Architecture & Security Model](https://github.com/brightestautumn/Perry-Peripheral-Manager/blob/main/docs/ARCHITECTURE.md) | Core workspace, Luau sandbox limits, HID broker, XDG paths |
| [Installation](https://github.com/brightestautumn/Perry-Peripheral-Manager#installation) | AppImage, tarball, OS/distro dependencies, build, `udev`, `perry-inputd`, uninstall |
| [Core Contributing Guide](https://github.com/brightestautumn/Perry-Peripheral-Manager/blob/main/docs/CONTRIBUTING.md) | Core app rules, tests, anti-bloat guidelines |
