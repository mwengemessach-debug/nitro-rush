# 🏁 NITRO RUSH: KAMPALA

An **Asphalt Nitro–inspired** arcade street racer set in **Uganda**, built with Godot 4.
Drift through Katwe at dawn, run the rolex through Owino market, blast the Entebbe
expressway at night, take the Nile bridge at Jinja, and climb Sipi on Elgon — then
settle a two-year-old score on the Chairman's own circuit at Nakawa.

Real 3D cars, a 7-chapter story, 7 Ugandan districts, arcade drift + nitro handling,
car-to-car takedowns, drift scoring, and an upgrade economy that saves your progress.

## 📥 Get it

### Phone (APK) — pick your architecture if you know it

| Download | Size | Use this if |
|---|---|---|
| [NitroRush-arm64.apk](https://github.com/mwengemessach-debug/nitro-rush/releases/download/latest/NitroRush-arm64.apk) | 40 MB | Any phone from ~2017 on (most phones) |
| [NitroRush-armv7.apk](https://github.com/mwengemessach-debug/nitro-rush/releases/download/latest/NitroRush-armv7.apk) | 42 MB | Older / very cheap 32-bit phones |
| [NitroRush.apk](https://github.com/mwengemessach-debug/nitro-rush/releases/download/latest/NitroRush.apk) | 64 MB | Don't know? Start here — works on both |

Install: tap the file, allow "install unknown apps" for your browser or Files
app, then Install. Android will warn once because it is a sideload.

**Runs on OpenGL ES 3.0** — no Vulkan required — so it works on low-end
handsets. Graphics quality auto-detects, and you can override it in the garage
with **Q**. See [docs/PERFORMANCE.md](docs/PERFORMANCE.md).

### Browser (no install)

[`nitrorush-web.zip`](https://github.com/mwengemessach-debug/nitro-rush/releases/download/latest/nitrorush-web.zip)
— unzip behind any static server and open `index.html`. Single-threaded
WebAssembly, so it needs no special headers.

```bash
godot --headless --export-release "Web" build/web/index.html
cd build/web && python3 -m http.server 8081
```

Both come from the same `scripts/parts/*.txt` source. CI builds them on every
push to `main`, and **refuses to publish if the soak test fails**.

## 🎮 How to play

**Touch (phone)**
- **<** / **>** — steer
- Hold **DRIFT** through corners to charge NITRO
- Tap **NITRO** to boost
- Long drifts in release award a mini-boost
- 3 laps, beat the 4 rivals

**Desktop**
- **A/D** or **‹/›** steer · hold **SHIFT** drift · **SPACE** nitro · **ESC** pause
- **SPACE / click** to advance dialogue and start the story
- In the **garage**: **1–4** buy an upgrade, **SPACE** race the next chapter

### Drifting, takedowns and money

Hold DRIFT into a corner and the car's nose runs ahead of its velocity — the
drift is the *fast* line, not a penalty. The longer and more sideways it is, the
higher it scores: **NICE → GOOD → PERFECT DRIFT**. Releasing a committed drift
pays cash and tops up nitro.

You now collide with rivals. Hit one hard while you're clearly faster and it's a
**TAKEDOWN** — UGX 15,000 and their race is compromised. Barriers are real too:
grazing one costs a little, hitting one square costs a lot.

Every race pays a prize by finishing position, lap records pay a bonus, and the
garage between chapters spends it on four upgrade lines:

| Upgrade | Effect | Cost per level |
| --- | --- | --- |
| **ENGINE** | top speed +5% / level | 60k, 110k, 175k |
| **TYRES** | steering rate +8% / level | 45k, 85k, 140k |
| **NITRO** | burn −12%, refill +18% / level | 50k, 95k, 155k |
| **WEIGHT** | acceleration +7% / level | 40k, 78k, 130k |

### Cloud saves

Progress (chapter, money, upgrades, best laps, takedowns) is saved locally to
`user://nitro_rush_career.json` **and** synced to Supabase, so reinstalling the
app or switching phones picks the campaign back up where you left it.

The game is **offline-first**: the local write always succeeds and always
happens first. The cloud push is best-effort and never blocks a race, so a
phone with no signal plays exactly as it did before. The garage screen shows the
sync state (`CLOUD SAVE: SYNCED / RETRYING / OFFLINE`).

| | |
| --- | --- |
| Project | `myjglddakhbszhflqznf` (eu-west-3, Postgres 17) |
| Table | `public.career_profiles` |
| Identity | a UUID4 generated on first launch, stored in `user://player_id.txt` |
| Client key | publishable/anon — the only key that ships in the APK |

**Security.** The table has row level security keyed on the `x-player-id`
request header, so a device can only ever read or write its own row. Verified
directly against the REST API: device A reads back its own row, device B gets
`[]`, and an unauthenticated caller gets `[]`. The `service_role` key is never
placed in the APK.

Cloud restore only adopts the remote copy when it is genuinely further along;
a stale cloud row can never roll a local campaign backwards.

## 📖 The story

> *"The fastest way out of Katwe is sideways."*

Mose Kigozi fixes cars in his uncle's yard in Katwe. Two years ago his brother
Bravo left for a night race on the Entebbe expressway and never came back — his
car was found with the brake lines cut clean. When the landlord comes for the
welder, Mose takes Bravo's hatchback into the backstreet scene to save the garage.

What starts as rent money becomes a hunt: a missing box of compound, a purple
coupe, a fixed race list in the Chairman's handwriting, and a city where a name is
only worth who can vouch for it.

**Chapters**

| # | Chapter | District | Rival |
| --- | --- | --- | --- |
| 1 | Katwe Dawn | Katwe, Kampala Central | Nabbie Atim |
| 2 | Owino Rush | St. Balikuddembe market | Nabbie Atim |
| 3 | Expressway Nights | Entebbe toll road | Tom Ssekandi |
| 4 | Namboole | Mandela National Stadium | Grey Ssali |
| 5 | Source of the Nile | Jinja | Aisha Nabatanzi |
| 6 | Sipi Highlands | Mt. Elgon, Mbale | Wafula Wanyama |
| 7 | Chairman's Endgame | Nakawa circuit | Arthur Mukasa |

**Cast:** Mose Kigozi (you) · Ssalongo Kyeyune (uncle, garage) · Bravo Kigozi
(your brother, in memory) · Nabbie Atim · Tom Ssekandi · Grey Ssali ·
Aisha Nabatanzi · Wafula Wanyama · Arthur Mukasa (the Chairman)

## 🚗 The cars

Every car is a real 3D model from a CC0 low-poly rally pack (89 cars available).
You drive a different hero car each chapter, starting with your brother's
hatchback and ending in a proper supercar:

`Bravo's Hatchback → Katwe Sprint → Expressway Special → Namboole GT →
Nile Runner → Elgon Climber → E K I B I N A`

The rivals race the other eight (`Kabalagala 1.0 → … → Ekibina Type-X`).

Each model is loaded, re-liveried and its `Roda_*` wheel nodes are driven and
steered live, so wheels spin and turn with the physics.

## 🛠️ Project structure

```
scripts/parts/p01–p21.txt   the game source, in 21 parts (concatenated by CI)
scripts/main.gd              generated - do not edit by hand
assets/models/cars/          89 CC0 low-poly cars (.glb)
assets/models/city/          129 CC0 low-poly city pieces (.glb)
assets/data/cars_meta.json   dimensions + wheel positions per car
assets/sfx/, assets/music/   procedurally generated audio
content/, tools/             content tables and generator scripts
ATTRIBUTIONS.md              full licence breakdown
```

**If you edit the game, edit the part files in order** — CI rebuilds `main.gd`.

| Part | Responsibility |
| --- | --- |
| p01–p02 | state, world, circuit generation |
| p03–p04 | city blocks, start line |
| p05–p06 | cars, grid, timing |
| p07–p10 | audio, HUD, touch controls |
| p11–p14 | input, race loop, lap logic, camera, grip/drift model |
| **p15** | real 3D car fleet loader + physics-visual wheel animation |
| **p16** | the Ugandan story, chapters, districts, cast |
| **p17** | dialogue engine, district restyling, career flow |
| **p18** | Kampala city dressing, sky, ground |
| **p19** | feel pass: collisions, takedowns, drift scoring, career save, garage, minimap, responsive HUD, barriers |
| **p20** | cloud career sync (Supabase), offline-first, RLS-isolated per device |
| **p21** | reference pass: road markings, tacho, speed lines, drift chains, pickups, progress bar, adaptive camera |

## 🧪 Dev tools

```bash
# verify the concatenated script parses
cat scripts/parts/p*.txt > scripts/main.gd
godot --headless --path . --check-only --script res://scripts/main.gd

# headless playtest bot: laps, drift payout, takedowns, money, wall contact
godot --headless --path . tools/feel_test.tscn -- --chapter=5

# plays dialogue -> race -> garage -> next chapter, then checks the save file
godot --headless --path . tools/campaign_test.tscn

# deletes the local save then reboots, proving progress comes back from Supabase
godot --headless --path . tools/cloud_test.tscn -- --phase=1   # write + push
godot --headless --path . tools/cloud_test.tscn -- --phase=2   # reinstall + pull

# screenshots (needs xvfb on linux)
xvfb-run -a godot --path . --rendering-driver opengl3 tools/shots.tscn -- --out=/tmp/shots --chapter=5
```

`feel_test` and `campaign_test` drive the car with the same synthetic inputs a
player uses, so handling changes can be measured instead of guessed at.

## 📊 How it compares to Asphalt Nitro / NFS

![comparison](docs/screenshots/comparison.png)

Reference screenshots: Gameloft's *Asphalt Nitro* and EA's *Need for Speed: No
Limits*, shown at the same size as our own captures.

**What now matches the references** — two passes, both driven by looking at
their screenshots at full size:

| Reference behaviour | Where it is now |
| --- | --- |
| Painted roads: centre dashes, solid edge lines, asphalt grain | `p21` rebuilds the road mesh with UVs (it had none, so no texture could ever land) and generates the strip texture in code |
| Solid barriers before the scenery | concrete barriers + glow rail, hard against the physics clamp |
| Tachometer cluster | `draw_tacho()` — arc, redline, needle, digits |
| Chained drift scoring ("GOOD DRIFT 24M") | `x2…x5` chains with a cash bonus, so stringing two corners pays |
| Progress bar ("PROGRESS 23%") | `draw_progress()` across laps |
| Speed lines and lens streaks at speed | `draw_speed_lines()` + `draw_lens_wisps()`, stronger under nitro |
| Nitro pickups on the racing line | 14 canisters that refill boost and respawn |
| Car kept large in frame | adaptive chase distance 7.2 m → 9.6 m with speed |
| Wet night tarmac | district-driven roughness/metallic so night reads as rain-slick |
| Rubber on the tarmac | skid marks laid by drifts and hard braking, 288-quad ring buffer that fades |
| Body roll, dive, squat | `presence_visuals()` leans the car out of corners, dips the nose under braking, kicks dust over crests |
| Wheels that turn | the GLB wheels are spun and steered — `animate_wheels()` existed and was never called |
| A city that does not end at the loop | travelling-city ring that recycles around the camera, windowed and lit at night |
| Roadside signage and crowds | billboards, bunting, spectators on the barriers, a five-lamp start rig |
| A horizon with a shape | low-poly ridge ring in the haze at 620 m |
| Graded lighting per district | night is cold, contrasty and bloomy; golden hour is warm and saturated |
| A gearbox you can hear | faked six-speed pitch curve plus a wind layer |

**What is still genuinely behind.** Being straight about this, because the
screenshots make it obvious:

1. **Art density.** They ship bespoke-modelled cities with layered facades,
   interiors and hand-placed crowds. We have 129 low-poly CC0 kit pieces plus
   generated window textures. Same *structure*, far less detail. No debris,
   no damage states, no landmarks that belong to one specific corner.
2. **Car fidelity.** Our models are ~3.5k triangles with no interiors, no
   body-kit options and no visual damage. A single Asphalt hero car has more
   polygons than our whole grid.
3. **Lighting.** No SSAO, no screen-space reflections, no avatar. The
   Compatibility renderer plus low-poly assets is the ceiling — glow and
   grading are all it will give us.
4. **Vehicle feel.** Body roll and dive are *presentation*; there is still no
   suspension solver, no weight transfer feeding the tyres, no jumps or air
   time.
5. **Content scale.** 7 chapters and 10 cars, against hundreds of events, 60+
   licensed vehicles, police chases and multiplayer.
6. **Audio.** Procedurally generated WAVs and a pitch-shifted hum, not
   recorded engines and licensed music.

Closing 1–3 is an **art-production problem, not a code problem**: it needs
budgeted models, not more shader work. That conclusion has not changed, and
this pass did not pretend otherwise.

## 🗺️ Circuits

Each district generates a different circuit — different radii, width and
elevation — so chapters don't feel like the same lap seven times.

| District | Road width | Layout | Elevation |
| --- | --- | --- | --- |
| Katwe | 8.6 m | tight backstreet kinks | flat |
| Owino | 7.4 m | the tightest circuit in the game | flat |
| Entebbe Expressway | 11.5 m | long sweepers, 1.6 km | flat |
| Namboole | 10.0 m | mixed stadium ring | flat |
| Jinja | 9.2 m | flowing river bends | ±3 m |
| Sipi Falls | 8.4 m | hairpins on the terrace road | ±26 m |
| Nakawa | 10.5 m | the Chairman's private circuit | flat |

## ⚖️ Legal

All third-party 3D art is **CC0 (public domain)**. All audio is generated by this
repo's own scripts. No assets from Asphalt Nitro, Need for Speed or any other
commercial game are used. See [ATTRIBUTIONS.md](ATTRIBUTIONS.md).
