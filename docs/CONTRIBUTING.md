# Contributing Modules to `Perry-Modules`

Follow these rules to keep `Perry-Modules` fast, safe, trustworthy, and bloat-free.

---

## 1. Hard Rules (PRs Violating These Will Be Rejected)

1. **Luau only — zero native code:** Every module must use `"runtime": "luau"`, `"sdk_abi": "1.0"`, and a text `module.luau` script under `512 KiB`. No `.so`, `.dll`, C/C++/Rust sources, `CMakeLists.txt`, or bytecode.
2. **Zero network usage:** Modules run in a networkless sandbox. Do **not** set `"requires_internet": true`, add update checkers, embed telemetry, or try to shell out or access sockets.
3. **Mandatory honest `status` field:** Every `manifest.json` must declare:
   - `"tested"` — **only** if you physically tested the module on the real hardware listed in `matches[]`.
   - `"untested"` — drafted from captures/specs, awaiting real-device testing.
   - `"unverified"` — early stub or placeholder (displays as red **Placeholder** badge).
4. **Safety-gate unverified hardware writes:** Any `"untested"` or `"unverified"` module **must** keep `local VERIFIED_HW = false` and refuse destructive/unverified writes until confirmed on real hardware.
5. **Simulator-safe:** Guard all hardware calls with `if ctx and ctx.device and ctx.device.simulated then return ... end` so `perry-modctl simulate` and `--check` always succeed offline.
6. **Least-privilege HID access:**
   - Declare only the permissions you use (`"hid"`, `"telemetry"`, `"uinput"`).
   - Always populate `allowed_report_ids` with the exact report IDs the device uses.
   - Do **not** request `"firmware_update"` unless strictly required and reviewed.
   - Do **not** enable `"keyboard_remap": true` unless specifically intended and clearly documented.
7. **Never edit `catalogue.json` locally:** CI runs `build_catalogue.py --validate-only` on pull requests and rebuilds `catalogue.json` automatically **only** after merge to `main`.
8. **No UI code or bloat:** Perry renders all UI from `M.describe(ctx)`. Keep `module.luau` focused strictly on protocol logic, state validation, and descriptors — no dead helpers, raw pcap dumps, debug logs, screenshots, or unused files.
9. **Only `README.md` at repo root:** Keep extra docs in `docs/` (and avoid adding extra `.md` files inside individual module directories).
10. **Privacy & clean metadata:** Never commit personal names, emails, serial numbers, or local filesystem paths inside manifests, scripts, or assets.

---

## 2. Image & Artwork Rules

Good artwork makes Perry feel native while keeping RAM and repo size small:

- **Allowed formats:** `.svg`, `.png`, `.jpg`, or `.webp` placed under `<device-slug>/assets/` (recommended filename: `assets/device.png` or `assets/device.svg`).
- **Transparent background:** Use clean cutouts with transparent margins — Perry auto-crops using opaque bounds (`content_uv`).
- **Keep file sizes lean:** Aim for **`<= 200 KiB`** (hard guideline; compress PNGs/WebPs). Perry downscales rasters larger than **`640px`** on load anyway, so shipping giant 4K images only bloats git history.
- **No copyrighted branding bloat or watermarks:** Use clean product renders/illustrations suitable for redistribution and keep upright symmetrical orientation so Controls callouts align cleanly on left/right.
- **Calibrate anchors properly:** Run `perry-modctl pick-anchors ./<device-slug>` and commit the resulting normalized `0.0..1.0` `(anchor_x, anchor_y)` coordinates in `module.luau`.

---

## 3. Standard Module Structure

```text
<device-slug>/
├── manifest.json       # Kebab-case slug matching folder name
├── module.luau         # Validated by perry-module-host --check
└── assets/
    └── device.png      # Optional, lean, transparent illustration
```

---

## 4. Before Opening a PR

```bash
# 1. Scaffold or validate manifest
./init_module.py <device-slug> --check

# 2. Check repository-wide manifest rules (without touching catalogue.json)
python3 .github/scripts/build_catalogue.py --validate-only

# 3. Validate and simulate in Perry
perry-modctl validate ./<device-slug>
perry-modctl simulate ./<device-slug>
```

---

## 5. PR Checklist

- [ ] Folder name matches `manifest.slug` (kebab-case)
- [ ] `"runtime": "luau"`, `"sdk_abi": "1.0"`, `"entry_script": "module.luau"`, `"requires_internet": false`
- [ ] `"status"` accurately reflects testing (`tested` / `untested` / `unverified`)
- [ ] `VERIFIED_HW = false` if not tested on real hardware
- [ ] `allowed_report_ids` populated with minimal report IDs
- [ ] Works cleanly in simulator mode (`perry-modctl simulate`)
- [ ] Artwork (if included) is transparent, lean, and calibrated with `pick-anchors`
- [ ] No unused files, pcap dumps, native binaries, or personal info
- [ ] `catalogue.json` is **not** modified in the PR
- [ ] Mention the hardware tested (and whether any category/feature is experimental)
