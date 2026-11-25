# Handshake: the return-pending marker

The marker tells both mods, and the core, that a Boss Rematch has changed save files that are still to be put back.
While it is set, nothing may write a save, change the story or load another save.

Boss Rematch is the only mod that sets the marker. The core and Chapter Select Plus (CSP) read it. A rematch is
practice only: nothing earned in it is kept (owner, 2026-11-23). Boss Rematch's return ticket makes this hold for the
files. The marker makes it hold for everything else that could write one.

Status: specified 2026-11-24. Not built in the core. Boss Rematch's `return_ticket.lua` writes an earlier form of this
marker (`return-pending.txt` in its own folder, with the return folder's path only) and will move to this one. The
UE4SS shared variable is untested in this game.

## The file

**Path:** `ue4ss\Mods\StoryStepsCore\return-pending.txt`, in the core's own folder, so it survives a crash. Installing
a newer core copies the folder's files over but never deletes this one. If the core folder is replaced by hand, the
return ticket still holds the truth (below).

**Contents:** UTF-8, LF line ends, one `key=value` per line, keys in this order. Readers ignore keys they don't know.

```
format=1
owner=BossRematch
state=pending
return_dir=C:\Users\<user>\Documents\My Games\FINAL FANTASY VII REBIRTH\BossRematch-return
save_dir=C:\Users\<user>\Documents\My Games\FINAL FANTASY VII REBIRTH\<platform folder>\<account id>
return_slot=13
since=1764000000
```

- `format`: 1. A reader that meets a higher number treats the marker as set and blocks everything, without
  interpreting it further.
- `owner`: the mod that set the marker. Only that mod restores. Always `BossRematch` for now.
- `state`: `pending` or `restored` (below).
- `return_dir`: the folder holding the backups and `ticket.txt`.
- `save_dir`: the game's save folder the backups came from.
- `return_slot`: the save slot (0–99) the player was playing before the rematch, to load back. `-1` if they started
  it from the title.
- `since`: Unix time when the marker was written.

**Writing it:** to `return-pending.txt.tmp` first, read it back, then rename it into place. The marker is removed by
deleting the file. A reader treats a file that won't parse as set, with state `pending`.

**The ticket is the authority for the files:** `return_dir\ticket.txt` lists every backed-up file and its size. When
the marker and the ticket disagree:
- a marker without a ticket means the files are already restored, so it is treated as `restored`;
- a ticket without a marker only happens when the core folder was removed, and Boss Rematch restores it at start.

## The live flag

A UE4SS shared variable, `StoryStepsCore.ReturnPending`, holds the state as a string: `"pending"`, `"restored"`, or
`""` when there is no marker.
- **Writers:** the core sets it from the file at start; Boss Rematch updates it whenever it writes or removes the file.
- **Readers:** every mod reads the variable during play, never the file each frame.

The variable is untested in this game. If UE4SS's shared variables don't work here, the core exposes the same value
through a function the mods call, and the file stays the persistent copy.

## When it is set and cleared

| Moment | What happens | Marker |
| --- | --- | --- |
| Before a rematch | Boss Rematch copies every save file out and reads each back. Then it writes the return folder's README and `ticket.txt`. | none yet: a crash leaves the saves untouched |
| Ticket written | The marker is written, `state=pending`, and the live flag is set. **Only after this** may Boss Rematch place the graft in the autosave slot and load it. | `pending` |
| The rematch | The fight, retries and phases. The game may autosave into slot 000 and write `ff7rebirthcommon.sav` and `ff7rebirthdevice.sav`. | `pending` |
| The return | It happens whenever the **title screen** is reached while `pending`: the player chose Return, the game was over, or they quit. With no story state in memory, Boss Rematch restores every file and verifies it, sets aside slots the rematch created, and removes the ticket. The game's live settings go back to the player's: difficulty, and anything else the rematch changed in memory (open: the live difficulty switch isn't found yet, so this may need a game restart). | `restored` |
| The player's save loaded | Boss Rematch loads `return_slot` from the title, after checking that its file matches the backup. Once the load has finished and the step counter reads the file's value, the marker is removed and the live flag set to `""`. Any other load from the title also clears it, because every file on disk is the player's again. | none |
| Game start, marker `pending` | Left by a crash or a force close. Before the title, Boss Rematch's start-up code restores as above and clears the marker, since nothing is loaded yet. | none |
| Game start, marker `restored` | The files are already the player's, so the core clears the marker. | none |
| Game start, owner mod missing | The core keeps the marker and blocks everything below. It shows the player the return folder's `README.txt`, which says how to copy the files back by hand. | kept |

## What each part blocks while the marker is set (either state)

| Who | Blocks | Why |
| --- | --- | --- |
| Core | **Every save**: the Save menu, all slots and save points. | A rematch's state must never reach a slot. The ticket would restore slots that existed and set aside new ones, but the player would think they saved. |
| Core | **Load from the in-game menu** (System > Load). | A save the player loaded and played mid-rematch would be put back to its backup by the return, and their progress lost. The way out of a rematch is the return. |
| Core | **The game's Chapter Select**, including its "Select difficulty" prompt. | It autosaves at the chapter's start and changes the story. |
| CSP | Opening its step list and every jump. It tells the player: "A Boss Rematch is in progress. Return from it first." | Its changes are permanent. |
| Boss Rematch | A second rematch. `return_ticket.open` already refuses with `return_pending`. | A second backup would record the first rematch's state as the player's. |

**The way back to the title may be locked for a while.** Before some story fights and cutscenes, the game won't open
its main menu (Cloud walks slowly). This was seen at the Rude and Elena fight in the Mythril Mine. Winning the fight or
walking away from the trigger ends it. Boss checkpoints often stand right there. While it lasts, Boss Rematch's Return
waits and tells the player why, and the marker stays `pending`. A crash or force close in that state is handled by the
start-up restore as usual. The core should expose the state once CSP finds what drives it.

**Autosaves** into slot 000 are allowed during `pending` if the core can't block them cleanly: the return restores
slot 000. In `restored` the game is at the title, which never saves.

**Hooks:** the core blocks these through the game's own menu and save functions. Which functions, and whether a
blocked save looks clean to the player, is still to be found in the game. Until then, Boss Rematch's return ticket is
the guarantee and the blocks are what the player sees.

## Seen in the game (2026-11-24) 🧪

Boss Rematch's test of the return ticket and marker:
- The start-up restore runs when the Lua mods start, about 20 s after UE4SS. That is before the game reads its save
  slots, so a crashed rematch comes back clean, but **after it reads `ff7rebirthcommon.sav`**.
  - So a restore at start can't fix in-memory settings. No mod writes `common.sav` during a rematch.
  - If the restore finds it changed anyway, the player is asked to restart once. Alternatively, the native helper
    restores before the engine reads it.
- The game's own way back to the title works from a grafted save: System > Title Screen, then two confirmations. The
  restore at the title took 5 s. Backing up in game took 4 s on the game thread, so it needs a "preparing" screen.
- `ModRef:SetSharedVariable` and `GetSharedVariable` run in this game. Reading a value across mods is still to check.
- Save folder: `KismetSystemLibrary.GetPlatformUserDir()` follows a moved Documents folder, and `USERPROFILE` doesn't.
  The account folder needs a directory listing. `io.popen` works but costs about 5 s, and Steam can hold several
  accounts.

**Owner present:** the core's start-up treats Boss Rematch as installed when
`ue4ss\Mods\BossRematch\enabled.txt` exists. Boss Rematch ships that file (it is also how UE4SS loads the mod).
Boss Rematch writes the marker in `StoryStepsCore\` when `StoryStepsCore\Scripts\main.lua` exists, and in its
own folder otherwise. Its menu asks `core:allows("rematch")` and `core:difficulties()` when the core is installed.

## Outside any marker

- Platform achievements unlocked during a rematch stay unlocked.
- After a crash, if the player starts the game on another PC before this one has restored, the platform cloud may hold
  the rematch's autosave. The marker and the ticket are local.
