# Changelog

Every release of Cartouche, newest first. Versions follow [Semantic Versioning](https://semver.org); the format
follows [Keep a Changelog](https://keepachangelog.com).

## [Unreleased]

### Added

- On a dual-screen handheld such as the AYN Thor, Cartouche uses both screens by itself: the consoles stand on the top
  screen, and you pick on the lower one, by touch or with the controller: the consoles' rail, the games, your server's
  consoles. Your server's games come down the top screen in place of the console, over its games, which you still move
  through on the lower one; a game you put in comes down into them. A game launched leaves the lower screen by its top
  edge and comes up into its console above, and the lower screen stays on Cartouche while you play, but for a DS or 3DS
  game, whose emulator draws there. With Cartouche as your home screen, the lower screen is Cartouche's too, a touch
  bringing it back. Settings › Lower screen turns it off, and with a TV plugged in Cartouche is on one screen, as
  before.
- Settings › Console over the games: on a dual-screen handheld, the console on the top screen while you pick its games
  stands angled and open, angled and closed, or facing you, ready for the disc.

## [0.6.1] - 2026-12-08

### Fixed

- PSP, DS, Switch, Dreamcast, Mega Drive and Master System games get their labels.

## [0.6.0] - 2026-12-07

**RomM arrives in Cartouche, and six more consoles are ready to play: PSP, DS Lite, Switch, Dreamcast, Mega Drive and
Master System.** Your server's games stand on a shelf of real boxes, download in a press, and your saves follow you.

### Added

- Your RomM server (5.0 or later) in Cartouche. Pair it from the settings with its address and a code or a QR code;
  X on that page tests the address first. Its consoles show above yours, to add in one press.
- Each console's games still on your server stand as real boxes on a shelf above its games (R1 + up). Download a
  game, three at a time, then put it in your games: the box comes in front of you, opens as the real one, and its
  disc or cartridge goes down into your games. Turn a box with the right stick, bring it close with R3, choose
  several with X, filter the shelf. A failed download says why. A game kept as several discs or as a cue sheet with
  its tracks downloads whole.
- The boxes are printed sharp from LaunchBox's scans of your game's own region, and a console added from your server
  has its boxes printed in the background, ready when you open its shelf.
- Games and consoles new on your server are marked as your new games are, and opening the shelf reads the server
  again: what you add to RomM shows without leaving Cartouche.
- Your saves follow you through your RomM server (RomM 5.4 or later): choosing a game takes its newest save from the
  server, coming back to Cartouche sends the one you made, so you carry on where you stopped on another device or in
  RomM's own player. Works with RetroArch, the EX+ emulators, melonDS, My Boy! and My OldBoy!. A save replaced on
  this device is copied aside first; when it changed on both sides, this device's is played and sent, and the
  other stays in the game's history on RomM.
- The EX+ emulators and melonDS now write their saves beside your games: the first time you launch one of a
  console's games with them, Cartouche asks you to allow that console's folder, once.
- RomM marks the games you play from Cartouche as last played, as its own player does.
- Six more consoles are ready to play: PSP, DS Lite, Switch, Dreamcast, Mega Drive (both models) and Master System,
  each with its own game: a UMD behind the PSP's door, a game card in the DS's and the Switch's slot, a GD-ROM under
  the Dreamcast's lid, a cartridge through the Sega consoles' flaps. The PS Vita stays coming soon.
- Press R3 on a game to bring it close and read its label: L1 or R1 (or pinch) to zoom, the left stick to move over
  it, a flick of the right stick to see its back, B to put it back.
- L2 and R2 go straight from one console's games to the next one's, on the games screen and on your server's shelf,
  each shown with the logo of the console it leads to.
- A console with no games yet says so, and shows the way to your server's games for it when there are some.
- A Credits page at the bottom of the settings names the authors of the 3D models, data and fonts Cartouche uses.

### Changed

- The Nintendo 64 cartridge is a model true to the real Game Pak, made by Devin Sidell. Cartridges sit a little lower,
  and Game Boy and Game Boy Color cartridges are smaller.
- Choosing a game's label image: "My own image" stands first, always in sight, and a row longer than the screen says
  so with an arrow and a count ("3 / 12").

### Fixed

- A disc shows the label of its own region: a European game no longer gets another country's disc filed as European.
- With a country as your preferred region, a game of its zone shows that country's label when it exists. Labels
  Cartouche picked for you are checked once after the update; a region you chose or your own picture stays.


## [0.5.1] - 2026-11-20

**Official console logos, and a clean new-games badge on 720p screens.**

### Fixed

- Every console now shows its official logo, on the consoles ring, the games screen and the console cards. Thanks to
  everyone who asked for it.
- On a 1280 × 720 screen, such as a Switch running Android, the badge counting a console's new games no longer
  draws two bars up to the top of the screen. Thanks to the player who reported it on Discord.

## [0.5.0] - 2026-11-16

**A third of the graphics memory, clean transitions, and Cartouche as your home screen.**

### Lighter and faster

Measured on a Snapdragon 8 Gen 2 handheld:

| | 0.4.1 | Now | |
|---|---|---|---|
| Graphics memory, games screen | 615 MB | **206 MB** | 3× less |
| Graphics memory, consoles screen | 433 MB | **173 MB** | 2.5× less |
| Graphics memory after a long scroll through a big library | 1 152 MB | **380 MB** | 3× less |
| RAM, games screen | 404 MB | **347 MB** | 57 MB freed |
| RAM, consoles screen | 428 MB | **379 MB** | 49 MB freed |
| Longest pause of the very first start | 1.5 s | **0.38 s** | 4× shorter |
| Download | 110 MB | **88 MB** | 22 MB smaller |

- **Hundreds of megabytes go back to your games.** What Cartouche no longer takes is left to the emulator, and
  handhelds with little memory have room to spare.
- **A shorter first start.** The longest pause as Cartouche opens for the first time is four times shorter.
- **The memory stays lower as you scroll.** After a long scroll through a big library it took over 1 GB; it now
  takes a third of that.
- **The list of consoles in Add a console follows your thumb.** Each console's picture is ready before you
  reach it, where it used to be drawn as you passed.

### You asked for it

- **Cartouche as your home screen.** Choose it as the home app in Android's settings, and the Home button brings
  you back to your consoles.
- **Games in a line.** A new setting on 4:3 and squarer screens: the games slide by in a straight line, as on wider
  screens, instead of on an arc.
- **The Super Nintendo lights up.** Its red power light comes on as the power switch is pushed.
- **A cleaner Super Nintendo cartridge.** The raised bar above the label is gone.

### Labels held back less often

- One image site that is down or slow, or one game nobody knows, no longer holds back the labels of all your other
  games. A game refused once is looked for again next time.
- In a game's properties, every image shown can be chosen, and a download that fails says so instead of spinning
  for ever.
- A picture of your own kept as a label is no longer covered for a moment when Cartouche comes back to the screen.

### More of your games show up

- Wii channels and Virtual Console games kept as `.wad` files.
- A GameCube or Wii game whose `.m3u` playlist sits apart from its discs.
- A game on several discs kept with its `.m3u` playlist shows once, with all its discs.

### Some fifty fixes

- **Clean transitions everywhere.** Opening the settings, Add a console, Edit or the order of the consoles, and
  going into or out of a console's games, no longer show a console or a game half see-through with its insides
  showing, nor a white trace or flash: each screen gives way to the next whole.
- Coming back from a game's properties no longer flashes, and the game goes back to where it floats, in its own
  light, without a jump at the end.
- Going into another console no longer shows, for a moment, the name of the game you were on in the console left.
- One push of the stick is one step on the search ribbon, in the settings, in the forms and on the sounds' level.
- Holding left or right on the D-pad is no longer stopped by a stick barely touched, and a press of left or right
  is no longer lost after the settings close.
- A setting, an image or a name slow to save no longer locks the screen: after two seconds B lets you go back
  while it is still being saved.
- A game slow to start no longer starts after you left Cartouche, and nothing downloads behind a game you play.
- **Add a console** opens one folder picker, keeps the focus where you put it, and offers an emulator you just
  installed at once.
- The ring that puts the consoles in order shows its button hints again after a console is added, and no longer
  shows a console twice.
- A console with only two games shows them side by side: the second one no longer stays on the left, half out
  of the screen, or jumps from one side to the other as you move.
- The search ribbon no longer lights the wrong letters when your games are read again while it is open.
- When your library cannot be read, Cartouche says so as it starts instead of opening empty without a word.

## [0.4.1] - 2026-11-09

### Fixed
- Moving from one console to another no longer shows both of them half see-through, one inside the other: the
  console left is gone at once and the one reached slides in, whole, from the side.

## [0.4.0] - 2026-11-07

### Added
- Games copied into a console's folder show up on their own: each time Cartouche opens or comes back to the screen,
  it reads the folders again, adds the new games and takes away the ones deleted. A console that got new games carries
  a "+N" badge on the consoles screen until you go into it, and each new game a small glowing dot until you move past
  it. Adding or editing a console marks nothing as new.
- **Add a console** lists the consoles on their way, greyed, with a note: "Coming soon: not fully supported yet". They
  cannot be added until they are.
- The Mega Drive's model 2 is offered beside model 1, greyed like the consoles on their way until its launch is made.
- The PS Vita and the Nintendo DS Lite are modelled, with their logos and colours, and listed greyed as coming soon
  until their launch and their game cards are made.
- Contributors get `CONTRIBUTING.md`, a first-contribution page and a guide for each kind of addition (console,
  medium, launch animation, platform, setting, background, screen), with `scripts/new_console.py` and
  `scripts/new_medium.py` to set one up: a console without moving parts, a disc or a plain cartridge needs no code.

### Changed
- Cartouche starts about half a second sooner: the consoles and cartridges once built by code at every start are now
  ready-made models, and each console's game lists (titles, cartridge prints, label sources) are read only when that
  console needs them, off the screen's thread. They look and move exactly as before.
- A hidden diagnostics screen (Select held for two seconds) is gone.
- Adding a disc console is several times faster: a first scan reads a few kilobytes of each CHD instead of megabytes,
  three files at a time (59 PlayStation 2 games: about 0.6 s instead of 3 s).
- Cartouche asks less of the graphics card for the same picture: the games screen at rest about half as much,
  scrolling with fewer stutters, and **Add a console** draws a console's stand only where a fast scroll stops.
- While a game runs, Cartouche keeps on the graphics card only the labels of the games on screen, and a label drawn
  by Cartouche holds its picture only while it is shown, leaving more memory to the emulator. Coming back shows the
  same labels.
- Cartouche no longer declares the "All files access" permission, which it never used: games are read through the
  folders picked when a console is added.

### Fixed
- Games kept in `.zip` or `.7z` archives start with Snes9x EX+, GBC.emu, GBA.emu and NES.emu, which open them: they
  were listed on the shelf, then refused with "No emulator is installed". These emulators, the My Boy! and
  My OldBoy! apps, Nesoid and Mupen64Plus are shown under their names instead of their Android package; Dolphin also
  takes `.wia` disc images, and FPse no longer offers `.chd` images, which it cannot open.
- The console list of "+" groups the consoles under their maker: the Super Nintendo was last, after Sony's.
- A name such as "Snes9x" keeps its "x": the app's font drew a multiplication sign after a digit.
- Cartouche fits screens of every shape, from near-square handhelds to 32:9 monitors: a wider screen shows more
  consoles in the bar and more games on the shelf at the same size, a taller one keeps the bar and the hints at the
  bottom and the console in the middle, and every screen, form and launch stands where it does on a 4:3 screen.
  When every console fits in the bar, the bar stands centred and whole and the selection frame moves along it. A
  window that changes shape while a screen is open keeps that screen laid out for its new shape.
- The hints at the bottom of the games screen and the console's logo now leave with the rest while a game is launched.
- A button style that could not be saved no longer stays in use until Cartouche closes.

## [0.3.0] - 2026-11-05

### Added
- A **Background** setting: Light, Dark (pure black, for OLED screens), Light grey, Anthracite, or Like the device,
  which follows your system's light or dark theme. Each one is shown on its card, and the one you choose shows at once
  on every screen. On the dark backgrounds the console logos take versions made for a dark ground.
- An **Animated background** switch, on by default: a veil of pixels drifts behind the screens, in colours made for
  each background, and keeps drifting while Cartouche rests. Turned off, a resting screen is drawn no more, as before.
- **↑ Random** on the games screen, or a flick up from the game in the middle: the game is tossed like a coin and lands
  as another game of the list shown (of the search's results, while one is on), drawn at random, with a soft sound of
  its own as it leaves and as it lands.

### Changed
- **X Edit** on a console opens its form, the same as the one adding a console: change its folder, emulator and
  options, pick its model among swatches while the console beside them changes as it will stand on the ring, or
  remove it ([#3](../../issues/3), [#6](../../issues/6), thanks @kafka-esq and @kirillov1370). On a game the hint
  reads **Edit** too.

### Removed
- **Platforms** in the settings: each console is edited or removed from the ring.

### Fixed
- Closing the settings on the consoles screen no longer shows the games screen's **Search** hint over **Arrange**
  ([#2](../../issues/2), thanks @kafka-esq).

## [0.2.0] - 2026-10-31

### Added
- Seven languages: English, French, German, Spanish, Italian, Portuguese (Portugal and Brazil) and Japanese,
  following your device's until you pick one on the new **Language** page of the settings.
- The settings card scrolls, with arrows you can touch.

### Changed
- The README shows Cartouche at work, with short clips of each screen.

### Fixed
- Cartouche follows your device when it is turned around, in both landscape directions, so it is no longer upside
  down on a phone held in a controller that plugs in on the other side
  ([#1](../../issues/1), thanks @mrwohoo).
- A launch you gave up on, by leaving the carousel before the game started, no longer starts its game later.
- A label you chose for a game is never replaced or deleted by a download planned just before.

## [0.1.0] - 2026-10-30

The first release: a carousel of 3D consoles, each console's games on their real discs and cartridges, launched in
the emulators you already have. NES, Super Nintendo, Nintendo 64, GameCube, Wii, Game Boy, Game Boy Color,
Game Boy Advance, PlayStation, PlayStation 2, Xbox and Xbox 360; labels from ScreenScraper and LaunchBox; filters,
a wheel to order your consoles, renaming; controller and touch; English and French.

[0.6.1]: ../../compare/v0.6.0...v0.6.1
[0.6.0]: ../../compare/v0.5.1...v0.6.0
[0.5.1]: ../../compare/v0.5.0...v0.5.1
[0.5.0]: ../../compare/v0.4.1...v0.5.0
[0.4.1]: ../../compare/v0.4.0...v0.4.1
[0.4.0]: ../../compare/v0.3.0...v0.4.0
[0.3.0]: ../../compare/v0.2.0...v0.3.0
[0.2.0]: ../../compare/v0.1.0...v0.2.0
[0.1.0]: ../../releases/tag/v0.1.0
