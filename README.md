# AffinityTouchBar

Open-source macOS Touch Bar companion for **Affinity** (Affinity v3 by Canva + Affinity Designer / Photo / Publisher v1 & v2), built natively in Swift as a **Universal Binary (`arm64` + `x86_64`)** for **all Touch Bar MacBook Pro models** (2016–2020 Intel & Apple Silicon M1/M2).

![macOS](https://img.shields.io/badge/macOS-Universal-black) ![Architecture](https://img.shields.io/badge/Arch-arm64%20%2B%20x86__64-blue) ![License](https://img.shields.io/badge/License-MIT-green)

---

## Download & Cara Pasang di MacBook (Mudah, Tanpa Coding)

### 1. Download File `.dmg`
- Buka halaman [**Latest Release (v1.0.0)**](https://github.com/ihsanelfikrie/affinity-touchbar/releases/latest)
- Download **`AffinityTouchBar-Universal-macOS.dmg`** *(ukuran ~1 MB, sudah mendukung MacBook Touch Bar **Intel & Apple Silicon M1/M2**)*.

### 2. Pindahkan ke Applications
- Klik dua kali file `.dmg` yang barusan didownload.
- Seret ikon **`AffinityTouchBar.app`** ke dalam shortcut folder **`Applications`** di sebelah kanannya.

### 3. Buka Pertama Kali *(Jika Diblokir Gatekeeper macOS)*
Karena app ini open-source gratis (tidak lewat Mac App Store), macOS akan memunculkan peringatan keamanan pada pembukaan pertama:
- **Cara GUI (tanpa Terminal):**
  1. Buka **`Applications`** ➔ klik dua kali **`AffinityTouchBar`**.
  2. Jika muncul pop-up *"AffinityTouchBar cannot be verified"* / *"cannot be opened"*, klik **Done** / **OK**.
  3. Buka **System Settings ➔ Privacy & Security**, scroll ke bawah ke bagian **Security**, lalu klik tombol **Open Anyway** (masukkan password/Touch ID Mac).
- **Jika muncul pesan *"AffinityTouchBar is damaged and can't be opened"*:**
  Buka aplikasi **Terminal** bawaan Mac, paste perintah di bawah ini, lalu tekan Enter:
  ```bash
  xattr -cr /Applications/AffinityTouchBar.app
  ```
  Setelah itu buka lagi **`AffinityTouchBar`** dari Applications—langsung aman berjalan.

### 4. Aktifkan Izin Accessibility *(Wajib Agar Tombol & Slider Berfungsi)*
Saat pertama dibuka, app akan meminta izin Accessibility agar bisa mengirim shortcut & membaca menu Affinity:
1. Buka **System Settings ➔ Privacy & Security ➔ Accessibility**.
2. Nyalakan toggle **`AffinityTouchBar`** (atau klik ikon **`+`** jika belum ada, lalu pilih `Applications/AffinityTouchBar.app`).
3. **Selesai!** Ikon Touch Bar akan muncul di **Menu Bar atas Mac**. Tekan **`Cmd + ,`** dari menu tersebut untuk buka **Dashboard**, atau langsung buka **Affinity**—Touch Bar akan menyala otomatis.

<details>
<summary>🇬🇧 Quick Install Guide (English)</summary>

1. Download **`AffinityTouchBar-Universal-macOS.dmg`** from [**Latest Releases**](https://github.com/ihsanelfikrie/affinity-touchbar/releases/latest).
2. Open the `.dmg` and drag **`AffinityTouchBar.app`** into **`Applications`**.
3. First launch (non-notarized open-source app): if macOS warns about unidentified developer, click **Done**, go to **System Settings → Privacy & Security → Open Anyway**. If macOS says the app *"is damaged"*, clear the download quarantine attribute in Terminal:
   ```bash
   xattr -cr /Applications/AffinityTouchBar.app
   ```
4. Enable **`AffinityTouchBar`** under **System Settings → Privacy & Security → Accessibility**, then launch **Affinity**—your Touch Bar will switch automatically!

</details>

---

## Why This Exists

Adobe Photoshop shipped contextual Touch Bar sliders for brush size, opacity, and layer properties, while modern **Affinity (`com.canva.affinity`)** has no customizable Touch Bar studio controls, brush sliders, boolean actions, or preset bars. **AffinityTouchBar** bridges that gap as a lightweight menu bar helper that automatically activates when Affinity is frontmost and restores your normal Touch Bar as soon as you switch apps.

## Features

- **Visual Dashboard & Touch Bar Customizer (`Cmd + ,`)**:
  - Live interactive Touch Bar preview strip inside the app (clickable controls, width budget meter for both Software-Esc & Physical-Esc MacBooks).
  - **Dashboard Builder**: Add, duplicate, reorder, and color-code Modes (`Studios`, `Artboard`, `Brush`, `Vector`, `Text`, `Color`, `Macro`, or custom modes) and controls.
  - **Visual Sequence Macro Builder**: Edit multi-step actions visually with custom delays, reorder steps, and one-click Golden Ratio (`1.618`) examples.
  - **Built-in Affinity Action Catalog**: Pick from 32+ ready-made Affinity actions, Artboard templates, sliders, studio switches, and adjustments.
  - **Raw JSON Studio**: Edit, format, validate, and apply full JSON configuration directly inside the app alongside Import / Export JSON.
  - **Test Live from Dashboard**: Test any action or Artboard template immediately against the running Affinity app.
- **1-Tap Fast Artboard, Ordered Carousel & Safe Area Guides**:
  - Dedicated **Artboard** mode on Touch Bar (`3:4`, `9:16`, `1:1`, `3×Car`, `Urut`, `Safe ▾`, `All ▾`, `→AB`, `New…`) + **Artboard Templates** studio tab in the Dashboard.
  - Create reusable single artboards (`IG Feed 3:4 1080×1440`, `Story 9:16`, `Square 1:1`, `YouTube 16:9`, `Print A4`, or custom `W × H`), **Seamless Carousels** (`3240×1440`), and **Ordered Multi-Artboard Grids** (`5× Urut` producing separate `Slide 01`–`Slide 05` artboards).
  - **Auto-Rename & Sort Artboards (`Urut` / `Rapikan Urut`)**: 1-tap script runner sorts artboards visually (top-to-bottom, left-to-right), renames them sequentially (`Slide 01`, `Slide 02`, ...), and syncs layer stack / PDF export order in one undo step.
  - **1-Tap Safe Area Guide Generator (`Safe 3:4`, `Safe 9:16`, `Safe 1:1`, `Safe 3×`)**: Pastes crisp translucent danger zones, Reels/TikTok UI clearance, IG `1:1` profile grid crop preview, carousel fold dividers, and rule-of-thirds guides, then auto-groups & locks the overlay layer cleanly.
  - **1-Tap Auto-Center (`Center` H + V)**: Centers any selected object/group horizontally & vertically to the active Artboard in a single tap from **Vector**, **Text**, and **Macro** modes.
- **Compatible Across All Touch Bar MacBooks**:
  - **Intel 2016–2019 (Software Esc)** & **Intel 2019 16" / 2020 13" / Apple Silicon M1 & M2 (Physical Esc)**: Automatically adjusts layout width for models with software `Esc`, and offers both **Standard (`placement = 0`)** and **Full-Width Expanded (`placement = 1`)** layouts (automatically adding a compact `esc` key on software-Esc models in expanded mode).
  - **macOS 10.15 Catalina through macOS 27+**: SF Symbols use `@available(macOS 11.0, *)` with clean text fallbacks on Catalina, plus legacy `presentSystemModalFunctionBar` fallback in [TouchBarBridge.swift](Sources/TouchBarBridge.swift).
- **Scrollable Touch Bar with Pinned Sliders**:
  - Horizontally scrollable action ribbon (`NSScrollView`) lets you pack dozens of tools, studios, vector booleans, and artboard presets directly onto the Touch Bar (with optional Popover Overflow mode in Dashboard settings).
  - Continuous sliders (**Brush Size**, **Font Size**, **Opacity**) remain **pinned stationary outside** the scroll strip so dragging sliders never triggers accidental horizontal Touch Bar scrolling.
- **Smooth Brush & Typography Controls**:
  - Direct-touch infinite **Brush Size** jog scrubber (`[` / `]`, customizable sensitivity) with zero jitter.
  - Buffer-safe **1–100% Opacity** slider (`120ms` debounce + 2-digit keystroke burst) so exact percentages (`37%`, `65%`, `100%`) land accurately in Affinity.
  - Direct-touch **Font Size** jog scrubber (`Cmd+Shift+,/.`, tap edges for ±1pt precise steps) + **Golden Ratio (`1.618`)** Touch Bar & Affinity-only global shortcuts (`Ctrl+Opt+↑` = `*1.618`, `Ctrl+Opt+↓` = `/1.618`, `Ctrl+Opt+D` = Duplicate + `/1.618`, `Ctrl+Opt+←/→` = Font step).
  - Exact 2-decimal `* 1.618` and `/ 1.618` Affinity v3 JS scripts (e.g. `10 pt / 1.618 = 6.18 pt`, `6.18 pt * 1.618 = 10 pt`) bundled in [AffinityScripts/](AffinityScripts).
- **On-Screen Mini HUD & Auto-Sleep Recovery**: Subtle translucent confirmation pill and automatic Touch Bar restoration after Mac sleep/wake.

## Requirements

- Any MacBook Pro with Touch Bar (Intel 2016–2020 or Apple Silicon M1/M2 13-inch)
- **Accessibility Permission** (`System Settings -> Privacy & Security -> Accessibility`) so keystrokes (`CGEvent`) and Affinity menu triggers (`AXUIElement`) work reliably.

> **Note on Distribution & Rebuilding Locally**:
> - Because macOS restricts global Touch Bar rendering to private AppKit/`DFRFoundation` APIs (same as MTMR and Pock), this app is non-sandboxed and distributed outside the Mac App Store.
> - Local builds use ad-hoc signing (`codesign --sign -`) unless `SIGN_IDENTITY="Your Certificate Name"` is set. When an ad-hoc build is recompiled, macOS TCC binds the previous Accessibility toggle to the old binary hash (`CDHash`). If the app asks for Accessibility again after rebuilding, select **AffinityTouchBar** in *System Settings -> Privacy & Security -> Accessibility*, click **-** (remove), then click **+** to re-add `AffinityTouchBar.app` and restart the app.
> - **Toolchain Note**: Building on GitHub Actions (`macos-15` Xcode) targets `x86_64` down to `macOS 10.15` and `arm64` down to `11.0`. Building locally with newer Apple Command Line Tools that omit `x86_64` static compatibility libs automatically sets the `x86_64` slice to `13.0` and `arm64` to `11.0`.

## Build From Source (No Full Xcode Required)

```bash
chmod +x build.sh
./build.sh --run
```

To build a shareable Universal `.dmg` installer and `.zip`:

```bash
./build.sh --zip --dmg
```

## Credits & License

Created by **Muhammad Nur Ihsan** (`@ihsanelfikrie_`). Released under the [MIT License](LICENSE).
