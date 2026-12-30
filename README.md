# Goblin Time

[![build and tests](https://github.com/2xDeveloper/goblin-time/actions/workflows/tests.yml/badge.svg)](https://github.com/2xDeveloper/goblin-time/actions/workflows/tests.yml)

A same-room party game for iPhone. One to four friends run a pizza shop, pay the rent at the end of every day and fight
off the goblins that crawl out of the vents.

![Three phone screens: a cook carrying pizzas, a cashier walking through the kitchen, and a security guard at the front door](docs/shifts.jpg)

## What it does

- One phone hosts and up to three others join over the local network. There is no server and no account.
- Bots fill the empty jobs, so one person can play alone.
- There are four jobs, and each has its own ability: the cook speeds up, the cashier yells, the janitor swings a mop and
  the security guard tackles people.
- Players bake, serve, clean and collect cash. The rent goes up every day, and the game ends if the shop cannot pay it.
- The money buys ovens, tables, faster shoes, hired workers, a drive-thru window, a party room and a boba bar.
- Things go wrong: goblins, thieves, angry customers, oven fires and a health inspector.
- A laptop on the same Wi-Fi can show a live dashboard with a small map, scores and tasks.

![Dashboard in a web browser with four player cards, a ranking and a map of the shop](docs/dashboard.jpg)

*The dashboard, filled with sample data.*

## How it works

The host phone runs the whole game 30 times per second and sends snapshots of the world to the other phones 15 times per
second. Each phone moves its own character right away, with the same walking code as the host, and blends everybody else
between two snapshots.

| Folder | Job |
|---|---|
| [`App/Core`](App/Core) | Data that every phone shares: the map, balance numbers, snapshots, network messages |
| [`App/Sim`](App/Sim) | The simulation that only the host runs: customers, kitchen, money, fights, bots |
| [`App/Net`](App/Net) | Lobby, connection, prediction, smoothing and the dashboard server |
| [`App/View`](App/View), [`App/UI`](App/UI), [`App/Audio`](App/Audio) | SceneKit world, SwiftUI screens, sound |
| [`Tests`](Tests) | Test programs for `App/Core`, `App/Sim` and `App/Net/Pure` |

- The simulation and the network logic import only Foundation and simd. The tests compile them into a Mac command line
  program. One test lets four bots run the shop for several days without a phone or a simulator:
  [`Tests/HeadlessSoak/main.swift`](Tests/HeadlessSoak/main.swift).
- The network test connects the real host and client code through a fake network that delays and reorders messages and
  drops 12 percent of the unreliable ones. It checks that movement stays smooth, that a player who leaves is replaced by
  a bot, and that broken data does no harm: [`Tests/HeadlessNet/main.swift`](Tests/HeadlessNet/main.swift).
- Bots press the same buttons as a player and claim a job before they start it, so two bots do not run to the same
  table: [`App/Sim/Bots.swift`](App/Sim/Bots.swift).
- A character who gets thrown turns into a ragdoll of 13 points. Springs pull the arms and legs back toward the normal
  pose: [`App/View/CharacterRagdoll.swift`](App/View/CharacterRagdoll.swift).
- The dashboard is one web page, served by a small HTTP server inside the game:
  [`App/Net/NetTVServer.swift`](App/Net/NetTVServer.swift) and [`App/Net/NetTVPage.swift`](App/Net/NetTVPage.swift).

There are no 3D model files. The shop, the characters and the surface textures are all built in code.

## Run it

You need a Mac with Xcode. The project was made with Xcode 26, and the game runs on iOS 17 or later.

1. Open `GoblinTime.xcodeproj`.
2. Pick an iPhone simulator and press Run, then tap PLAY SOLO.
3. To use real phones, open Signing & Capabilities, turn on automatic signing, choose your team and change the bundle id
   `com.example.goblintime`. One phone taps HOST, the others tap JOIN.

The tests run in Terminal on the Mac:

```bash
bash tools/headless.sh Tests/HeadlessSoak 3        # four bots run the shop for three days
bash tools/headless.sh Tests/HeadlessNet           # host and fake phones on a bad network
bash tools/headless.sh Tests/HeadlessIntegration   # whole games, also with random input
bash tools/headless.sh Tests/HeadlessKitchen       # cooking, money and the end of a day
bash tools/headless.sh Tests/HeadlessCustomers     # lines, tables and the drive-thru
bash tools/headless.sh Tests/HeadlessChaos         # troublemakers, goblins, fires and the inspector
bash tools/headless.sh Tests/HeadlessPhysics       # walking, collisions, throwing and path finding
bash tools/headless.sh Tests/HeadlessBots          # what each bot decides to do
bash tools/headless.sh Tests/HeadlessTasks         # personal tasks
bash tools/headless.sh Tests/HeadlessExpansion     # new rooms, hired workers and shoes
```

Many of the sounds and the app icon are made by Python scripts. This step is optional, because the finished files are in
the repo. The sounds need `ffmpeg` on the PATH.

```bash
pip install numpy pillow
python tools/audio/build.py   # synthesized effects and gibberish voices
python tools/icon.py          # app icon
```

The music and the recorded effects come from other people. They are listed with their licenses in
[CREDITS.md](CREDITS.md).

## Built with

Swift 5, SceneKit, SwiftUI, MultipeerConnectivity, Network.framework, AVAudioEngine and simd. No third-party packages.

## Status

Playable prototype, November 2026.
