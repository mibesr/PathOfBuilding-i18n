# PathOfBuilding-i18n

**English** | [简体中文](README.zh-CN.md)

**PathOfBuilding-i18n** is a cross-platform (**macOS**, **Windows**, and **Linux**), multi-language edition of Path of Building supporting both **Path of Exile 1** and **Path of Exile 2**.

Originally forked from `PathOfBuilding-Mac`, this project has diverged significantly in its cross-platform architecture, custom `SimpleGraphic` engine fork, and hot-reloadable localization pipeline, and is now maintained as an **independent repository**.

## Key Features

- **Cross-Platform & Multi-Architecture**: Native support for macOS (`arm64` Apple Silicon & `x86_64` Intel), Windows, and Linux.
- **Dual-Game Support**: Supports both **PoE 1** and **PoE 2**.
- **Built-in Multi-Language UI & Dictionaries**: Supports **English**, **简体中文**, **繁體中文**, and **한국어** with in-app language pack updates and user-extensible JSON dictionaries (`i18n/custom/`).
- **Custom `SimpleGraphic` Engine Fork**: Native engine-level UTF-8 `OnChar` input, OS CJK font fallbacks (CoreText / Windows GDI / Fontconfig), and ANGLE/Metal rendering on macOS.
- **Seamless In-App Updates**: Integrates language pack pre-downloading, changelog merging, and restart-free dictionary hot-reloading directly into PoB's native update flow.

## Shortcuts & Environment Overrides

- **`F2` / `Ctrl+L` / `Cmd+L`**: Open the language selector popup with live download & loading progress.
- **`F4` / `Ctrl+Shift+D` / `Cmd+Shift+D`**: Display real-time CPU%, memory usage, and translation cache diagnostics (popup & console).
- **`Ctrl+Shift+C` / `Cmd+Shift+C`**: Toggle the built-in developer console.
- **Clipboard Reverse Translation**: Automatically translates localized affixes/items back to English when pasting into trade or crafting tools.
- **Environment Variables**:
  - `POB_LOCALE`: Override startup language (`en`, `zh-rCN`, `zh-rTW`, `ko-KR`).
  - `POB_GAME`: Override target game (`poe1`, `poe2`).

## Legacy Passive Tree Data (`TreeData`)

To keep release packages lightweight, older passive tree versions (`TreeData`) are trimmed by default. If you import a legacy build and PoB reports missing passive tree data, you can temporarily enable the native upstream file checker via `prefs.json`:

1. Close Path of Building and open your `prefs.json` configuration file:
   - **macOS**: `~/Library/Application Support/PathOfBuilding-i18n/pob-i18n/prefs.json` (or `PathOfBuilding-i18n-PoE2` for PoE 2)
   - **Windows**: `%APPDATA%\Path of Building\pob-i18n\prefs.json` (or `Path of Building - PoE2` for PoE 2)
   - **Linux**: `~/.local/share/Path of Building/pob-i18n/prefs.json` (or `Path of Building - PoE2` for PoE 2)
2. Set `"debug_native_update"` to `true`:
   ```json
   {
     "debug_native_update": true
   }
   ```
3. Launch Path of Building, click **"Check for Update"** in the bottom-left corner, and apply the update to automatically download the missing `TreeData` files.
4. Once completed, close the app and change `"debug_native_update"` back to `false`.

## Download & Installation

Download the latest release package for your platform from the **Releases** page:

- **macOS**: Open the `.dmg` (`arm64` or `x86_64`) for PoE 1 or PoE 2 and drag the app to `/Applications`.
- **Windows / Linux**: Extract the release archive and run the `PathOfBuilding` executable.

- **macOS**: Open the `.dmg` (`arm64` or `x86_64`) for PoE 1 or PoE 2 and drag the app to `/Applications`.
  > **Note (Unnotarized Build)**: If macOS Gatekeeper warns that the app is damaged or from an unidentified developer on first launch, run the following command in Terminal to clear the quarantine attribute:
  > ```bash
  > xattr -cr "/Applications/Path of Building.app" "/Applications/Path of Building - PoE2.app" 2>/dev/null || true
  > ```

## Credits

- **[stevschmid/PathOfBuilding-Mac](https://github.com)**: Original upstream macOS port that laid the foundation for this project's CMake build pipeline and macOS integration.
- **[PathOfBuildingCommunity](https://github.com)**: For the official Path of Building (PoE 1 & PoE 2) Lua core and `SimpleGraphic` engine.
- **[Hsiung-Shao/PobTools-zh](https://github.com)**: For the non-invasive Lua localization framework and community translation datasets (MIT License).
- **[PR #98](https://github.com)** by `@velomeister`: For the cross-platform Linux/GLFW groundwork in `SimpleGraphic`.

## Issues & License

Because this repository is maintained independently from upstream, please report any bugs or platform-specific issues directly in this repository's **Issues** tab. Licensed under the [MIT License](LICENSE).
