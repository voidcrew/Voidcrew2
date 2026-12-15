# Voidcrew 2

Voidcrew is a ship-based Space Station 13 game. Crews buy a ship, fly it across an overmap, land
on planets, asteroids and ruins, trade at outposts and fight whatever they meet. It is a fork of
[/tg/station](https://tgstation13.org/), inspired by [Shiptest](https://github.com/shiptest-ss13/Shiptest).

Voidcrew 2 is that game moved off BYOND's Dream Daemon onto its own server,
[the Voidcrew 2 engine](https://github.com/voidcrew/Voidcrew2-engine), written in Rust. The game is still
compiled with BYOND's compiler and played with BYOND's client. The reason for the move was
planets: on the new engine a 510x510 planet three levels deep is ready about ten seconds after a
ship asks for it, several can load at once, and the round keeps running while they do.

**Development stopped in December 2026.** Both repositories are archives. Fork them and do what you
like; nobody is answering issues.

<p align="center"><img src=".github/readme/daynight-cycle.gif" alt="A full day on the beach, from night through noon to sunset and back." width="49%"> <img src=".github/readme/waterfall-cliff.gif" alt="A waterfall in the rain." width="49%"></p>

<table>
<tr><td width="33%" valign="top"><img src=".github/readme/biome-cloud-forest.png" alt="The cloud forest."><br><sub>The cloud forest.</sub></td><td width="33%" valign="top"><img src=".github/readme/daynight-sunset-glitter.png" alt="Sunset on the sea."><br><sub>Sunset on the sea.</sub></td><td width="33%" valign="top"><img src=".github/readme/mountain-range-map.png" alt="A mountain range from above."><br><sub>A mountain range from above.</sub></td></tr>
</table>

These show the generated planet on the [`planets`](https://github.com/voidcrew/Voidcrew2/tree/planets) branch. [More pictures](#pictures) are further down.

## Run it

You need Windows and:

- [BYOND 516](https://www.byond.com/download/) installed in its default folder (or set `BYOND_BIN` to its `bin` folder)
- [Git](https://git-scm.com/)
- [Python](https://www.python.org/) 3.9 or newer
- [Rust](https://rustup.rs/)
- about 15 GB of free disk and 16 GB of memory

Then:

```
git clone https://github.com/voidcrew/Voidcrew2.git
cd Voidcrew2
python tools/voidcrew2/vc2.py setup
python tools/voidcrew2/vc2.py start
```

`setup` takes a while the first time. It:

1. fetches the engine into a `Voidcrew2-engine` folder beside this one, at the commit this version of
   the game was tested with (named in `tools/voidcrew2/engine.json`), and builds it;
2. downloads the 64-bit rust-g library the game calls (`rust_g64.dll`);
3. changes two config files in your checkout: it comments out `GUEST_BAN` in `config/config.txt`, because players
   arrive as guests on this engine, and adds the three lines that turn on the engine's fast planet paths to
   `config/voidcrew/voidcrew_config.txt` (`RUSTDREAM_RECIPE_PLANETS`, `RUSTDREAM_CHECKED_UNLOAD`,
   `RUSTDREAM_NATIVE_LIGHTING 1`);
4. builds the game with `tools/build/build.bat`.

`start` starts the server on port 25567 and waits until the round has set itself up, which takes a
few minutes. Then open the BYOND client, choose **Open Location** and enter:

```
byond://127.0.0.1:25567
```

Other commands:

```
python tools/voidcrew2/vc2.py status
python tools/voidcrew2/vc2.py stop
python tools/voidcrew2/vc2.py start --port 4000 --bind 192.168.1.20
```

`--bind` makes the server listen on that address of your PC so others on your network can join.
Don't put it on the open internet: see "What is not done" in the
[engine README](https://github.com/voidcrew/Voidcrew2-engine#what-is-not-done).

### Things to know

- **Everyone is a guest.** The engine cannot check BYOND accounts, so names look like `Guest-1234567890`.
  The name stays the same for the same PC. To make yourself an admin, add that name to `config/admins.txt`
  as on any /tg/ server.
- **Large planets are off by default.** Add `RUSTDREAM_BIG_PLANET ice` (or `lava`, `ice_pair`, `lava_pair`) to
  `config/voidcrew/voidcrew_config.txt` and the overmap charts a 510x510 planet of that kind.
- **The new generated planet is on the `planets` branch**, not on `main`. See the next section.
- **Engine logs** are in `%TEMP%\rustyond-serve\<port>.out` and `.err`. Game logs are in `data/logs` as usual.
- **If you change game code**, run `python tools/voidcrew2/vc2.py setup --rebuild` and start again.
- **If you want your own engine build**, put your checkout in the `Voidcrew2-engine` folder beside this
  one, or point `VC2_ENGINE_DIR` at it. `setup` leaves a checkout with local changes alone.
- **Dream Daemon is not the target.** The checks ran on the engine. Whether everything still works under Dream Daemon is unknown.

### Try the big beach planet (512x512x3)

The generated beach planet in the pictures is on the [`planets`](https://github.com/voidcrew/Voidcrew2/tree/planets)
branch. Built the normal way, that branch gives a small one (123x123, three levels) in an ordinary round. The big
one is a build switch:

```
git clone -b planets https://github.com/voidcrew/Voidcrew2.git
cd Voidcrew2
python tools/voidcrew2/vc2.py setup
del tgstation.dmb
tools\build\build.bat dm -DPLANET_TEST -DPLANET_TEST_LARGE
python tools/voidcrew2/vc2.py start
```

Then open `byond://127.0.0.1:25567` in the BYOND client.

- This is a test build: the beach planet is the only planet on the chart, and the server starts building it as
  soon as it is up. In the last check it was ready about 20 seconds later.
- You arrive in the lobby as a guest. Observe and jump to the planet, or take a ship there.
- To go back to a normal round, delete `tgstation.dmb` and run `python tools/voidcrew2/vc2.py setup --rebuild`.
- `-DPLANET_TEST` alone gives the same test build with the small planet.

## What is where

| Path | What |
|---|---|
| `voidcrew/modules/` | Voidcrew's own features: overmap, ships, missions, outposts, planets and the rest |
| `voidcrew/modules/rustdream/` | Everything that talks to the engine: planet building and removal, lighting, images, signals |
| `voidcrew/modules/rustdream_bench/`, `tools/rustdream_bench/` | The benchmark rounds used to measure the engine |
| `tools/voidcrew2/` | The setup and start script, and the engine commit this version pairs with |
| `code/`, `_maps/` and the rest | Upstream /tg/station. Changes there are marked `VOIDCREW EDIT` |

Fast paths can be switched off one by one when you suspect one of them. Set the environment variable
`RUSTDREAM_DISABLE` to a comma-separated list before `start`, or use `RUSTDREAM_DISABLE` lines in the
config. Search the code for `RUSTDREAM_DISABLE` to see the names.

## Branches

| Branch | What |
|---|---|
| `main` | The last version that passed every check. Pairs with the engine's `main`. Start here. |
| `staging` | `main` plus slower-tick fixes for removing derelict ships and building NPC crews. Measured, but not put through the full checks. Pairs with the engine's `staging`. |
| `planets` | The new planet work: a generated beach planet with mountains, gorges, sea caves and a day and night cycle. It was never merged into `main` and is based on an older `main`. |
| `planets-mountain-edges` | `planets` plus five unfinished commits. |
| `measurement` | `main` plus the benchmark harness used for the numbers in the engine README. |
| `master` | The last version that ran on BYOND's Dream Daemon, before the move. |

## Pictures

The new generated planet from the [`planets`](https://github.com/voidcrew/Voidcrew2/tree/planets) branch. Everything in the first four groups is a screenshot or recording from the game.

### Biomes

<table>
<tr><td width="33%" valign="top"><img src=".github/readme/biome-cloud-forest.png" alt="The cloud forest, with tree ferns, mushrooms and mist."><br><sub>The cloud forest, with tree ferns, mushrooms and mist.</sub></td><td width="33%" valign="top"><img src=".github/readme/biome-mangrove.png" alt="A mangrove swamp at the river mouth."><br><sub>A mangrove swamp at the river mouth.</sub></td><td width="33%" valign="top"><img src=".github/readme/biome-dune-sea.png" alt="The dune sea."><br><sub>The dune sea.</sub></td></tr>
<tr><td width="33%" valign="top"><img src=".github/readme/biome-salt-pan.png" alt="A salt pan with pink brine pools."><br><sub>A salt pan with pink brine pools.</sub></td><td width="33%" valign="top"><img src=".github/readme/biome-black-sand.png" alt="A black sand shore with basalt columns."><br><sub>A black sand shore with basalt columns.</sub></td><td width="33%" valign="top"><img src=".github/readme/biome-coral-shallows.png" alt="Coral and kelp in the shallows."><br><sub>Coral and kelp in the shallows.</sub></td></tr>
<tr><td width="33%" valign="top"><img src=".github/readme/biome-coast-waterfall.png" alt="A waterfall dropping from a cliff into a pool."><br><sub>A waterfall dropping from a cliff into a pool.</sub></td><td width="33%" valign="top"><img src=".github/readme/biome-hot-springs.png" alt="Amber hot spring terraces."><br><sub>Amber hot spring terraces.</sub></td><td width="33%" valign="top"><img src=".github/readme/coast-waterfall-golden-hour.png" alt="A waterfall on the coast late in the day."><br><sub>A waterfall on the coast late in the day.</sub></td></tr>
</table>

### Day and night

<table>
<tr><td width="33%" valign="top"><img src=".github/readme/daynight-cycle.gif" alt="A full day on the beach, sped up. A day in the game lasts 48 minutes."><br><sub>A full day on the beach, sped up. A day in the game lasts 48 minutes.</sub></td><td width="33%" valign="top"><img src=".github/readme/daynight-four-times.png" alt="The same beach at dawn, midday, sunset and night."><br><sub>The same beach at dawn, midday, sunset and night.</sub></td><td width="33%" valign="top"><img src=".github/readme/daynight-sunset-glitter.png" alt="Sunset, with the light glittering on the sea."><br><sub>Sunset, with the light glittering on the sea.</sub></td></tr>
<tr><td width="33%" valign="top"><img src=".github/readme/daynight-golden-hour-beach.png" alt="Long palm shadows on the beach late in the day."><br><sub>Long palm shadows on the beach late in the day.</sub></td><td width="33%" valign="top"><img src=".github/readme/daynight-sunset-cliff-falls.png" alt="A cliff and river mouth at sunset."><br><sub>A cliff and river mouth at sunset.</sub></td><td width="33%" valign="top"><img src=".github/readme/daynight-forest-golden-hour.png" alt="The cloud forest late in the day."><br><sub>The cloud forest late in the day.</sub></td></tr>
</table>

### Water and caves

<table>
<tr><td width="33%" valign="top"><img src=".github/readme/waterfall-cliff.gif" alt="A waterfall in the rain."><br><sub>A waterfall in the rain.</sub></td><td width="33%" valign="top"><img src=".github/readme/surf-sea-stacks.gif" alt="Surf breaking on the shore and around sea stacks."><br><sub>Surf breaking on the shore and around sea stacks.</sub></td><td width="33%" valign="top"><img src=".github/readme/cave-waterfall.gif" alt="A waterfall falling into an underground lake."><br><sub>A waterfall falling into an underground lake.</sub></td></tr>
<tr><td width="33%" valign="top"><img src=".github/readme/cave-exit-arch.png" alt="A lit stone arch marks the way out of a cave."><br><sub>A lit stone arch marks the way out of a cave.</sub></td><td width="33%" valign="top"><img src=".github/readme/cave-pool-daylight.png" alt="Daylight reaching a pool inside a cave."><br><sub>Daylight reaching a pool inside a cave.</sub></td><td width="33%" valign="top"><img src=".github/readme/mountain-pool.png" alt="Swimming in a mountain pool under a waterfall."><br><sub>Swimming in a mountain pool under a waterfall.</sub></td></tr>
</table>

### Mountains

<table>
<tr><td width="33%" valign="top"><img src=".github/readme/mountain-pass.png" alt="Walking a pass between two peaks."><br><sub>Walking a pass between two peaks.</sub></td><td width="33%" valign="top"><img src=".github/readme/mountain-range-wide.png" alt="A snow-capped range with a pass, pools and a waterfall, seen with a wider camera that was tried and not kept."><br><sub>A snow-capped range with a pass, pools and a waterfall, seen with a wider camera that was tried and not kept.</sub></td><td width="33%" valign="top"><img src=".github/readme/coast-wide-view.png" alt="A stretch of coast with the same wider camera."><br><sub>A stretch of coast with the same wider camera.</sub></td></tr>
</table>

### Design renders

These were drawn by the offline tool used to design the planet before it was built in the game, with the same sprites. The tool is not in this repository.

<table>
<tr><td width="33%" valign="top"><img src=".github/readme/planet-overview-small.png" alt="A small planet: beaches, jungle, a mountain and reefs."><br><sub>A small planet: beaches, jungle, a mountain and reefs.</sub></td><td width="33%" valign="top"><img src=".github/readme/planet-overview-large.png" alt="A large planet, with island chains and several mountain ranges."><br><sub>A large planet, with island chains and several mountain ranges.</sub></td><td width="33%" valign="top"><img src=".github/readme/mountain-range-map.png" alt="A mountain range."><br><sub>A mountain range.</sub></td></tr>
<tr><td width="33%" valign="top"><img src=".github/readme/mountain-summit.png" alt="Snow and cloud on a summit."><br><sub>Snow and cloud on a summit.</sub></td><td width="33%" valign="top"><img src=".github/readme/mountain-shore-waterfall.png" alt="A thin waterfall at the foot of the mountains."><br><sub>A thin waterfall at the foot of the mountains.</sub></td><td width="33%" valign="top"><img src=".github/readme/blacksand-gorge.png" alt="A river falling into a gorge on the black sand coast."><br><sub>A river falling into a gorge on the black sand coast.</sub></td></tr>
<tr><td width="33%" valign="top"><img src=".github/readme/blacksand-glass-beach.png" alt="Basalt columns, obsidian and small caves on a black sand beach."><br><sub>Basalt columns, obsidian and small caves on a black sand beach.</sub></td><td width="33%" valign="top"><img src=".github/readme/mangrove-river-mouth.png" alt="Mangrove channels running out to sea."><br><sub>Mangrove channels running out to sea.</sub></td><td width="33%" valign="top"><img src=".github/readme/cloudforest-tarn.png" alt="A dark pool in the cloud forest, with a cave and a waterfall behind it."><br><sub>A dark pool in the cloud forest, with a cave and a waterfall behind it.</sub></td></tr>
<tr><td width="33%" valign="top"><img src=".github/readme/saltpan-coast.png" alt="A salt pan beside the sea."><br><sub>A salt pan beside the sea.</sub></td><td width="33%" valign="top"><img src=".github/readme/dunesea-oasis.png" alt="An oasis among the dunes."><br><sub>An oasis among the dunes.</sub></td><td width="33%" valign="top"><img src=".github/readme/shallows-kelp-and-coral.png" alt="Kelp beds on the left, a coral reef on the right."><br><sub>Kelp beds on the left, a coral reef on the right.</sub></td></tr>
<tr><td width="33%" valign="top"><img src=".github/readme/art-flora-sprites.png" alt="Some of the plants and rocks drawn for the planet."><br><sub>Some of the plants and rocks drawn for the planet.</sub></td><td width="33%"></td><td width="33%"></td></tr>
</table>

## The original guides

These describe the BYOND version and /tg/station in general. They are still useful for mapping and
for how the code is laid out.

- [Downloading](.github/guides/DOWNLOADING.md)
- [Running a server](.github/guides/RUNNING_A_SERVER.md)
- [Maps and Away Missions](.github/guides/MAPS_AND_AWAY_MISSIONS.md)
- [How to compile in VSCode and other build options](tools/build/README.md)

## LICENSE

All code after [commit 333c566b88108de218d882840e61928a9b759d8f on 2014/31/12 at 4:38 PM PST](https://github.com/tgstation/tgstation/commit/333c566b88108de218d882840e61928a9b759d8f) is licensed under [GNU AGPL v3](https://www.gnu.org/licenses/agpl-3.0.html).

All code before [commit 333c566b88108de218d882840e61928a9b759d8f on 2014/31/12 at 4:38 PM PST](https://github.com/tgstation/tgstation/commit/333c566b88108de218d882840e61928a9b759d8f) is licensed under [GNU GPL v3](https://www.gnu.org/licenses/gpl-3.0.html).
(Including tools unless their readme specifies otherwise.)

See LICENSE and GPLv3.txt for more details.

The TGS DMAPI is licensed as a subproject under the MIT license.

See the footer of [code/\_\_DEFINES/tgs.dm](./code/__DEFINES/tgs.dm) and [code/modules/tgs/LICENSE](./code/modules/tgs/LICENSE) for the MIT license.

All assets including icons and sound are under a [Creative Commons 3.0 BY-SA license](https://creativecommons.org/licenses/by-sa/3.0/) unless otherwise indicated.

The engine has its own licence file in [its repository](https://github.com/voidcrew/Voidcrew2-engine/blob/main/LICENSE.md).
