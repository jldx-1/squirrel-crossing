# Optional CC0 texture library

This pack uses free Poly Haven bark, ambientCG asphalt, and CGBookcase leaf
photographs and normal maps. Houses, cars, grass and all other surfaces use
their preceding materials. `sources.json` records every source page,
public download URL, author, license and original-file SHA-256 checksum.
`LICENSE-CC0.txt` contains the CC0 legal text.

| Layer | Source | Used for |
| --- | --- | --- |
| 0 | ambientCG Asphalt023S | Streets and road paint aggregate |
| 1 | Poly Haven Jolcham Oak Bark 01 | Oak trunks and branches |
| 2 | Poly Haven Trident Maple Bark | Maple trunks and branches |
| 3 | CGBookcase Oak Leaf 01 | Individual oak leaves, including fallen foliage |
| 4 | CGBookcase Maple Leaf 01 | Individual maple leaves, including fallen foliage |

The supplied normal, roughness, height and cavity maps drive surface shading.
The pack retains the game's bark and road colors, adding scanned variation and
relief. Sidewalks, curbs and tree cut ends retain their preceding materials.
The five layers occupy about 53.3 MiB in GPU texture payload, down from the
broader pack's 160 MiB.

## Switch off or remove

1. **Immediate appearance rollback:** Options → Graphics → **Textures: Original**.
   This setting is saved with the other camera/graphics preferences. The
   already-loaded pack remains in memory for an instant switch back.
2. **Command line:** `--texture-pack original` or `--texture-pack library`.
3. **Omit all library textures from a build:**

   ```powershell
   cargo build --release --no-default-features
   ```

   The `texture-library` Cargo feature is enabled by default. Omitting it skips
   the pack's loader, mip preparation and full GPU textures. Only neutral
   one-pixel bindings remain for a shared renderer layout. No third-party engine
   integration or runtime network service is required.
4. **Remove the pack files:** remove or rename `data/textures/library/`. On the
   next launch the game falls back to Original and hides the unavailable switch.
   The pack is loaded beside the game's other assets, with no texture payload
   embedded in Rust executables.
5. **Remove the implementation:** revert the texture-library changes, including
   the later scope reduction and leaf cutouts. The previous material atlas and
   procedural material path remain intact.

## Reproduce imports

The game loads the bundled PNGs locally and works offline. To reimport originals, install
Pillow in a separate Python environment and run:

```powershell
python scripts/import_texture_library.py --download
```

The importer verifies recorded source hashes. Its default download cache is
`generated/library-textures/source/downloads/`. `--only asphalt` rebuilds one
material. CGBookcase's public 1K map files are used; its archive server returned
HTTP 403 during import. No paid account or paid download was used.

Each 1024×1024 color PNG stores sRGB reflectance in RGB and linear roughness in A.
Each relief PNG stores linear height in R, normalized OpenGL tangent normal XY in
GB, and cavity in A (leaf opacity in A). DirectX leaf normals are converted to
OpenGL, and leaf V is
reflected to align each photographed stem with the existing blade UVs. Source
opacity defines the oak outline. The older maple scan supplies no opacity, so
its cutout is extracted from the photographed pigment, preserving the lobes,
serrations and holes. Both photos are fitted uniformly with their proportions
intact. They are not stretched to preset mesh lobes. Scalar 16-bit
sources are converted without clipping. All eleven color mips are averaged
in linear light; leaf pigment and roughness are weighted by opacity to exclude
the photographed background. Relief and opacity are filtered as linear data.
The maps remain uncompressed to preserve fine bark and vein normals.

Curved leaf envelopes stay within the established leaf size budget. Wind pivots
and destruction behavior are retained. Each detail tier spans the whole photo.
Color, shadow and individual-leaf ray queries use the same cutout. Far crown
coverage is baked through the leaf
masks. Subpixel opacity uses coverage dithering so distance does not erase leaves.
The leaves do not face the camera. Original mode uses the preceding procedural
leaf shading and preset outlines; far crown coverage is shared between modes.
