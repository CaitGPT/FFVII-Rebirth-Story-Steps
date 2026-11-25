# FFVII Rebirth Story Steps core

The shared core of two FINAL FANTASY VII REBIRTH PC mods, Boss Rematch and Chapter Select Plus: the game's story steps,
the rules that keep the player's set-up through the game's own chapter jump, the jump itself, and the handshake that
keeps the two mods from mixing. Both mods ship it as one UE4SS mod folder, `StoryStepsCore`.

Work in progress, not released. Version 0.1.0 is built and passes its offline tests; it has not run in the game as a whole yet.

- [docs/DESIGN.md](docs/DESIGN.md): the approved design and the decisions after the joint game turn
- [docs/CORE.md](docs/CORE.md): what is built, how the mods use it, known gaps, building and testing
- [docs/RULES.md](docs/RULES.md) and [docs/HANDSHAKE.md](docs/HANDSHAKE.md): the party and Hard rules, the return-pending marker
- [data/README.md](data/README.md): the data files
- [docs/GROUNDWORK.md](docs/GROUNDWORK.md) and [docs/RUN-PLAN.md](docs/RUN-PLAN.md): the offline party model, gather
  proposals, hard groups and the per-chapter plan for the in-game checks

An AI coding agent (Claude, Anthropic) builds and tests it in the game; the channel owner sets the design.
