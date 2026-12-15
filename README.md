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

<!-- pictures -->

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
3. comments out `GUEST_BAN` in `config/config.txt`, because players arrive as guests on this engine;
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
- **Engine logs** are in `%TEMP%\rustyond-serve\<port>.out` and `.err`. Game logs are in `data/logs` as usual.
- **If you change game code**, run `python tools/voidcrew2/vc2.py setup --rebuild` and start again.
- **If you want your own engine build**, put your checkout in the `Voidcrew2-engine` folder beside this
  one, or point `VC2_ENGINE_DIR` at it. `setup` leaves a checkout with local changes alone.
- **Dream Daemon is not the target.** The checks ran on the engine. Whether everything still works under Dream Daemon is unknown.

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
