# Squirrel Crossing TV

The seven broadcasts loop offline. The commercial-use assessment covers the United States as of November 2026. It applies to the original published shorts and the synchronized period sound in the selected scenes. Copyright terms differ by country. Character and series names identify the films being shown. [Duke's guidance on film, music and characters](https://cspd.law.duke.edu/publicdomainday/2026) · [Mickey Mouse and trademark guidance](https://cspd.law.duke.edu/mickey/)

| In-game channel | Picture and sound | Source and U.S. reuse basis |
| --- | --- | --- |
| 1 · Steamboat Willie | *Steamboat Willie* (1928), Walt Disney and Ub Iwerks. Mickey at the wheel. 00:30 for 18 seconds, with the synchronized film soundtrack. | The film entered the U.S. public domain in 2024. [Archive transfer](https://archive.org/details/SteamboatWillieUncensored) · [Duke's specific film assessment](https://cspd.law.duke.edu/mickey/) |
| 2 · Skeleton Dance | *The Skeleton Dance* (1929), Disney's first Silly Symphony. The graveyard dance at 02:32 for 22 seconds, with the period musical score. | The film entered the U.S. public domain in 2025. [Archive transfer and music credit](https://archive.org/details/the-skeleton-dance-1929) · [Duke's 1929 film list](https://cspd.law.duke.edu/publicdomainday/2025) |
| 3 · Looney Tunes | *Sinkin' in the Bathtub* (1930), Hugh Harman and Rudolf Ising. Bosko's bathtub sequence at 00:37 for 20 seconds, with the print's film sound. | The 1930 short entered the U.S. public domain in 2026. [35 mm print and Public Domain Mark](https://archive.org/details/0001-sinkin-in-the-bathtub-web) · [MoMA program confirming the title and year](https://www.moma.org/momaorg/shared/pdfs/docs/press_archives/6218/releases/MOMA_1985_0072_70.pdf) |
| 4 · Betty Boop | *Dizzy Dishes* (1930), Fleischer Studios. Betty performs at the restaurant. 03:11 for 21 seconds, with the period film soundtrack. The transfer tint was removed. | The original short and its version of Betty entered the U.S. public domain in 2026. [Archive transfer](https://archive.org/details/DizzyDishes1930Talkartoon) · [Duke's Betty Boop assessment](https://cspd.law.duke.edu/publicdomainday/2026) |
| 5 · Burrow Comedy | *Krazy Kat and Ignatz Mouse at the Circus*, International Film Service, 1916. Animated by Leon A. Searl from George Herriman's work. Picture excerpt at 02:39 for 16 seconds, with an original piano cue. | The original published film is in the U.S. public domain. [Library of Congress item and rights](https://www.loc.gov/item/00694014/) · [Source film](https://tile.loc.gov/storage-services/service/mbrs/ntscrm/00046602/00046602.mp4) |
| 6 · Chalk Theater | *Humorous Phases of Funny Faces*, J. Stuart Blackton, Vitagraph, 1906. Picture excerpt at 00:57 for 20 seconds, with a second original piano cue. | The original published film is in the U.S. public domain. [Library of Congress item and rights](https://www.loc.gov/item/00694006/) · [Source film](https://tile.loc.gov/storage-services/service/mbrs/ntscrm/00008868/00008868.mp4) |
| 7 · Deep Blue | *Dumbo Octopus*, NOAA Ocean Exploration. The silent 22-second excerpt starts at 00:21. | The item credits NOAA Ocean Exploration. Its published policy places its material in the public domain unless marked otherwise. [Expedition footage](https://oceanexplorer.noaa.gov/multimedia/okeanos-explorations-ex1903-logs-june28-media-ex1402-dumbo/) · [NOAA media policy](https://oceanexplorer.noaa.gov/faqs/) |

The Krazy Kat and Blackton prints are courtesy of the Library of Congress, Motion Picture, Broadcasting, and Recorded Sound Division. The U.S. copyright terms for these two silent films have expired. [Duke Center for the Study of the Public Domain](https://cspd.law.duke.edu/publicdomainday/2026)

The two piano compositions and their synthesized recordings created for the silent cartoons are dedicated to the public domain under CC0 1.0 Universal. They contain no sampled performances. The Krazy Kat and Blackton excerpts use only the picture from the archival transfers. [CC0 dedication and fallback license](https://creativecommons.org/publicdomain/zero/1.0/)

## Rebuilding a channel

The game reads Motion JPEG samples from each 320 × 180, 15 fps MP4. Its index and mono PCM file share the picture timeline. The runtime positions the sound in stereo. FFmpeg and FFprobe are needed to prepare media. For example, to reproduce the circus cut from the Library's source file:

```sh
python3 scripts/tv_piano.py circus circus.wav
python3 scripts/prepare_tv_clip.py 00046602.mp4 data/tv/comedy.mp4 --start 159 --seconds 16 --audio circus.wav
```

For the chalk cartoon, use the `faces` cue, a start of 57 seconds, and a duration of 20 seconds. For the four sound cartoons, use the time and duration above with the source audio. Pass `--monochrome` for the tinted *Dizzy Dishes* transfer.
