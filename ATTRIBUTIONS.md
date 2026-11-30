# Attributions & Licences

Nitro Rush: Kampala combines original code with third-party art assets. Everything
third-party below is **CC0 1.0 Universal (public domain dedication)** — free for
commercial use, no permission or payment required. Credit is given anyway.

## 3D vehicle models — 89 cars

- **Scitizia: frota 64 bits** — 89 low-poly fictional rally cars in glTF 2.0 (.glb)
- Author: **kayquer**
- Source: https://github.com/kayquer/scitizia-frota-64
- Licence: **CC0 1.0** (see `assets/models/cars/LICENSE_CC0.txt`)
- Used for: every drivable and rival car in the game
- Note: car names, fictional manufacturers and performance figures in
  `assets/data/frota_catalogo.json` also originate from this pack; the in-game
  Ugandan car names (Kabalagala 1.0, Kalerwe 1.3, etc.) are ours.

## 3D city / street models — 129 pieces

- **Kit Cidade Lowpoly** — 129 low-poly city models (houses, shops, trees, street
  furniture, power infrastructure, industrial, public buildings, vehicles, water)
- Author: **kayquer**
- Source: https://github.com/kayquer/kit-cidade-lowpoly
- Licence: **CC0 1.0**
- Used for: every building, tree, lamp, pole and prop in the Kampala districts

## Audio — original, generated for this project

All sound effects and music loops were synthesised from scratch by the generator
script in this repo (`tools/gen_audio.py`). No samples, loops or recordings from
any third party are used.

| File | Content |
| --- | --- |
| `assets/sfx/engine_loop.wav` | layered engine firing + intake noise |
| `assets/sfx/tire_skid_loop.wav` | band-limited tyre squeal |
| `assets/sfx/wind_loop.wav` | wind rush |
| `assets/sfx/nitro_burst.wav` | nitro whoosh + thump |
| `assets/sfx/crash.wav` | metal impact |
| `assets/sfx/countdown_beep.wav`, `countdown_go.wav` | start lights |
| `assets/sfx/checkpoint.wav`, `reward.wav`, `gear_shift.wav`, `ui_click.wav`, `ui_confirm.wav` | UI and race feedback |
| `assets/music/race_kampala.wav` | 124 bpm afrobeat-flavoured race loop |
| `assets/music/race_highlands.wav` | 136 bpm night-race loop |
| `assets/music/menu_theme.wav` | amadinda-style marimba menu theme |
| `assets/music/victory.wav` | results sting |

## Engine

- **Godot Engine 4.3** — MIT licence — https://godotengine.org

## Original code

All gameplay code, the story, the chapters, the dialogue, the AI, the HUD and the
world-dressing system are original work for this project.

## Inspiration

Gameplay is inspired by Gameloft's *Asphalt Nitro* and EA's *Need for Speed*.
No assets, code, trademarks or characters from either game are used. All car
models are fictional low-poly designs, not licensed real-world vehicles.
