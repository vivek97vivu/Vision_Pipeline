# Vision platform: how the code works, module by module

As of 23 Nov 2026 (first written 16 Nov, Day 16). Each box in the overview has a **module number**; each module has its own diagram below, with its loops and decisions laid out and the file it lives in. To improve something, pick a module number.

## 0. The whole system

```mermaid
flowchart LR
  CAM["Cameras<br/>RTSP"] --> PIPE
  subgraph NODE["Edge jetson: the node (container)"]
    direction TB
    BOOT["1 Start-up<br/>and settings"] --> PIPE["2 Video pipeline<br/>DeepStream"]
    PIPE --> PROBE["3 Probe<br/>frames to the rules"]
    PROBE --> WORK["5 Plugin workers<br/>one process per use case<br/>6-13 the use cases"]
    WORK --> LOOP["4 Main loop<br/>drain, report"]
    LOOP --> OUT["15 Outbox, uploader,<br/>snapshots"]
    WORK <--> VLMC["14 VLM client<br/>and VLM watch"]
    WATCH["16 Camera watchdog, slow cameras,<br/>health reporter"] --> OUT
    RET["17 Node retention"] --> OUT
  end
  VLMC <--> VLM["VLM jetsons<br/>main + backup"]
  OUT -->|"events, then photos"| API
  WATCH -->|"health every 30 s"| API
  BOOT <-->|"settings every 60 s"| API
  subgraph HUB["Hub jetson"]
    direction TB
    API["18 Hub API"] --> DB[("Postgres")]
    DB --> PUB["19 Kafka publisher"]
    DB --> MON["20 Node monitor<br/>and failover"]
    DB --> HRET["21 Hub clean-up<br/>and disk alert"]
    DB --> HPUB["22 vision.health<br/>publisher"]
    API --> CLOSE["23 Closing incidents<br/>whose end can't come"]
    CLOSE --> DB
  end
  PUB --> K1[["Kafka<br/>safety.alerts"]]
  HPUB --> K2[["Kafka<br/>vision.health"]]
  K1 --> CN["CampNeuron UI"]
  K2 --> CN
  CN -.->|"rules (planned)"| API
```

| # | Module | Files |
| --- | --- | --- |
| 1 | Start-up and settings | `vp/main.py`, `vp/remote_config.py`, `vp/settings.py`, `vp/rules.py` |
| 2 | Video pipeline | `vp/pipeline.py`, `vp/pipeline_config.py`, `config/*.txt` |
| 3 | Probe | `vp/main.py` (`probe`, `pose_of`), `vp/router.py`, `vp/pixels.py`, `vp/pose.py` |
| 4 | Main loop | `vp/main.py` (`drain`, `report`, `on_message`), `vp/supervisor.py` |
| 5 | Plugin worker | `vp/worker.py`, `vp/schedule.py`, `vp/plugin.py` |
| 6-13 | Use cases | `vp/plugins/*.py` (shared `iou` and `Handover` in `vp/plugin.py`) |
| 14 | VLM client and watch | `vp/vlm.py`, `vp/vlm_watch.py` |
| 15 | Delivery | `vp/outbox.py`, `vp/uploader.py`, `vp/snapshots.py` |
| 16 | Watchdog, slow cameras and health | `vp/watchdog.py`, `vp/health.py` |
| 17 | Node retention | `vp/retention.py` |
| 18 | Hub API | `hub/app/main.py` |
| 19-22 | Hub background jobs | `hub/app/background.py`, `hub/app/failover.py`, `hub/app/alert_format.py` |
| 23 | Closing incidents | `hub/app/background.py` (`close_open`, `close_incident`), `hub/app/main.py`, `hub/app/close_backlog.py` |

---

## Node (edge jetson)

### 1. Start-up and settings

Where the node's settings come from, how they are checked, and how a change at the hub restarts it.

The thorough check (`settings.py`, `check`) lists every problem in plain words: unknown use case, a zone outside the frame, a bad schedule or timezone, a VLM use case without a VLM url, duplicate `gie_id`, a model's cameras not on this node, settings files missing. A single `zone` (motion, housekeeping, fire) must be a box `[x1, y1, x2, y2]`, because the probe crops a rectangle; polygons go in `zones` (PPE, height, spill). CampNeuron rules (`rules.py`): only one active rule per use case (per item for PPE) on one camera, because a plugin takes one setting; a second one is refused with both names (before, the last silently replaced the first).

```mermaid
flowchart TD
  A["start: vp.main config/bootstrap.yaml"] --> B{"bootstrap has<br/>a config_url?"}
  B -- no --> L["use the local settings file"]
  B -- yes --> F{"fetch settings<br/>from the hub"}
  F -- ok --> V{"thorough check<br/>passed?"}
  V -- yes --> S["save local copy<br/>data/config_cache.yaml"]
  V -- no --> REJ["settings_rejected (warning),<br/>with the reasons"]
  REJ --> C
  F -- failed --> C{"local copy<br/>exists?"}
  C -- yes --> LC["use the local copy"]
  C -- no --> BC{"cameras in<br/>bootstrap?"}
  BC -- yes --> LB["use bootstrap"]
  BC -- no --> X["stop: no settings"]
  S --> TR
  LC --> TR{"these settings already started<br/>3 times without running 5 min,<br/>and a last known good exists?"}
  TR -- yes --> RB["use last known good<br/>data/config_good.yaml;<br/>settings_rolled_back (warning);<br/>that version ignored at the hub"]
  TR -- no --> R
  RB --> R
  LB --> R
  L --> R["expand CampNeuron rules<br/>into per-camera use cases"]
  R --> P["build the pipeline (2)"]
  P --> W["start one worker per use case (5)"]
  W --> T["start threads: uploader, snapshots,<br/>retention, VLM watch, health"]
  T --> RUN["main loop (4)"]
  T --> G["after 5 min running: these settings<br/>become last known good"]
  T --> SW{"every 60 s: settings at<br/>the hub changed?"}
  SW -- no --> SW
  SW -- "yes, check fails" --> SR["settings_rejected once<br/>per version; keep running"]
  SR --> SW
  SW -- "yes, valid" --> Q["quit, exit code 3"]
  Q --> RS["Docker or systemd<br/>starts the node again"]
  RS --> A
```

### 2. Video pipeline

The chain of DeepStream elements, in order. A queue sits after each heavy stage, so the next batch can start while a model is busy. Each queue holds at most 4 batches and drops the oldest when full, so video stays current under overload; every drop is counted (`pipeline_overruns` in the health report).

Before the pipeline starts, the node checks that every engine file exists. A missing one raises `engine_missing` (warning): DeepStream would quietly rebuild it (~25 min, at every start).

```mermaid
flowchart LR
  S1["nvurisrcbin per camera<br/>passes every Nth frame (source fps /<br/>analysis fps), reconnect every 10 s"] --> MUX["nvstreammux<br/>batch = number of cams"]
  MUX --> PG["YOLO26s, gie 1<br/>people + vehicles<br/>every frame, all cams"]
  PG --> TR["NvSORT tracker<br/>stable track IDs"]
  TR --> PPE["preprocess + PPE RF-DETR, gie 3<br/>PPE cams only, stretched 560x560"]
  PPE --> POSE["RTMPose, gie 4<br/>person crops (enlarged, then restored)<br/>pose cams only"]
  POSE --> SP["preprocess + spill YOLO26n, gie 5<br/>spill cams only, every 5th frame<br/>640x640"]
  SP --> CONV["convert to RGBA"]
  CONV --> PROBE["probe (3)"]
  PROBE --> SINK["fakesink"]
```

A model listed for some cameras only gets an `nvdspreprocess` in front of it, which prepares its input for those cameras alone. The preprocess letterboxes or stretches as the model's own settings file says (`maintain-aspect-ratio`): spill (YOLO26n) letterboxed, PPE (RF-DETR) stretched, as each was trained. A model can run every few frames (`interval`; spill: `interval: 4`).

### 3. Probe: frames to the rules

Runs on every batch, inside DeepStream's thread, so it must stay fast. It never raises into DeepStream: an error is caught and counted (`probe_errors`), and the frame is always unmapped, whatever fails.

```mermaid
flowchart TD
  B["each batch"] --> F["each frame in the batch"]
  F --> WS["watchdog: this camera was seen"]
  WS --> SR["take this camera's snapshot requests<br/>(older than 5 s: expired, counted)"]
  SR --> RT{"camera has use cases,<br/>or a snapshot is waiting?"}
  RT -- no --> NX["next frame"]
  RT -- yes --> O["collect objects: track id, class,<br/>confidence, box as fractions,<br/>source model, pose joints"]
  O --> PL["router: for each use case on this camera,<br/>are its pixels due now? (its sample rate)"]
  PL --> MAP{"anyone needs pixels<br/>now?"}
  MAP -- yes --> M["map the frame once"]
  MAP -- no --> U
  M --> U["for each use case"]
  U --> PX{"its pixels due?"}
  PX -- yes --> C["crop its zone<br/>colour or gray"]
  PX -- no --> QF
  C --> QF{"that worker's queue<br/>full (200 frames)?"}
  QF -- no --> PUT["put the frame on its queue"]
  QF -- yes --> DROP["count a dropped frame<br/>(per use case)"]
  PUT --> SN{"a snapshot is waiting<br/>for this camera?"}
  DROP --> SN
  SN -- yes --> SNAP["copy the pixels,<br/>hand to snapshots (15)"]
  SN -- no --> UN
  SNAP --> UN["unmap the frame (always)"]
  UN --> NX
```

Pose: before RTMPose a small probe enlarges each person's box to the crop RTMPose expects (people on cameras without pose are hidden from it); after RTMPose another puts the real box back. Crops nobody reads are pruned after 50 frames.

### 4. Main loop

Three timers and a message watch on one loop. An error in a timer is caught and counted (`loop_errors`), so a timer is never lost.

```mermaid
flowchart TD
  L["GLib main loop"] --> D["every 0.5 s: drain"]
  L --> R["every 10 s: report"]
  L --> BUS["pipeline messages"]
  L --> SIG["SIGINT / SIGTERM"]
  D --> SP["expire old snapshot requests"]
  SP --> WC["watchdog check:<br/>camera offline / online (16)"]
  WC --> WK{"each worker<br/>process alive?"}
  WK -- no --> RST["restart it with fresh queues:<br/>at once, then after 5, 10, 20, 40, 60 s"]
  WK -- yes --> EV["take up to 500 of its events"]
  EV --> ST{"counts (VLM or<br/>plugin stats)?"}
  ST -- yes --> KEEP2["keep for the health report<br/>(never an alert)"]
  ST -- no --> OB["outbox.add (15)"]
  OB --> SV{"warning or critical,<br/>not an error?"}
  SV -- yes --> REQ["ask the probe for a<br/>snapshot of that camera"]
  R --> FPS["fps per camera,<br/>workers alive"]
  FPS --> SLOW["slow cameras check (16)"]
  SLOW --> MEM{"memory over<br/>max_memory_gb (pilot 8 GB)?"}
  MEM -- yes --> Q3["quit, exit code 3<br/>(clean restart)"]
  MEM -- no --> LOG["print the status line"]
  BUS --> E{"error from one<br/>camera source?"}
  E -- yes --> KEEP["log it, keep running"]
  E -- no --> QUIT["pipeline error or end:<br/>quit, exit code 1<br/>(Docker restarts it)"]
  SIG --> STOP["quit, stop workers cleanly"]
```

### 5. Plugin worker

One process per use case, handling every camera that has it. Failures stay with their camera.

```mermaid
flowchart TD
  START["start: a plugin per camera"] --> BAD{"a camera's settings<br/>fail?"}
  BAD -- yes --> BE["plugin_error (warning) once;<br/>that camera is skipped,<br/>the others work"]
  BAD -- no --> G
  BE --> G
  G["take a frame from the queue"] --> N{"None?"}
  N -- yes --> END["stop"]
  N -- no --> S{"camera's schedule<br/>active now?"}
  S -- "changed" --> NOTE["schedule_paused or _resumed<br/>(paused: plugin state cleared)"]
  NOTE --> S2{"active?"}
  S -- "no change" --> S2
  S2 -- no --> G
  S2 -- yes --> P["plugin.on_frame(frame)"]
  P --> OK{"exception?"}
  OK -- yes --> PE["plugin_error (warning),<br/>at most once a minute per camera,<br/>with how many since"]
  PE --> TEN{"10 errors<br/>in a row?"}
  TEN -- yes --> RS["fresh plugin for that camera,<br/>plugin_reset"]
  TEN -- no --> G
  RS --> G
  OK -- no --> REC{"errors not yet<br/>reported?"}
  REC -- yes --> PR["plugin_recovered (info)"]
  REC -- no --> SEV
  PR --> SEV{"the rule sets<br/>a severity?"}
  SEV -- yes --> OV["replace warning / critical<br/>with the rule's"]
  SEV -- no --> PUT["events to the main process"]
  OV --> PUT
  PUT --> G
  G -.-> STATS["every 60 s: VLM counts and the<br/>plugin's own counts, for the health report"]
```

`schedule_paused` and `plugin_reset` tell the hub that what this camera's use case had open can never end; the hub closes it (23).

### 6-13. Use cases

Each plugin is a small state machine per camera. Times come from frame timestamps, never frame counts. Every start has an end.

**Tracker ID handover** (`Handover` in `vp/plugin.py`; PPE, man-down, height). The tracker's IDs are guesses: a person hidden for a moment can come back with a new ID. A new ID whose box overlaps (0.3+) where a person was lost a moment ago takes over that person's timers and open incident, so no second alert. "A moment" is `handover_s`: PPE and height 3 s, man-down 10 s. A man-down person already alarmed keeps the window up to `lost_s` (60 s): a fallen person doesn't move, so hidden 30 s behind a vehicle they are still one alarm, not two. A new ID means not known yet, or first seen under 1 s ago and has raised nothing. Someone still in view is never taken over. Handovers are counted in the health report.

**Counts** (`stats()`): motion, housekeeping, spill, PPE, man-down and height send their own counts once a minute to the health report, so a quiet camera shows it is still being looked at.

#### 6. Motion (`motion.py`)

```mermaid
stateDiagram-v2
  [*] --> Warmup
  Warmup --> Quiet: 10 frames learn the background
  Quiet --> Moving: changed area at least 0.2% of zone, motion_start (warning)
  Moving --> Moving: still moving, background adapts 2% per frame
  Moving --> Quiet: nothing moved for 10 s, motion_end
  note right of Quiet
    over 60% of the zone changed at once
    (lights) = relearn, not motion.
    "cooldown" mode instead: motion
    every 5 s while moving.
    Counts: frames, relearns,
    frames with motion, episode open.
  end note
```

#### 7. Crowd (`crowd.py`)

```mermaid
stateDiagram-v2
  [*] --> Watching
  Watching --> Forming: at least 4 people within a 0.234-wide group (DBSCAN on feet)
  Forming --> Forming: unseen over 1 s, confirmation starts again
  Forming --> Crowd: same group for 2 s, crowd_start (warning)
  Forming --> Watching: group gone for 10 s, nothing sent
  Crowd --> Watching: group gone for 10 s, crowd_end
  note right of Forming
    same crowd = members 50% the same,
    or the same place (box overlap 0.3+):
    trackers swap IDs most inside crowds.
    One group per crowd per frame,
    biggest first.
  end note
```

#### 8. Housekeeping: unattended object (`housekeeping.py`)

```mermaid
stateDiagram-v2
  [*] --> Learning
  Learning --> Watching: median of the first 5 s = background
  Watching --> Candidate: a still blob in the slow background, not in the fast one
  Candidate --> Watching: ghost (fewer edges than before), or a person or vehicle (seen in the last 2 s)
  Candidate --> Candidate: someone near it, alone timer starts again
  Candidate --> Unattended: alone for 20 s, unattended_object (warning)
  Unattended --> Watching: gone for 5 s, object_removed
  note right of Candidate
    at most 50 objects held;
    more are refused and counted
  end note
```

#### 9. PPE: helmet and vest (`ppe.py`)

```mermaid
flowchart TD
  F["frame"] --> P["tracked people from YOLO26s<br/>(taller than min_person_h)"]
  F --> B["PPE boxes from gie 3<br/>above min_confidence"]
  P --> HO["handover: a new ID where a person<br/>was lost under 3 s ago is that person"]
  B --> M["match each box to a person:<br/>head band 0-35%, body band 15-75%"]
  HO --> M
  M --> H["per person, per item:<br/>recent checks (wearing / not)"]
  H --> SEEN{"person on<br/>this frame?"}
  SEEN -- "no, under 2 s" --> KT["keep the timer (flicker)"]
  SEEN -- "no, over 10 s" --> GONE["forget them;<br/>open incident ends: why left"]
  SEEN -- yes --> Z{"person in the rule's zone,<br/>schedule active?"}
  Z -- no --> OUT["timer stops;<br/>open incident ends: why outside"]
  Z -- yes --> WR{"clearly wearing it?<br/>(same rule, other way round)"}
  WR -- yes --> WE["open incident ends: why wearing"]
  WR -- no --> MS
  WE --> MS{"missing? N of last M checks<br/>(stability) or 60% of checks<br/>over 5 s. No box = unknown,<br/>never missing"}
  MS -- no --> OKP["reset the timer"]
  MS -- yes --> D{"missing for duration_s<br/>(10 s)?"}
  D -- yes --> A["no_hardhat / no_vest<br/>(rule's severity)"]
  A --> CD["again only after cooldown_s<br/>(300 s), same incident"]
```

Ends are `no_hardhat_end` / `no_vest_end` (info), with why: `wearing`, `outside` or `left`. Incident names carry the time the problem began, so they stay unique across node restarts.

#### 10. Man-down (`man_down.py`)

```mermaid
flowchart TD
  F["person with pose joints<br/>(conf 0.45+, box's longer side 80+ px,<br/>9+ joints)"] --> SC["score: body angle 78+ deg,<br/>wide box 1.3+, head low 0.65+,<br/>lower body graded, symmetry"]
  SC --> EMA["smooth the score (EMA 0.2)"]
  EMA --> T{"smoothed score"}
  T -- "0.72 or more" --> DOWN["fallen"]
  T -- "0.50 to 0.72" --> CR["crouching: not an alert"]
  T -- "below 0.50" --> UP["standing"]
  DOWN --> DW{"down for 6 s?"}
  DW -- yes --> AL["man_down (critical)<br/>then cooldown 30 s"]
  UP --> REC{"after an alert: up for 3 s?"}
  REC -- yes --> E["man_down_end, why recovered"]
  AL --> LOST{"not seen at all<br/>for 60 s?"}
  LOST -- yes --> EL["man_down_end, why lost;<br/>person forgotten"]
```

The size guard uses the box's longer side, as someone lying down is wide, not tall. A new ID where a person was lost under 10 s ago is that person (someone kneeling by a fallen worker can hide them): no second alarm.

#### 11. Worker at height (`worker_at_height.py`)

```mermaid
stateDiagram-v2
  [*] --> InZone: feet inside a height zone (incident opens)
  InZone --> Entered: in the zone 5 s and nothing high yet, at_height_entered (Low)
  InZone --> Asking: crop sent to the VLM (harness, helmet, vest)
  Entered --> Asking
  Asking --> Asking: unreadable answer or error, ask again after 1 s
  Asking --> Compliant: all three worn
  Asking --> Violation: any item missing, at_height_violation (High)
  Asking --> NearEdge: missing and near an edge, at_height_critical (High)
  Asking --> Unverified: no answer in 10 s (3 s near an edge), at_height_unverified (High)
  InZone --> Unverified: under 48 px tall, never asked; after 10 s (3 s near an edge) at_height_unverified (High, why too_small)
  Compliant --> Asking: re-check every 300 s
  Compliant --> Left: out of the zone 3 s, at_height_end (closes)
  Violation --> LeftOpen: out of the zone 3 s, at_height_left (record only)
  NearEdge --> LeftOpen
  Unverified --> LeftOpen
  LeftOpen --> [*]: stays open for an operator (closed by review, 23)
  Left --> [*]
```

Crops come at full resolution, 2 per second, and only from the picture of the same frame as the boxes. When slots are short, the most urgent person is asked first (near an edge, then the longest wait). A new ID where a person at height was lost under 3 s ago carries their incident on. A camera with no height zone is a settings error. Keep the CampNeuron rule's severity blank, or it flattens these levels.

#### 12. Fire and smoke (`fire_smoke.py`)

```mermaid
stateDiagram-v2
  [*] --> Collecting
  Collecting --> Asking: 4 colour frames, 1 s apart
  Collecting --> Collecting: gap over 3 s between frames, batch starts again
  Asking --> Collecting: VLM answers fire or smoke, positives +1
  Asking --> Collecting: VLM answers no, negatives +1
  Asking --> Collecting: unreadable answer, counted, counts neither way
  Asking --> Collecting: VLM failed, vlm_error (info, at most once a minute), counts neither way
  Collecting --> Fire: 5 positive answers in a row, fire_smoke_start (critical)
  Fire --> Collecting: 10 negative answers in a row, fire_smoke_end
```

Answers are read strictly: only true/false (or yes/no) count; `"false"` is never fire. VLM busy: the newest 4 frames are kept and asked later.

#### 13. Spill (`spill.py`)

The spill model runs only on the cameras with a spill rule (pilot: cam05, cam06).

```mermaid
flowchart TD
  F["frame (spill model ran on<br/>every 5th frame)"] --> S["spill boxes from gie 5, class 1"]
  S --> C1{"confidence 0.45+?"}
  C1 -- no --> X["drop (counted)"]
  C1 -- yes --> C2{"area 500+ px<br/>(on 1280x720)?"}
  C2 -- no --> X
  C2 -- yes --> C3{"40%+ covered by a person<br/>(seen in the last 1 s)?"}
  C3 -- yes --> X
  C3 -- no --> C4{"centre in a zone<br/>(none = whole frame)?"}
  C4 -- no --> X
  C4 -- yes --> M["match to a spill track<br/>(box overlap 0.3+), or new<br/>(at most 50 held)"]
  M --> GAP{"not alerted, last seen<br/>over 3 s ago?"}
  GAP -- yes --> RS["confirmation starts again<br/>(scattered blips are not a spill)"]
  GAP -- no --> CF
  RS --> CF{"seen in 3+ checks<br/>over 2+ s, not alerted?"}
  CF -- yes --> A["spill_detected<br/>(rule's severity)"]
  M --> G{"any track unseen<br/>for 30 s?"}
  G -- "yes, was alerted" --> E["spill_end"]
  G -- "yes, never alerted" --> SIL["forget it silently"]
```

### 14. VLM client and VLM watch

One client per use case in each worker, shared by all its cameras. Its slots are the sum of each camera's: fire 1 per camera, height 2 per camera.

```mermaid
flowchart TD
  ASK["plugin: ask(images, question)"] --> SLOT{"a slot free?"}
  SLOT -- no --> BUSY["returns None at once (counted busy);<br/>the plugin asks again later,<br/>with a fresh picture"]
  SLOT -- yes --> FUT["returns a Future at once<br/>(never blocks the video)"]
  FUT --> ORD{"main VLM failed<br/>in the last 60 s?"}
  ORD -- no --> T1["try main, then backup"]
  ORD -- yes --> T2["try backup, then main"]
  T1 --> RES{"a server answered<br/>within 8 s?"}
  T2 --> RES
  RES -- yes --> OK["answer + which server<br/>(first JSON object in the reply)"]
  RES -- no --> ERR["error: plugin decides<br/>(unknown, never 'no fire')"]
  W["VLM watch, per server:<br/>GET /v1/models every 30 s"] --> WF{"2 failed checks<br/>in a row?"}
  WF -- yes --> DN["vlm_down (warning),<br/>names the server"]
  DN --> WB{"answers again?"}
  WB -- yes --> UP["vlm_up (closes it)"]
```

Counts for the health report, per use case: asked, answered, by the backup, failed, busy, unreadable, average answer time.

### 15. Delivery: outbox, snapshots, uploader

Nothing is lost: every event is saved on the jetson first, then sent. Events go first; photos follow on their own, so a photo never holds alerts back.

```mermaid
flowchart TD
  EV["event from main loop (4)<br/>or watchdog / retention / VLM watch"] --> ADD["outbox.add: SQLite row,<br/>event_id + incident_id<br/>(numpy values made plain)"]
  ADD --> NS{"warning or critical?"}
  NS -- yes --> SNQ["snapshot request: the probe<br/>copies the next frame (3)"]
  SNQ --> SW["snapshot thread (queue 32, full = dropped):<br/>draw boxes, zone, people; save JPEG<br/>(write checked)"]
  SW --> ATT["attach photo to the event"]
  UP["uploader thread"] --> PEND["pending: unsent events that have<br/>their photo, need none, or waited 10 s.<br/>Critical first, then warning.<br/>An event waits while an earlier one<br/>of its incident is unsent"]
  ADD -.-> PEND
  ATT -.-> PEND
  PEND --> POST["POST up to 50 events to the hub"]
  POST --> R{"hub answered?"}
  R -- yes --> MARK["accepted: mark sent"]
  R -- yes --> REJ["in the hub's rejected list:<br/>send again; after 3 rejections<br/>given up (events_refused)"]
  R -- no --> BACK["wait 1, 2, 4 ... 10 s,<br/>try again (nothing deleted)"]
  MARK --> PH["then up to 20 photos of events<br/>the hub has: POST each"]
  REJ --> PH
  PH --> PR{"hub refused (4xx)<br/>or file gone?"}
  PR -- yes --> GU["photo given up (photos_refused)"]
  PR -- no --> PS["photo marked uploaded"]
  GU --> FULL
  PS --> FULL{"a full batch?"}
  FULL -- yes --> PEND
  FULL -- no --> SLEEP["wait 1 s"]
  SLEEP --> PEND
  BACK --> PEND
```

Events of one incident leave in order, so an end never overtakes a start still waiting for its photo. The hub ignores an event_id it already has, so a retry never makes a duplicate.

### 16. Camera watchdog, slow cameras and health reporter

```mermaid
flowchart LR
  subgraph WD["Camera watchdog (every 0.5 s, from drain)"]
    SEEN["probe: camera seen"] --> CHK{"silent over 15 s?<br/>(60 s just after start-up)"}
    CHK -- yes --> OFF["camera_offline (warning)"]
    OFF --> BACKC{"frames again, steady<br/>for 10 s?"}
    BACKC -- yes --> ON["camera_online (closes it)"]
  end
  subgraph SC["Slow cameras (every 10 s, from report)"]
    FPS["fps per camera"] --> MED{"median over 2 min under<br/>90% of its analysis fps?"}
    MED -- yes --> SL["camera_slow (warning)"]
    SL --> BK{"median over 1 min<br/>back to speed?"}
    BK -- yes --> SE["camera_slow_end (closes it)"]
  end
  subgraph HR["Health reporter (every 30 s)"]
    COL["collect: fps per camera, cams offline, cams slow,<br/>workers alive and restarts, dropped frames, overruns,<br/>alerts waiting, events and photos refused, VLM and plugin counts,<br/>memory, GPU, temperatures, disk, settings version, uptime"] --> SEND["POST to the hub"]
  end
```

A blip while offline stays in the same offline incident. Slow cameras: the history starts again after each change, so it can't flap; offline cameras are left to the watchdog. Health: each value is read on its own; one that fails is only named in `health_errors`, so the report is always sent (a missing report means "jetson down" at the hub).

### 17. Node retention (every 5 min)

```mermaid
flowchart TD
  T["every 5 min"] --> A["delete delivered snapshots<br/>older than 24 h"]
  A --> B{"snapshots over 2 GB?"}
  B -- yes --> C["delete oldest delivered ones<br/>until under the cap"]
  C --> D{"still over: only<br/>undelivered left?"}
  D -- yes --> SF["storage_full (warning),<br/>storage_ok when it clears"]
  B -- no --> E
  D -- no --> E["delete sent events<br/>older than 2 days"]
  SF --> E
  E --> F{"free disk under 2 GB?<br/>(2.5 GB once open)"}
  F -- yes --> DL["disk_low (warning) once,<br/>disk_ok when back over 2.5 GB"]
  NEVER["never deleted:<br/>anything not yet delivered<br/>(event and its photo)"]
```

---

## Hub

Every setting the hub code reads is passed by `hub/compose.yaml`, with the same defaults as the code; `tests/test_hub_compose.py` fails on any that is missing. Pilot values in `hub/.env`: `NODE_DOWN_AFTER_S=90`, `EVIDENCE_MAX_GB=3`, `EVENTS_KEEP_DAYS=30`, `SITE_TZ=Asia/Dubai`.

### 18. Hub API (`hub/app/main.py`)

Handlers that use the database are plain functions, run on worker threads, so a slow database or a full connection pool never freezes the hub (the body is read by a small async helper first).

```mermaid
flowchart LR
  N["nodes"] -->|"POST /api/v1/events"| EV["insert each event,<br/>duplicates ignored (event_id),<br/>a bad one rejected alone<br/>(returned in rejected, with why)"]
  N -->|"POST /api/v1/evidence/id"| PH["save the photo,<br/>has_evidence = true"]
  N -->|"POST /api/v1/nodes/id/health"| HL["store the report, last_seen;<br/>was down: node_up;<br/>uptime went down: restart (23)"]
  N -->|"GET /api/v1/nodes/id/config"| CF["its settings file<br/>+ cameras of down partners (20)"]
  UI["people, UI"] -->|"GET /api/v1/evidence/id"| PH2["the photo"]
  UI -->|"GET /api/v1/nodes, /incidents,<br/>/incidents/id"| LS["lists, one incident's events"]
  UI -->|"POST /api/v1/incidents/id/close"| CL["closed after review (23)"]
  UI -->|"GET /"| DASH["open incidents page,<br/>Close button"]
  UI -->|"GET /health"| H["hub and database ok?"]
  EV --> DB[("Postgres")]
  PH --> DB
  HL --> DB
```

An event that says its photo is coming (`snapshot_ref`) is stored with `photo_expected`, so the publisher waits for it (19). A `schedule_paused` or `plugin_reset` event closes what that camera's use case had open (23).

### 19. Kafka publisher (safety.alerts)

```mermaid
flowchart TD
  T["loop"] --> I["mark info events as done<br/>(except end events): never sent"]
  I --> Q["up to 200 unsent events,<br/>oldest received first"]
  Q --> PW{"an earlier event of this incident<br/>(or this one) waits for its photo,<br/>for under PHOTO_WAIT_S (3 s)?"}
  PW -- yes --> HOLD["wait: next round"]
  PW -- no --> P["produce to safety.alerts,<br/>key = incident_id (order per incident),<br/>time in site time"]
  P --> K{"Kafka confirmed<br/>(acks=all)?"}
  K -- yes --> M["mark published"]
  K -- no --> W["keep for the next round<br/>(Kafka down: they wait)"]
  M --> T
  W --> T
  HOLD --> T
```

Photos come ~15 ms after their alert, so the wait is short; a photo that never comes lets the alert go without one after 3 s. End events: `*_end`, `object_removed`, `camera_online`, `camera_slow_end`, `node_up`, `vlm_up`, `disk_ok`, `storage_ok`, `incident_closed` (the list `ENDS` in `background.py`).

### 20. Node monitor and failover

```mermaid
flowchart TD
  T["every 15 s"] --> L{"a node silent for<br/>NODE_DOWN_AFTER_S<br/>(120 s; pilot 90 s)?"}
  L -- yes --> D["node_down (critical)"]
  D --> PL["failover plan: its partner from<br/>configs/failover.yaml"]
  PL --> FO["failover event: covered cams;<br/>warning if some not covered"]
  L -- no --> T
  REQ["spare asks for its settings"] --> SF{"a partner of this<br/>node is down?"}
  SF -- no --> OWN["its own settings"]
  SF -- yes --> MG["own settings + partner's cams,<br/>most serious first, up to 16;<br/>127.0.0.1 = partner's address"]
  MG --> RS["spare sees a change,<br/>restarts with more cams"]
  BACK["down node reports again"] --> UP["node_up; spare's settings<br/>drop the cams; it restarts"]
```

### 21. Hub clean-up and disk alert (every 10 min)

```mermaid
flowchart TD
  T["every 10 min"] --> DK{"hub disk under 2 GB?<br/>(state kept in the database)"}
  DK -- "yes, not open" --> DL["disk_low, Hub health"]
  DK -- "back over 2.5 GB, open" --> OK["disk_ok"]
  DK --> A["delete photos of sent alerts<br/>older than 30 days"]
  A --> B{"photos over the cap<br/>(20 GB, pilot 3 GB)?"}
  B -- yes --> C["delete oldest sent photos,<br/>stop at the cap.<br/>Never last hour, never unsent"]
  B -- no --> E
  C --> E["delete sent events without<br/>photos, older than 90 days<br/>(pilot 30)"]
```

### 22. vision.health publisher (every 60 s)

```mermaid
flowchart LR
  T["every 60 s"] --> R["each node's latest report<br/>(from the nodes table)"]
  R --> M["message: node, site, time turned into<br/>site time, status up/down, report fields"]
  M --> K["produce to vision.health,<br/>key = node (latest only)"]
```

The report's time is the jetson's own clock; the hub turns it into site time (`SITE_TZ`), like the alerts. A missing or odd time is passed on as it is.

### 23. Closing incidents whose end can't come (`background.py`)

Every start needs an end. When the normal end can no longer come, the hub closes the incident with `incident_closed` (info), an end like any other, sent to Kafka. "Open" means warning or critical, with no end yet.

```mermaid
flowchart TD
  NR["health report: uptime went down<br/>(the node restarted)"] --> C1["close that node's open incidents<br/>whose last event is before its start,<br/>its own warnings too (vlm_down, disk_low,<br/>settings_*, engine_missing). why: node_restart"]
  SP["schedule_paused / plugin_reset<br/>arrives"] --> C2["close open incidents of that<br/>node, camera and use case.<br/>why: schedule_paused / plugin_reset"]
  OP["operator: POST /api/v1/incidents/id/close<br/>or the dashboard's Close button<br/>(by, note)"] --> C3["close that incident.<br/>why: reviewed"]
  BL["close_backlog.py (one-off):<br/>quiet for 1 h or more"] --> C4["close quietly, not sent to Kafka.<br/>why: cleanup"]
  C1 --> IC["incident_closed (info)"]
  C2 --> IC
  C3 --> IC
  IC --> K["Kafka (19)"]
  NEVER["never closed this way: the hub's own<br/>(camera hub, node_down, failover):<br/>they have their own ends"]
```

The reason (`why`, and `by` / `note` when reviewed) is stored in the event's details; it is not in the Kafka message yet.

---

## Tests

`tools/run_tests.sh` runs every node test (`tests/test_*.py`, no GPU or cameras needed); `tools/run_tests.sh --hub` adds the hub tests in the hub container, on the scratch database `vision_test`, never the live one. One line per file, full output in a log folder, exit 1 on any failure. A test file without `__main__` fails instead of silently running nothing.
