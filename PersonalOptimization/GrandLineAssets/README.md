# One Piece skin: sprites and media

Drop your own files here, named exactly as below, and the app uses them.
Every sprite slot ships with a plain placeholder (a dashed box with the frame
number). Replace a placeholder by saving your file over it with the same
name. A slot with no file at all shows a dashed symbol instead.

## Two ways in

1. **Running from Xcode on your Mac (Debug build):** put files in this
   folder (`PersonalOptimization/GrandLineAssets/`) and run. Xcode copies the
   whole folder into the app, no project edits needed. Release builds
   (TestFlight, App Store) leave this folder out, so nobody else ever gets it.
2. **TestFlight build on the iPhone:** copy this folder to iCloud Drive (or
   AirDrop it to Files), then in the app open Settings > Look > One Piece skin >
   Import from Files and pick the folder. The files are copied into the app
   on that iPhone only. Imported files win over the ones in this folder.
   An import replaces each sprite slot it holds as a whole, so a shorter
   animation never keeps frames from an earlier import. Names are stored in
   lower case. A PNG whose name fits no slot is left out and listed under the
   button, and so is a file that could not be copied (for example one still
   in iCloud with no network). A new picture replaces the same slot in
   another format (`banner.jpg` replaces `banner.png`).

The Settings switch only appears after you unlock it: Dojo tab > Settings >
About, hold the Version row for 2 seconds. Hold it again to
hide the switch and turn the skin off.

Settings > Look > One Piece skin > Sprites and clips shows which slots have files.

## Sprite rules

- Format: PNG with transparency.
- Size: square, 64 x 64 px suggested (32, 48, 96 and 128 also work). Keep every
  frame of one slot the same size. Pixel art is scaled with nearest neighbor,
  so it stays crisp; a 64 px frame shows at 44 to 160 points.
- Names: `<subject>_<animation>_<frame>.png`, frames numbered from `01` with
  two digits. The app plays every frame it finds in order and stops at the first
  missing number, so you can use more or fewer frames than listed. A single
  still can be named `<subject>_<animation>.png`.
- Speed is set per slot (frames per second below).
- Repo note: this repository is public on GitHub. Anything committed here is
  visible to anyone. Keep art you don't own out of commits (import it on the
  iPhone instead), or make the repository private.

All sprite files go in `Sprites/`.

### Captain (replaces the ninja companion everywhere while the skin is on)

| Files | Frames | FPS | Shown when |
|---|---|---|---|
| `captain_idle_01.png` to `captain_idle_04.png` | 4 | 6 | Ready to set sail (default) |
| `captain_training_01.png` to `captain_training_06.png` | 6 | 10 | Haki training (workout running) |
| `captain_victory_01.png` to `captain_victory_06.png` | 6 | 8 | Bounty rising, victory feast, treasure found |
| `captain_rest_01.png` to `captain_rest_04.png` | 4 | 3 | Needs a nap, docked for repairs |
| `captain_thirsty_01.png` to `captain_thirsty_04.png` | 4 | 5 | Parched (behind on water) |
| `captain_hungry_01.png` to `captain_hungry_04.png` | 4 | 4 | On rations (fasting) |
| `captain_alert_01.png` to `captain_alert_04.png` | 4 | 8 | All hands on deck (something due) |
| `captain_defeated_01.png` to `captain_defeated_04.png` | 4 | 3 | Rough seas (a real miss) |
| `captain_wave_01.png` to `captain_wave_04.png` | 4 | 6 | Back aboard (after time away) |

### Crew (Grand Line screen, one card per role)

| Files | Frames | FPS | Looks after |
|---|---|---|---|
| `crew_swordsman_idle_01.png` to `crew_swordsman_idle_04.png` | 4 | 5 | Workouts, Armament Haki |
| `crew_navigator_idle_01.png` to `crew_navigator_idle_04.png` | 4 | 5 | Learning, Observation Haki |
| `crew_cook_idle_01.png` to `crew_cook_idle_04.png` | 4 | 5 | Meals and macros |
| `crew_doctor_idle_01.png` to `crew_doctor_idle_04.png` | 4 | 5 | Labs and body scans |
| `crew_sniper_idle_01.png` to `crew_sniper_idle_04.png` | 4 | 5 | Water target |
| `crew_shipwright_idle_01.png` to `crew_shipwright_idle_04.png` | 4 | 5 | Schedule |
| `crew_musician_idle_01.png` to `crew_musician_idle_04.png` | 4 | 5 | Guitar and music |
| `crew_archaeologist_idle_01.png` to `crew_archaeologist_idle_04.png` | 4 | 5 | Trends and history |
| `crew_helmsman_idle_01.png` to `crew_helmsman_idle_04.png` | 4 | 5 | Holding the fast |

### Props and Haki

| Files | Frames | FPS | Used for |
|---|---|---|---|
| `ship_sail_01.png` to `ship_sail_06.png` | 6 | 6 | Voyage map, the ship at your current island |
| `flag_wave_01.png` to `flag_wave_04.png` | 4 | 6 | Spare slot for your crew flag |
| `coin_spin_01.png` to `coin_spin_06.png` | 6 | 10 | Spare slot for berries |
| `chest_open_01.png` to `chest_open_04.png` | 4 | 6 | Spare slot for treasure |
| `devilfruit_glow_01.png` to `devilfruit_glow_04.png` | 4 | 4 | Devil Fruit card |
| `haki_armament_01.png` to `haki_armament_04.png` | 4 | 8 | Armament Haki row |
| `haki_observation_01.png` to `haki_observation_04.png` | 4 | 8 | Observation Haki row |
| `haki_conqueror_01.png` to `haki_conqueror_04.png` | 4 | 8 | Conqueror's Haki row |

## Media (pictures and clips)

All media files go in `Media/`. None ship by default; each is optional.

| File | Kind | Size | Where it shows |
|---|---|---|---|
| `poster_photo.png` (or .jpg, .jpeg, .heic) | Picture | Portrait about 3:4, 600 x 800 px | Photo on your wanted poster (replaces the captain sprite there) |
| `banner.png` (or .jpg, .jpeg, .heic) | Picture | About 3:1, 1200 x 400 px | Default deck behind the captain, poster and port guide |
| `background.png` (or .jpg, .jpeg, .heic) | Picture | Portrait, 1290 x 2796 px | Behind the Grand Line screen |
| `intro.mp4` (or .mov, .m4v) | Clip | H.264 or HEVC, vertical 1080 x 1920 or horizontal 1920 x 1080 | Plays once the first time the Grand Line screen opens, then from its Clips list |
| `victory.mp4` (or .mov, .m4v) | Clip | Same | Plays once a day when every goal is done (from the Grand Line card on Today) |
| `bounty_up.mp4` (or .mov, .m4v) | Clip | Same | Tap the wanted poster |

## Optional ports

Your existing banner still works. To change scenery along the route, add
wide pictures to `Media/` with these stems and the same formats as the banner.
Keep the deck near the bottom edge. A personal poster photo still wins.

| Picture | Example stop |
|---|---|
| `port_harbor` | Dawn Island |
| `port_sunset` | Shells Town and the Ship tab |
| `port_moon` | Loguetown |
| `port_squall` | Reverse Mountain |
| `port_desert` | Alabasta |
| `port_lagoon` | Little Garden |
| `port_winter` | Drum Island |
| `port_sky` | Skypiea |

Tap a stop on the Grand Line map to preview it. The location button returns
to the ship. Only recorded days at sea move the ship.

### Optional visitors

The port guide accepts a single still from a sprite sheet for each stop.
Keep `visitors.json` and the sheets in the same `Media/` folder. The keys
are the days needed for each island in `GrandLineProgress.islands`. For
example, this entry reads `Media/visitor_3.png` at Shells Town.

```json
{
  "3": { "name": "First mate", "x": 10, "y": 20, "width": 80, "height": 96 }
}
```

Coordinates are pixels from the upper left. Leave a margin of the flat
background color at the top left of the chosen frame. That color becomes
transparent on screen. The guide supports frames up to 512 by 512, sheets
up to 4096 by 4096, names up to 48 characters and a guide up to 32 KiB.
Keep the complete index in each update because a new index replaces the
previous one. Missing artwork uses the captain or flag. No file is needed
for the final island.

## Clips

Clips play full screen with sound and close when they end. Keep each clip
under about 50 MB: in a Debug build it sits inside the app, and an import
copies it onto the iPhone. A Kling export at 1080p for 5 to 10 seconds is
well under that.

To regenerate the placeholders (for example after deleting some), run
`python3 scripts/make_grand_line_placeholders.py` from the repository root. It
never overwrites an existing file unless you pass `--force`.
