# GAME.md — The Hob Design & Roadmap

## Core Aesthetic & Mechanics
- **1998 Hi-8 VHS Camcorder HUD:** `● REC` blinker, live 1998 timestamp, battery-draining Night-Shot green/monochrome toggle (`[F]`), and directional static interference meter.
- **Cover Your Eyes (`[C]`):** Blocks screen vision with muffled 3D directional audio so Hob cannot lock onto the player; uncovering early triggers a psychological lunge.
- **Real-Time Closet & Window Interactions:**
  - **Hob (`assets/blend/hob.blend` — ~6.4 studs):** Gaunt, pale featureless oval head with sunken shadow eye sockets and carved crescent smile; long spindly fingers. Real-time `Hob_ClosetFold` entry with periodic faint wood/louver rattles, `Hob_WindowTap`, stationary shadow duplicates in dark doorways, voice mimicry lures, and **Empty Closet Jumpscares** (snatching a victim inside, vanishing, and lunging from behind when rescuers turn around).
  - **Tuck (`assets/blend/tuck.blend` — ~7.2 studs hunched):** Broad dark-hooded brute with matted black hair, wide dark-ringed eyes, and a **3-segment extendable neck (`Neck_Lower`, `Neck_Mid`, `Neck_Upper`) + wide-hinged `Jaw_Bone`**. Pounds on doors/windows (`Tuck_DoorPound`) and performs `Tuck_NeckHeadClamp` (extending neck forward, unhinging jaw around an Adult's head/shoulders, and dragging them backward into darkness with a 3.5s Mag-Lite rescue window for teammates).

## Two Distinct Game Modes
1. **Story Mode — *The Bramwell Archive* (Solo or 1–4 Player Co-Op Investigators, All Adults):**
   - **Tape 01: *The Sealed Mercer House (1998)*** — Recover 3 Hi-8 camcorders, manage fuse-box circuits, survive the Empty Closet jumpscare, and escape Tuck's patio window breach.
   - **Tape 02: *The Bramwell Clinic (1984)*** — Solve two-way mirror reflection symbol puzzles, resist Hob's walkie-talkie teammate mimicry, and unlock Dr. Bramwell's archive vault.
   - **Tape 03: *The Land of Nothingness (The Void Rift)*** — Navigate an endless pitch-black acoustic void using VHS static meters and cassette audio echoes while evading Tuck by sound.
   - **Tape 04: *Bramwell Estate & The True Name Ritual*** — Sync 4 reel-to-reel intercom frequencies across the estate before Tuck breaches the storm doors.
   - **Endings & Collectibles:** 6 hidden Dr. Bramwell Patient Cassette Tapes + **3 Endings** (*6:00 AM Dawn*, *Claimed by the Archive*, and *The True Name Frequency* secret lore ending).

2. **PvP Mode — *"Who's Your Daddy?!"* (Asymmetrical Teams: Kids vs. Adults):**
   - **Team Kids:** Unlock windows/deadbolts, crawl under beds/chutes, accept Hob's window/closet taps, and lure Adults into inspecting rattling closets.
   - **Team Adults:** Childproof doors/windows, pick up and carry Kids (`[F]`) to lit safe rooms, sweep closets with flashlights to dissolve Hob's duplicates, use Cover Your Eyes (`[C]`), and survive Tuck until **6:00 AM**.

## Development Phases (For Claude Code)
- **Phase 1 (Core Luau Systems — Can Build on GitHub/Web):** Rojo project structure (`default.project.json`), VHS Camcorder HUD (`CamcorderController`), `CoverYourEyes` state & audio muffling, `AmbushCloset` real-time entry/rattle/empty-closet state machine, `HobAI` & `TuckAI` state machines, Story Tape progression manager, and PvP Kids vs. Adults round loop.
- **Phase 2 (PC Blender & Studio):** Custom sculpted `hob.blend` and `tuck.blend` with Motor6D rigs + Eclipse clips, plus the 4 Story locations and 2-story PvP suburban house.
