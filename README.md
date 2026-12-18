# The Hob

A 1990s found-footage VHS psychological analog-horror experience for Roblox, inspired by *The Headmate Logs*.

## Overview
Viewed through a grainy 1998 Hi-8 camcorder with battery-draining Night-Shot vision, **The Hob** blends tense audio-driven survival, real-time closet and window ambushes, and two distinct ways to play:

- **Story Mode — *The Bramwell Archive* (Solo or 1–4 Player Co-Op):**
  Investigate four abandoned locations (*The Sealed Mercer House*, *The Bramwell Clinic*, *The Land of Nothingness*, and *Bramwell Estate*), uncover Dr. Bramwell's 1984 Patient Cassette Tapes, and seal the void rift across three endings.
- **PvP Mode — *"Who's Your Daddy?!"* (Asymmetrical Teams: Kids vs. Adults):**
  - **Team Kids:** Unlock windows and deadbolts, hide under beds and inside chutes, and lure Adults toward rattling closets for **Hob**.
  - **Team Adults:** Childproof doors and windows, carry Kids to lit safe rooms, sweep closets with flashlights, and survive **Tuck** until **6:00 AM**.

## Core Mechanics
- **Cover Your Eyes (`[C]`):** Block your vision and rely purely on muffled 3D directional audio to break Hob's psychological lock-on—uncovering too early triggers an immediate lunge.
- **Real-Time Closet & Window Ambushes:** Listen closely for faint wood rattles inside louvered closets, watch for stationary shadow duplicates in dark doorways, and beware of empty closets when turning your back.
- **Two Distinct Threats:**
  - **Hob:** A gaunt, whispering manipulator who taps on windows, mimics voices, and snatches victims into closets.
  - **Tuck:** A relentless brute enforcer who hunts Adults at doors and windows with an extendable neck and head-clamp drag.

## Repository Structure
- `CLAUDE.md` — Engineering rules, Roblox content-rating guidelines, and Blender/Studio workflow standards.
- `GAME.md` — Full game design bible, Story Mode chapters, PvP rules, and development phases.
- `default.project.json` — Rojo project (see mappings below).
- `src/` — Rojo Luau codebase (`ServerScriptService`, `ReplicatedStorage`, `StarterPlayerScripts`).
- `assets/blend/` — Custom sculpted Blender character and environment rigs (`hob.blend`, `tuck.blend`) — Phase 2.

---

## Phase 1 — Core Luau & Rojo Architecture

### Getting started
```bash
rokit install                       # rojo, selene, stylua, luau-lsp (pinned in rokit.toml)
rojo serve                          # then Connect from the Rojo Studio plugin
rojo build -o TheHob.rbxl           # or build a place file
```

| Rojo path | Roblox location |
|---|---|
| `src/shared` | `ReplicatedStorage.Shared` |
| `src/server` | `ServerScriptService.Server` |
| `src/client` | `StarterPlayer.StarterPlayerScripts.Client` |
| (inline) | `SoundService.World` — SoundGroup every world sound routes through |

`*.server.luau` → Script, `*.client.luau` → LocalScript, other `*.luau` → ModuleScript.

### Module map

**Shared (`src/shared`)**
| Module | Purpose |
|---|---|
| `Config` | Every tunable + Phase 2 asset-id slots (empty `""` = not imported; skipped safely) |
| `Constants` | Tag names, player/workspace attribute names, roles, modes, closet states |
| `TargetRules` | **The** authority for CLAUDE.md target rules (Hob → Kids only for physical snatches; Tuck → Adults only) |
| `Remotes` | All RemoteEvents (server creates, client waits) |
| `StoryData` | Tapes 01–04 stages, 6 Patient Tapes, 3 endings |
| `SoundUtil`, `Signal`, `HudTheme` | Audio helper (World group), in-VM events, VHS UI factory |

**Server (`src/server`)**
| Script | Purpose |
|---|---|
| `GameModeService` | Story (*The Bramwell Archive*) tape/stage/ending loop + PvP (*Who's Your Daddy?!*) round loop, teams, maps, lighting, DataStore profiles |
| `HobAIService` | Stalk + lock-on, window/door tapping, closet hiding, closet hunting, shadow duplicates, voice-mimicry lures, psychological lunge |
| `TuckAIService` | Patrol → pound openings → breach → sight/hearing hunt → 3-segment neck clamp → backward drag with 3.5 s flashlight rescue |
| `ClosetAmbushService` | `AmbushCloset` state machine: hide, Hob fold-in, 12-stud rattles, snatch, **Empty-Closet Behind-You** DotProduct jumpscare |
| `CoverEyesService` | Server truth for `[C]`; validates release-while-locked → Hob lunge |
| `FlashlightService` | Mag-Lite `[Q]` state + beam queries (rescues, dissolving duplicates) |
| `OpeningsService` | Doors/windows/deadbolts: Kids unlock (Mischief), Adults lock/childproof/barricade, Tuck strain/breach |
| `InteractableService` | AA batteries, Patient Tapes, Story objective prompts |
| `Lib/*` | `Services` locator, `PlayerState` (sanity, speed modifiers, taken/release, LookSync), `EntitySpawner`, `Mover`, `AnimationPlayer`, `WorldQuery` |

**Client (`src/client`)**
| Script | Purpose |
|---|---|
| `CamcorderController` | Hi-8 HUD: `● REC`, live 1998 timestamp, `[F]` Night-Shot + AA battery drain, interference meter + static that spikes near Hob/Tuck |
| `CoverEyesController` | `[C]` hands/vignette + EqualizerSoundEffect low-pass muffle on `SoundService.World` |
| `FlashlightController` | `[Q]` local beam + LookSync (camera direction for server DotProduct checks) |
| `EntityFXController` | Jumpscares, Behind-You turn check, mimicry subtitles, drag/rescue UI, taken/spectate, closet louver view |
| `GameHudController` | Objectives, PvP clock/mischief, sanity ("NERVE"), banners & tape cards |
| `PromptFilterController` | Shows role-specific prompts only to that role (server still validates) |

### Controls
| Key | Action |
|---|---|
| `F` / ButtonY | Night-Shot (drains AA battery) |
| `C` / L1 (hold) | Cover Your Eyes |
| `Q` / ButtonX | Mag-Lite flashlight (Adults / Investigators) |
| `E` | Hide in / open closets, lock/unlock openings, pick up items |
| `R` | Answer Hob's tapping (Kids) / bang on the glass (Adults) |

### Content rating (Moderate)
No code path deals damage or touches `Humanoid.Health`. Threats lower **Sanity** ("NERVE"), stun, flash static, or pull a player **into the dark** (fade to black + spectate). No blood, gore or dismemberment anywhere.

### Testing in Studio (Phase 1, no art yet)
- Set the `workspace` attribute **`ForceMode`** = `"Story"` or `"PvP"`; for solo PvP set **`SoloRole`** = `"Kid"` or `"Adult"`.
- Missing rigs spawn as **invisible logic proxies** (never visible Part-built characters — CLAUDE.md rule 1), so AI state machines, static meters and prompts work on a graybox.
- Missing maps fall back to the current workspace; a Story `collect` stage with no matching `StoryObjective` auto-completes after 8 s in Studio.
- Static analysis: `luau-lsp analyze --definitions=globalTypes.d.luau --sourcemap=sourcemap.json src` (currently 0 diagnostics).

---

## Phase 2 — Blender & Studio Integration Checklist

1. **Rigs** → `ServerStorage.Entities.Hob` and `.Tuck` (Models, `PrimaryPart = HumanoidRootPart`, Humanoid/AnimationController + Animator, a `Head` part, SurfaceAppearance PBR).
   Tuck needs Motor6Ds `Neck_Lower`, `Neck_Mid`, `Neck_Upper`, `Jaw_Bone`; tune `Config.Tuck.NeckExtendAxis` / `JawAxis` to the bone orientation.
   Optional model attribute `PivotHeight` if the pivot isn't at half height.
2. **Animation / sound / image ids** → `Config.Assets` (`Hob_ClosetFold`, `Hob_WindowTap`, `Tuck_DoorPound`, `Tuck_NeckHeadClamp`, …).
3. **Maps** → `ServerStorage.Maps.MercerHouse`, `BramwellClinic`, `VoidRift`, `BramwellEstate`, `SuburbanHouse`.
4. **Tags** (see `Constants.Tags` comments for children/attributes):

| Tag | On | Key attributes / children |
|---|---|---|
| `AmbushCloset` | Model (pivot faces out) | `Interior`, `Front`, `Door` + `DoorHinge`, `PromptPart`; `StoryCloset` |
| `Opening` | Part/Model | `Kind` (Door/Window/StormDoor), `Locked`, `Childproofed`, `StoryKey`; `Outside` attachment |
| `DarkDoorway` | Part/Attachment | LookVector = duplicate facing |
| `DarknessAnchor`, `HobLurkPoint`, `TuckPatrolPoint` | Part | — |
| `SafeRoom` | invisible Part volume | CanCollide off |
| `PlayerSpawn` | Part | `Team` = Kids/Adults/Investigators/Lobby |
| `AABattery`, `PatientTape`, `StoryObjective` | Part/Model | `TapeIndex`; `ObjectiveId`, `ObjectText`, `ActionText` |

5. **Story objective ids** must match `StoryData` (`recover_camcorders`, `fuse_box`, `escape_patio`, `mirror_symbols`, `archive_vault`, `cassette_echoes`, `exit_rift`, `sync_frequencies`). Tape 01 patio window: `Opening` with `StoryKey = "PatioWindow"`.
6. Place hand-authored world `Sound`s in `SoundService.World` (the client also auto-routes orphans) so Cover-Your-Eyes muffles them.
