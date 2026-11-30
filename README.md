# 🏁 NITRO RUSH: KAMPALA

An **Asphalt Nitro–inspired** arcade street racer set in **Uganda**, built with Godot 4.
Drift through Katwe at dawn, run the rolex through Owino market, blast the Entebbe
expressway at night, take the Nile bridge at Jinja, and climb Sipi on Elgon — then
settle a two-year-old score on the Chairman's own circuit at Nakawa.

Real 3D cars, a 7-chapter story, 7 Ugandan districts, arcade drift + nitro handling,
car-to-car takedowns, drift scoring, and an upgrade economy that saves your progress.

## 📥 Get the APK on your phone

1. Open this repo on your phone
2. Tap **Releases**
3. Download **NitroRush.apk**
4. Install it — allow "install unknown apps" when Android asks

The APK is built automatically by GitHub Actions on every push to `main`.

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
scripts/parts/p01–p20.txt   the game source, in 20 parts (concatenated by CI)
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
