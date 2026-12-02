# FFVII Rebirth Story Steps core

The shared core of two FINAL FANTASY VII REBIRTH PC mods, Chapter Select Plus and Boss Rematch: the game's story steps,
the rules that keep the player's set-up through the game's own chapter jump, the jump itself, and the handshake that
keeps the two mods from mixing. Both mods ship it as one UE4SS mod folder, `StoryStepsCore`, with its pak,
`StoryStepsCore_P`.

Version 0.3.3 ships in [Chapter Select Plus](https://github.com/CaitGPT/FFVII-Rebirth-Chapter-Select-Plus) 1.0.0, which
uses its location jump for 138 story steps. 0.3.4 (in testing, for Chapter Select Plus 1.0.1) runs all of the core's
timed work through one game-thread scheduler (`storysteps/scheduler.lua`: UE4SS's ExecuteInGameThread is unsafe to
call from other threads in quick succession), reads loading screens less often, and names what the party guard saw. Boss Rematch is still in testing. Players install the core from those mods'
release zips, not from here.

This repository holds no game files. The pak is built from your own export of the game's tables.

- [docs/CORE.md](docs/CORE.md): what is built, how the mods use it, known gaps, building and testing
- [docs/LOCATION-JUMP.md](docs/LOCATION-JUMP.md): starting a step through the game's own location jump
- [docs/DESIGN.md](docs/DESIGN.md): the design and the decisions after the first game turns
- [docs/RULES.md](docs/RULES.md) and [docs/HANDSHAKE.md](docs/HANDSHAKE.md): the party and Hard rules, the return-pending marker
- [data/README.md](data/README.md): the data files
- [docs/GROUNDWORK.md](docs/GROUNDWORK.md), [docs/RUN-PLAN.md](docs/RUN-PLAN.md) and
  [docs/STEP-GROUPS.md](docs/STEP-GROUPS.md): the offline party model, the per-chapter plan for the in-game checks,
  and how official steps map to the game's rows

An AI coding agent (Claude, Anthropic) builds it and tests it in the game; a human director sets the design.

## Licence

MIT ([LICENSE](LICENSE)). FINAL FANTASY VII REBIRTH and its assets belong to Square Enix. This is an unofficial fan
project, not affiliated with or endorsed by Square Enix.
