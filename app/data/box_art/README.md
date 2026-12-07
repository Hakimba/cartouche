Which scans of its box's cover, back and spine each game has in the [LaunchBox Games
Database](https://gamesdb.launchbox-app.com), read from its public dump (`Metadata.zip`, published
daily), for the boxes of the server shelf. Only names, alternate names, regions and image file names
are kept; the images themselves are downloaded on the device, from `https://images.launchbox-app.com/`,
and never stored in the repository. Fan-made, reconstructed and 3D images are left out.

Each line holds three fields of scans, the `Box - Front`, `Box - Back` and `Box - Spine` types, in that
order. A box takes a scan of its game's own region only, before ScreenScraper's; a face with none keeps
ScreenScraper's.

- `ps2.tsv`: from the dump of the date on its first line (`Sony Playstation 2`).
- `gba.tsv`: from the dump of the date on its first line (`Nintendo Game Boy Advance`).
- `wii.tsv`: from the dump of the date on its first line (`Nintendo Wii`).
- `psx.tsv`: from the dump of the date on its first line (`Sony Playstation`).
- `gc.tsv`: from the dump of the date on its first line (`Nintendo GameCube`).
- `xbox.tsv`: from the dump of the date on its first line (`Microsoft Xbox`).
- `xbox360.tsv`: from the dump of the date on its first line (`Microsoft Xbox 360`).
- `nes.tsv`: from the dump of the date on its first line (`Nintendo Entertainment System`).
- `snes.tsv`: from the dump of the date on its first line (`Super Nintendo Entertainment System`).
- `n64.tsv`: from the dump of the date on its first line (`Nintendo 64`).
- `gb.tsv`: from the dump of the date on its first line (`Nintendo Game Boy`).
- `gbc.tsv`: from the dump of the date on its first line (`Nintendo Game Boy Color`).
- `dreamcast.tsv`: from the dump of the date on its first line (`Sega Dreamcast`).
- `psp.tsv`: from the dump of the date on its first line (`Sony PSP`).
- `nds.tsv`: from the dump of the date on its first line (`Nintendo DS`).
- `genesis.tsv`: from the dump of the date on its first line (`Sega Genesis`).
- `master.tsv`: from the dump of the date on its first line (`Sega Master System`).

`scripts/launchbox_art.py` regenerates a file from the dump, with `--type "Box - Front" --type "Box - Back"
--type "Box - Spine"`; a platform's file is named after its id.
