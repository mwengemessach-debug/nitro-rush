# 🏁 NITRO RUSH

An **Asphalt Nitro–inspired** arcade racer built with Godot 4. 100% procedural — track, cars, neon city, HUD, engine audio are all generated in code. No copyrighted assets.

## 📥 Get the APK on your phone

1. Open this repo on your phone
2. Tap **Releases** (in the menu) 
3. Download **NitroRush.apk**
4. Install it — allow "install unknown apps" when Android asks

The APK is built automatically by GitHub Actions on every push. Build progress is in the **Actions** tab.

## 🎮 How to play (touch)

- Steer with the **<** **>** buttons
- Hold **DRIFT** through corners to charge the NITRO meter
- Tap **NITRO** to boost — 187 → 280 km/h
- Hold a drift ~1 second, release for a **drift mini-boost**
- 3 laps, beat the 4 rivals

Desktop: A/D or arrows steer, SHIFT drift, SPACE nitro, S brake, ESC pause.

## 🛠️ Project structure

- `scripts/parts/p01–p14.txt` — the game source, in 14 parts
- `.github/workflows/build-android.yml` — CI: concatenates the parts into `scripts/main.gd`, then headless-exports a signed APK with Godot 4.3

If you edit the game, edit the part files **in order** — CI rebuilds `main.gd` automatically.

## ⚖️ Legal

Gameplay inspired by Gameloft's Asphalt Nitro. All code and visuals in this repo are original.
