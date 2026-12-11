# Containerising the vision platform: corrections (23 Nov 2026)

Slide numbers are the ones printed on the slides (the PDF has no slide 3, so PDF page 3 is slide 4).
Sources: HANDOFF.md and ROADMAP.txt (23 Nov), docs/kafka_contract_changes.md, git log since 10 Nov, docker/compose.node.yaml, hub/compose.yaml.

## Slide 2: What we are building

Now says: "60+ Safety cameras" · "2–6 Edge Jetsons" · "1 Hub Jetson: Stores the alerts and runs the dashboard operators use"

Change to:
- **~100** Safety cameras: fixed cameras across the camp, streaming live video
- **~7** Edge Jetsons: ~16 cameras each, they watch the video and spot unsafe events
- **2–4** VLM Jetsons: answer image questions for all edge Jetsons (fire and smoke, worker at height)
- **1** Hub Jetson (+ a spare): stores the alerts and sends them to CampNeuron over Kafka

Reason: target is now ~100 cameras; estimate for that is ~7 edge, 2–4 VLM Jetsons, hub on its own Jetson, a spare (HANDOFF, measured capacity).

## Slide 4: Five containers

Now says: "On every edge Jetson: vision-pipeline, vlm-service" · "On the hub Jetson: api-dashboard, postgres, inspection-batch"

Change to:
- **On every edge Jetson:** `vision-pipeline`: watches the cameras, runs all the models and safety rules, saves alerts. Runs as a container on the pilot today
- **On the VLM Jetsons:** `vlm-service`: answers questions about images, like "is there smoke?". Shared by all edge Jetsons
- **On the hub Jetson:** `api-dashboard`: receives alerts, sends them to Kafka; camera settings and zones · `postgres`: stores alerts and settings · `kafka`: for testing only; production uses CampNeuron's Kafka
- **Later:** `inspection-batch`: checks for cracks and corrosion once a week, then stops (not built yet)

Reason: VLM moved off the edge nodes onto its own Jetsons (ROADMAP M4, Day 12); hub compose is api-dashboard + postgres + a test kafka; crack/corrosion batch is still a to-do.

## Slide 5: How they connect

Now says: "vlm-service: Same node: answers image questions" · "Hub: stores alerts in postgres → Dashboard: What operators see"

Change to:
Cameras → `vision-pipeline` (edge Jetson: spots events, saves alerts) → `api-dashboard` (hub: stores alerts in postgres) → Kafka `safety.alerts` → CampNeuron (incidents, what operators see)
↕ `vlm-service`: VLM Jetsons, over the network, shared by all edge Jetsons (backup VLM address if one is down)
Settings flow back: CampNeuron → hub → edge Jetsons.

Video never leaves the edge node. Only alerts, photos, health and settings travel over the network.

Reason: VLM is no longer on the same node; alerts go to CampNeuron through Kafka; `vision.health` also goes out once a minute (HANDOFF Goal, Hub).

## Slide 7: Why one pipeline container, not separate CPU and GPU containers

Now says: "21% of the GPU for 16 cameras at 5 fps, all in one container"

Change to:
**46–63%** of the GPU for 16 cameras at 5 fps with all models running (PPE on 2 cameras), all in one container.
PPE on all 16 cameras at MAXN: 71–90%, every camera at target.

Reason: 21% was person detection only (design spec); PPE, pose and spill now run too. Today's numbers are from the stress tests, 20–23 Nov (HANDOFF, measured capacity).

## Slide 9: Why every edge node gets its own VLM

Now says: "Why every edge node gets its own VLM" · "More nodes means more VLM capacity, automatically" · "Still to prove: its memory and speed next to the pipeline on one node"

Change to:
**Why the VLM runs on its own Jetsons**
- One VLM Jetson serves many edge Jetsons: ~2–4 for 100 cameras (fire ≈ 25 checks/sec)
- If one is down, nodes retry at once on the backup VLM; one `vlm_down` alert per VLM server, not one per camera
- The edge Jetsons keep their GPU for the cameras

Measured on a dedicated VLM Jetson: 0.44 s per fire check and 6.2 checks per second at 4 at once, over the network.
Still to prove: real VLM capacity at 8/16/32 at once (the VLM Jetson is down, waiting for a restart).

Reason: decided Day 12 (ROADMAP M4: VLM on its own Jetsons, ~2–4 for 100 cams); the deck item is marked out of date in HANDOFF and ROADMAP.

## Slide 10: Why it keeps working when the hub is down

Now says: "2,354 alerts in a 10-minute test, every one saved with a photo"

Change to: keep the three bullets, add one:
- A node that goes silent raises `node_down` at the hub; a spare node takes over its cameras, most serious first (tested live)

Measured on the pilot node: **66 hours** in the container, no restarts, nothing lost. Undelivered alerts and photos are never deleted.

Reason: failover built and tested live (Day 15); 66 h container soak is the pilot-gate result (ROADMAP checklist). The 2,354 figure can stay if preferred; it is not wrong, just older.

## Slide 11: Options we ruled out

Now says: "Kubernetes now: Too much for a few nodes; Docker Compose per node is enough for now"

Change to:
Kubernetes now | Docker Compose per node runs the pilot today. Kubernetes (K3s on the 3 Jetsons) is the next round, after the production-readiness review

Reason: K3s is planned as its own round after the review (HANDOFF Goal, ROADMAP M10); not ruled out any more, only later.

## Slide 12: What is proven, and what is not yet

Now says: Not proven yet: "The containers themselves: blocked by disk space until we add an NVMe SSD" · "The VLM running next to the pipeline on one node" · "Spill and machinery models, evidence clips and the hub" · "Results on real camp footage"

Change to:

Proven on the pilot node
- Person detection and tracking on 16 cameras
- **Eight** safety rules running, each with automated tests (spill added, live on 2 cameras)
- PPE and pose models inside DeepStream, each only on its cameras
- Fire and smoke and worker at height on the real VLM, over the network
- Alerts saved with photos; dead and slow cameras flagged
- **The node container: 66 h, memory flat (+34 MB/day vs 0.5–1.6 GB/day bare); the pilot runs on it now**
- **The hub: api-dashboard + postgres + Kafka; node down and failover tested live**
- **Capacity at MAXN: PPE on all 16 cameras, all at target; alert delay p50 1.53 s / p95 2.16 s; hottest 71 C** (at 50W every camera fell to ~4.8 fps)
- **Disk capped everywhere: node photos 2 GB, outbox 2 days, hub photos 3 GB, hub events 30 days, Kafka 1 day**

Not proven yet
- Real VLM capacity (VLM Jetson down)
- Machinery model, evidence clips, crack and corrosion
- Spill on a real spill video
- Results on real camp footage
- Connection to CampNeuron's Kafka (waiting on address and access)
- Kubernetes (next round)

Reason: container tested without the SSD and now runs the pilot (ROADMAP M5, pilot gate); spill and hub built; MAXN stress test 23 Nov; disk caps in HANDOFF.

## Slide 13: Decisions for today

Now says: "Agree the five-container split" · "Agree one VLM per edge node, with the option to move it later" · "Buy an NVMe SSD for every Jetson"

Change to:
- Agree the container split: pipeline per edge Jetson, VLM on its own Jetsons, hub with postgres
- Agree 2–4 VLM Jetsons for 100 cameras, shared by all edge Jetsons
- Buy an NVMe SSD for every Jetson (pilot has ~1.3 GB free on its 57 GB eMMC)
- Fix one software version on every Jetson: JetPack 6.2.1
- Use Postgres as the hub database
- Give the hub its own Jetson
- Run edge Jetsons at MAXN (check site power and heat in the enclosure)
- Decide where the dashboard front end runs (or CampNeuron screens only)
- Kubernetes (K3s) as the next round, after the review

Reason: VLM placement changed; hub needing its own Jetson, and MAXN for edge Jetsons, are open questions in ROADMAP ("Questions for manager"); SSD still not fitted.

## Checked and fine

- Slide 1: title
- Slide 6: shared person detection, 1.3% per camera (not re-measured; nothing newer contradicts it)
- Slide 8: each safety rule as its own process, restarts by itself (0.5 s figure not re-measured)
