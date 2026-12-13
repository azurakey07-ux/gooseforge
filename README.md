# GooseForge — 100% Pure-Goose Own-AI 2D & 3D Asset Engine

**GooseForge** adalah generator aset **Game 2D**, **Game 3D**, dan **UI & Desain** (CLI + Native Desktop Studio GUI dalam **1 binary native**) yang dibangun menggunakan bahasa sistem baru **[Goose (`aardappel/goose`)](https://github.com/aardappel/goose)** — **100% offline, tanpa AI luar, tanpa API key, tanpa Python runtime**, super ringan (~30–60 MB RAM) untuk laptop solo dev 8GB RAM, dan siap pakai untuk **Unity**, **Unreal Engine**, dan **Blender**.

## Fitur Unggulan

- **Otak AI Buatan Sendiri di Pure Goose (`.gbrain`)**:
  - **Custom Neural Core dari Nol** ([src/neural.goose](src/neural.goose)): Dense MLP kontigu *zero-heap* dengan backpropagation analitik (Cross-Entropy & MSE).
  - **Neuro-Symbolic Bilingual Brain (ID & EN)** ([src/brain.goose](src/brain.goose)): Memahami prompt bahasa Indonesia maupun Inggris (*"pedang kristal api low poly"*, *"menara batu kastil"*, *"ramuan darah pixel art"*) ke 16 arketipe modular.
  - **Self-Supervised Depth MLP**: Melatih jaringan kedalaman sendiri dari bentuk 3D sintetis untuk rekonstruksi Image-to-3D (`train-depth`).
  - **Interaktif Belajar & Evolusi**: Ajari kata/konsep baru (`teach`) dan mutasikan gaya visual (`evolve`) lalu simpan ke file biner `.gbrain`.
- **Mesin 3D Dual-Engine + Tri-Mode Image-to-3D**:
  - **Script-to-3D (`.g3d`) Dual-Engine** ([src/g3d.goose](src/g3d.goose), [src/mesh.goose](src/mesh.goose), [src/sdf.goose](src/sdf.goose)):
    - *Analytic Hard-Surface*: `box`, `bevel_box`, `cylinder`, `cone`, `sphere`, `torus`, `blade`, `mirror_last_x`, `radial_last`.
    - *SDF Smooth-Boolean + Dual Surface Nets*: `sdf_sphere`, `sdf_box`, `sdf_capsule`, `sdf_torus` dengan `union`/`sub`/`inter` *watertight*!
  - **Tri-Mode Pure-Goose Image-to-3D** ([src/img2mesh.goose](src/img2mesh.goose)):
    1. `depth`: Auto background removal + Distance Transform + Shape-from-Shading + Own Depth MLP.
    2. `hull`: Multi-View Visual Hull Carving (Depan + Samping + Atas) + proyeksi warna.
    3. `extrude`: Crisp Bevel Extrusion tajam untuk sprite 2D, logo, ikon, dan senjata.
- **Mesin 2D & UI Suite** ([src/img_io.goose](src/img_io.goose), [src/noise_2d.goose](src/noise_2d.goose), [src/gen_2d.goose](src/gen_2d.goose)):
  - Game Sprites, Pixel Art (+ quantize & crisp outline), Modular Tileset 4×4, **Sprite Sheet Packer (+ JSON Atlas)**, UI Vector Icons (**PNG + SVG**), Badges, Seamless Patterns.
  - **Seamless Procedural PBR Texture Synthesizer**: `Albedo`, `Normal`, `Roughness`, `Metallic`, `AO` + auto-pack **Unity MaskMap** & **Unreal ORM**.
- **Mesh Optimization & Engine Export Profiles** ([src/export_3d.goose](src/export_3d.goose)):
  - Auto cleanup, normals, box UV, pivot grounding (`Y=0`), **Quadric-Weighted Auto-LOD (`LOD0`/`LOD1`/`LOD2`)**.
  - Export native 100% Goose: **`.glb` (glTF 2.0 + tekstur PBR tertanam)**, **`.obj`+`.mtl`**, **ASCII `.fbx` 7.4**, serta **script Blender `.py` editable**.
  - Profil otomatis: `unity` (Y-up m, MaskMap), `unreal` (Z-up cm 100×, `SM_`/`T_*`, ORM, LOD), `blender` (Z-up m, `.py` + [1-file Blender Add-on](blender_addon/gooseforge_blender.py)).
- **Native Desktop Studio GUI** ([src/gui.goose](src/gui.goose)):
  - Dibangun langsung di atas modul `gfx` (SDL3 GPU) + `ui` (Nuklear) dengan **3D Orbit Viewport real-time** (Solid 3-point lighting, Wireframe, Clay), preview 2D live, loader `.g3d` / Image-to-3D, dan panel training AI Brain.

## Cara Build (Linux / Windows / macOS)

1. Install compiler resmi **[Goose (`aardappel/goose`)](https://github.com/aardappel/goose/releases)** (v2026.6+).
2. Build binary native tunggal:

```bash
goose build gooseforge.goose
```

*(Satu binary `./gooseforge` atau `gooseforge.exe` mencakup CLI lengkap + Desktop GUI!)*

## Contoh Penggunaan CLI & GUI

```bash
# Lihat semua perintah & preset
./gooseforge --help
./gooseforge presets

# Buka Native Desktop Studio GUI (3D Viewport + 2D Preview + AI Brain)
./gooseforge gui

# Generate 3D dari Prompt (Indonesia / Inggris) siap pakai untuk Unity / Unreal / Blender
./gooseforge gen3d "pedang kristal api emas low poly" --name fire_sword --engine unity
./gooseforge gen3d "menara batu kastil abad pertengahan" --name stone_tower --engine unreal
./gooseforge gen3d "monster slime hijau organik smooth sdf" --name slime --engine blender

# Script-to-3D (.g3d Dual-Engine: Analytic + SDF Smooth-Boolean)
./gooseforge script examples/crystal_island.g3d --engine blender --name crystal_island

# Generate 2D Assets (Sprite, Pixel Art, PBR Texture Pack, UI Icon SVG, Spritesheet + Atlas)
./gooseforge gen2d "ramuan darah merah pixel art" --name health_potion --preset pixel_art
./gooseforge gen2d "ikon pengaturan gear minimalis biru" --name gear_icon --preset ui_icon --svg
./gooseforge gen2d "tekstur lantai batu dungeon mossy cobblestone pbr" --name dungeon_stone --preset texture
./gooseforge gen2d "ksatria biru retro animasi" --name knight_anim --preset spritesheet

# Tri-Mode Pure-Goose Image-to-3D (Depth MLP | Multi-View Hull | Crisp Bevel Extrude)
./gooseforge img3d output/2d/health_potion/health_potion.png --mode depth --name potion_3d --engine unity
./gooseforge img3d output/2d/gear_icon/gear_icon.png --mode extrude --name gear_3d --engine blender
./gooseforge img3d front.png --side side.png --mode hull --name hero_hull --engine unreal

# Latih & Kembangkan Otak AI Buatan Sendiri (.gbrain)
./gooseforge teach "tombak petir naga es" sword
./gooseforge train-depth 40
./gooseforge evolve "pedang kristal api" 4

# Batch Generate 12 Aset (2D + 3D + UI + Script .g3d) sekaligus!
./gooseforge batch examples/batch_pack.yaml
```

## Menjalankan Test Suite

```bash
goose build gooseforge_test.goose && ./gooseforge_test
```

## Install Blender Add-on

Di Blender (`3.6+` / `4.x`): **Edit → Preferences → Add-ons → Install...** → pilih `blender_addon/gooseforge_blender.py` → aktifkan → buka sidebar `N` → tab **GooseForge**.
