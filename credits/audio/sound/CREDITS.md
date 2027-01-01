# Squirrel Crossing sound effects

The game uses original audio generated with OpenAI Sound. Ten source recordings were edited into 129 individual takes and 24 loops. The game embeds the finished audio in the executable. It works offline and needs no model or extra audio downloads. Television programs retain their own audio.

| Source WAV | Sounds in the game |
| --- | --- |
| paws | Ten sets of paw and claw contacts, deep snow, packing and rolling |
| woodland | Canopy, leaves, birds, insects, squirrel calls and replies, jumps, gliding and sword sweeps |
| road | Engines, rolling tires, wet roads, brakes, horns and close passes |
| weather | Rain, wind, currents, splashes and swimming |
| breakage | Glass, ceramic, metal, body panels, trees, structural damage and landings |
| blast | Pressure waves, impacts, debris and reflections |
| fire | Ignition, flame, fuel, wood, steam and short air rushes for throws and dives |
| hose | Nozzle pressure, valve and impacts on four kinds of surface |
| interact | Doors, rollers, switches, blinds, books and TV controls |
| interface | Menu, equipment, pickups, purchases, timers and rewards |

## Editing and playback

`sources.json` lists SHA-256 hashes of the original master WAVs. The editable masters are kept separately from the runtime assets. With the matching originals, Python, NumPy and FFmpeg, run the following from the source checkout.

```sh
python scripts/bake-sound.py path/to/masters --out generated/sound-review
```

Omit `--out` to rebuild the embedded bank. Recompile the game after changing any PCM file. Cargo builds use the cooked files directly.

The PCM files are headerless signed 16-bit little-endian samples at 32 kHz. The eight environmental loops are interleaved stereo. All other files are mono. Files with multiple takes contain equal-length slices. Loop crossfades are inside the files, so the last and first frames are neighbors in the original recording. Playback, scene mixing and replay capture run at 48 kHz.
