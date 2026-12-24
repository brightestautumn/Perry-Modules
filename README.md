# Perry-Modules

Hardware plugin repository for **[Perry](https://github.com/brightestautumn/Perry-Peripheral-Manager)**.

Modules run inside Perry's isolated **Luau sandbox (`perry-plugin-host`)** with brokered HID access — zero native compilation or `.so` libraries required.

## Layout

```text
Perry-Modules/
├── catalogue.json              # Plugin catalogue (updated only on merge to main via CI)
├── init_plugin.py              # Local helper to scaffold & validate plugin.luau from manifest.json
├── .github/
│   ├── scripts/build_catalogue.py
│   └── workflows/catalogue.yml
└── <device-slug>/              # Self-contained peripheral module
    ├── manifest.json           # VID/PID/usage_page rules, category, runtime, status, permissions
    ├── plugin.luau             # Sandboxed Luau device driver
    └── assets/
        └── device.png          # Optional device illustration
```

## Contributing a Plugin

1. Create `<device-slug>/manifest.json` with `status` set to `"tested"`, `"untested"`, or `"unverified"`.
2. Initialize the Luau scaffold locally:
   ```bash
   ./init_plugin.py <device-slug> --check
   ```
   `init_plugin.py` intentionally does **not** edit `catalogue.json` locally.
3. Open a pull request against `main`. CI validates every plugin manifest and Luau script on PRs, and regenerates `catalogue.json` automatically only after the PR is merged into `main`.
