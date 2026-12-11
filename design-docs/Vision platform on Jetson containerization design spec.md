# Vision platform on Jetson: design guide

Oct 14, 2026 · @Abinesh

Our guide for what we build and why. Updated 23 Nov: node runs in a container on the pilot, spill live, MAXN power mode, every store capped, Kubernetes as a later round.

## What we are building

AI safety alerts for the camp. About 100 fixed cams, alerts within seconds, unattended for days, nothing lost when the network or hub drops.

- **Edge jetsons** - AGX Orin 64GB, about 16 cams each. Do all live detection.
- **VLM jetsons** - run the VLM for fire and smoke and worker at height, shared by all edge jetsons.
- **Hub** - its own jetson. Stores alerts, holds every cam's settings, sends alerts to CampNeuron through kafka.
- **CampNeuron** - safety rules, incidents and escalation. Source of truth for settings.
- **Core rule** - decode each cam once, find people once, every use case reuses that.

In scope: 9 live use cases (PPE, man-down, worker at height, red zone, crowd, housekeeping, spill, motion, fire and smoke) and 2 weekly (crack, corrosion). Out of scope for now: in-vehicle unit, sleeping / inactivity.

## How it fits together

Video never leaves the edge jetson. Only crops go to the VLM jetsons, alerts and snapshots go up to the hub, settings come down. If the hub is down, jetsons keep detecting and keep alerts locally.

&#91;embedded content: site topology · hub, N edge nodes, camera shards\]

## Inside an edge jetson

The picture below is the target. Today differs in 2 places: PPE is one model on the whole frame (target: helmet and vest classifier on person crops), and no video clips yet. It runs in a container (`docker/compose.node.yaml`) as in the target, but on the pilot without the NVMe SSD, so disk is tight.

&#91;embedded content: vision-pipeline internals · DeepStream trunk and Python stages\]

## Use cases

8 of 9 live use cases are built. Red zone waits for its model. Spill runs on 2 test cams (cam05, cam06) and still needs a spill video to test.

| Use case | Checked by | Alerts when | Built |
| --- | --- | --- | --- |
| PPE | Person + helmet and vest model | Helmet or vest missing for the rule's time (10 sec), again after cooldown; ends when worn, outside the zone or gone 10 sec | Yes |
| Worker at height | Person + VLM (harness, helmet, vest) | Low: in the zone 5 sec. High: any item missing, or no VLM answer in 10 sec (3 sec near an edge) | Yes |
| Man-down | Person + pose | Down for 6 sec | Yes |
| Fire and smoke | VLM, 4 frames per check | 5 positive checks in a row (\~22 sec) | Yes |
| Crowd | Person | Too many people together | Yes |
| Housekeeping | Person + vehicles | Object left 20 sec | Yes |
| Motion | None | Movement in a restricted zone | Yes |
| Red zone | Person + machinery model | Person too close to moving machinery | No, needs machinery model |
| Spill | Person + spill model (YOLO26n) | Spill in the zone above a min size, seen several times close together | Yes, on cam05, cam06 (needs a spill video to test) |
| Crack, corrosion | Crack and corrosion models | Weekly batch on the hub | No |

## Decisions made

| Decision | Choice | Why |
| --- | --- | --- |
| Hardware | AGX Orin 64GB for edge, VLM and hub jetsons, NVMe SSD in each in production (pilot has none), clocks locked (`jetson_clocks`, own service at boot) | Built-in 57 GB is too small: ~1.3 GB free on the pilot (23 Nov). The node image is 5.44 GB and each build leaves the old one behind until pruned |
| Power mode | MAXN on the pilot since 23 Nov. Production edge jetsons: open | At 50W, PPE on all 16 cams slowed every cam to ~4.8 fps. At MAXN all at target, hottest 71 C |
| Running the node | One container per jetson (docker compose), host network, models and data mounted from the jetson. The pilot runs it; the systemd service is off | Memory flat (+34 MB/day over 66 hrs), the bare node grew 0.5-1.6 GB a day. One image for every jetson |
| Running the hub | docker compose: api-dashboard, Postgres, Kafka (test only; production uses CampNeuron's). Compose passes every setting the code reads, checked by a test | 5 settings in `hub/.env` did nothing until 23 Nov |
| Storage | Every store capped: node photos 2 GB, node outbox 2 days, hub photos 3 GB on the pilot (20 default), hub events 30 days on the pilot (90 default), Kafka 1 day. `docker image prune -f` after every build. Undelivered data never deleted | Unattended for days on a small disk |
| Times | Hub and Kafka times in site time (`SITE_TZ`, Dubai +04:00), `vision.health` too since 23 Nov. The node container's clock is UTC, the jetson's IST | One time zone for CampNeuron. Every time carries its offset, so parse it |
| Software | JetPack 6.2.1, CUDA 12.6, TensorRT 10.3, DeepStream 7.1 | Proven on the pilot |
| Packaging | By shared model, not by use case | One person detector for every use case |
| Models | TensorRT engines in DeepStream, only on the cams that need them | Pilot GPU went from 85% to 59% |
| Rules | One Python plugin per use case, own process | A crashing rule can't stop the cams |
| Person detector | YOLO26s | \~2.7 ms GPU per frame |
| VLM | Qwen3-VL-4B (4-bit AWQ) on vLLM, on its own jetsons; a backup VLM jetson takes over if one fails | Capacity grows by adding VLM jetsons, edge GPU stays for detection |
| Harness | VLM, for worker at height. PPE cams check helmet and vest only | Harness straps need a close look |
| Worker at height levels | As the repo: low in the zone, high when any item is missing or unverified. High stays open for review | Original logic, plus vest |
| Settings | CampNeuron rules to the hub to the jetsons, local copy on each jetson | CampNeuron is the source of truth |
| Alerts | Hub sends to kafka `safety.alerts` in CampNeuron format, marked sent only after kafka confirms. An alert waits up to 3 sec for its photo | Nothing lost, a re-send is spotted by `event_id` |
| Evidence | One snapshot per alert now, clips later | Clips proven possible (smart record) |
| Alert time | Set by us per incident type, from market research and severity | See Alert time targets |
| Failover | Hub moves a failed jetson's cams to a spare | All settings live on the hub |
| Crack, corrosion | Weekly batch on the hub | They change slowly |

## Sizing for 100 cams

Rough fleet: about 7 edge jetsons, 2 to 4 VLM jetsons, the hub, and a spare edge jetson. The pilot's realistic run firms this up.

- **Edge jetsons** - 16 cams at 5 fps used 21% GPU for people only (10 fps: 53%). PPE and pose cams need more, so count each cam's use cases. Measured on the pilot (20-23 Nov): normal load all at target, GPU 46-63%. PPE model on all 16 cams at 50W: every cam fell to ~4.8 fps (they share one pipeline, so all slow together). At MAXN: all at target, GPU 71-90%, hottest 71 C indoors (a hot site has less margin).
- **VLM jetsons** - fire on every cam is one check every \~4 sec per cam, \~25 checks per sec for 100 cams. One VLM jetson did 6.2 per sec with only 4 at once, so 2 to 4. Re-measure with 8, 16 and 32 at once (`tools/vlm_bench.py`) when the VLM jetson is back.
- **Worker at height** - load follows people in height zones, not cam count, \~1.7 sec per check. Size once zones are known.
- **Network** - VLM crops are 512 px wide, \~25-30 Mbit/s for 100 cams.

If 4 VLM jetsons is too many: check less often (every 8 sec halves the load, fire alert goes to \~40 sec), or ask the VLM only when something changes in the zone.

## Alert time targets

Set by us per incident type, agreed 12 Nov. Total time = detection (the rule's wait) + delivery to the hub (measured: median 1.5 sec, p95 2.3 sec over 1,407 alerts) + kafka (\~1 sec). Today's system meets every target; near-edge is right at the limit. Stress test at MAXN (PPE on all 16 cams, 23 Nov): delivery p50 1.53 sec, p95 2.16 sec.

| Incident | Severity | Detection now | Total now | Target |
| --- | --- | --- | --- | --- |
| Fire and smoke | High | \~22 sec (5 checks) | \~25 sec | ≤ 30 sec |
| Man-down | High | 6 sec | \~9 sec | ≤ 15 sec |
| Worker at height, item missing near an edge | High | \~2 sec (VLM) | \~5 sec | ≤ 5 sec |
| Worker at height, item missing | High | \~2 sec (VLM) | \~5 sec | ≤ 10 sec |
| Worker at height, in the zone | Low | 5 sec | \~8 sec | ≤ 10 sec |
| PPE, helmet or vest | Per rule | 10 sec | \~13 sec | ≤ 15 sec |
| Housekeeping | Per rule | 20 sec | \~23 sec | ≤ 60 sec |
| Cam offline | Medium | 15 sec | \~18 sec | ≤ 30 sec |
| Jetson down | High | 120 sec | \~123 sec | ≤ 3 min |

## Pilot gate

Passed, except the realistic run (blocked: VLM jetson down, no camp footage).

| Check | Status |
| --- | --- |
| 24 hrs unattended: no restarts, fps held, nothing lost | Passed (Day 10) |
| Storage bounded under full load | Passed (Day 10), node and now hub (photo clean-up, Day 14). Every store capped (23 Nov) |
| Memory flat over 24 hrs | Passed (Day 16): container 66 hrs, no restarts, nothing lost, +34 MB/day. Bare node grows 0.5-1.6 GB a day (source unknown) |
| Cam failure | Passed (Day 1) |
| Hub outage: nothing lost, critical first | Passed (Day 6) |
| VLM outage: reported, not silent | Passed (Day 8); one alert per VLM server and backup VLM failover (Day 14) |
| Settings change, hub down at start | Passed (Day 8), container too (Day 13) |
| Reboot and power cut | Passed (Day 11), container too (Day 13) |
| Network cable out and back | Passed (Day 12), simulated on one jetson |
| Disk nearly full | Passed (Day 12); alert now closes when space is back (Day 14). Happened for real on 23 Nov (0.69 GB free): disk_low sent |
| Capacity: 16 cams at target, 0 dropped | Passed (20-23 Nov). PPE on all 16: ~4.8 fps at 50W, all at target at MAXN |
| Alert time targets | Agreed and met (Day 14), see table above |
| Realistic run: real VLM, camp footage, real cam mix | Blocked: VLM jetson, camp footage |

The test cams and both stand-in VLMs are services now (test bench only): they start at boot.

## Gaps against the target picture

What the frame journey and the container picture have that we don't yet. The biggest is the helmet classifier.

| Gap | Today | Needs |
| --- | --- | --- |
| Helmet and vest check on person crops | One PPE model on the whole frame | A trained classifier |
| Video clips | Snapshot only | Rolling 30 sec buffer (smart record, proven), NVMe SSD |
| Containers | The pilot node runs as a container (66 hr run, memory flat). Production edge jetsons: containers once they have SSDs | NVMe SSD (pilot ~1.3 GB free) |
| config-agent | Inside vision-pipeline | Split out if wanted, works the same |
| Cam credentials | Test cams have none | Encrypted, never in logs or files, before real cams |
| Local alarm | Not built | Optional siren or light |
| Red zone | Not built | Machinery model; filter detections by class, speed per sec |
| Spill | Built: YOLO26n boxes, confirmed sightings, live on cam05, cam06 | A spill video to test; check alerts per day fell from ~300 to ~0 (24 Nov) |
| Crack, corrosion | Not built | Models; classify image tiles, not the whole frame |

Small fixes, not urgent:

- **One VLM down alert** - done (Day 14): one vlm\_down / vlm\_up per VLM server.
- **disk\_low closes** - done (Day 14): disk\_ok when space is back.
- **Backup VLM address** - done (Day 14): retries on the backup at once.
- **Clock at boot** - the jetson clock was \~7 min off until time sync, so alerts in those minutes have wrong times.
- **Kafka field name** - we send `missing_s`, the design shows `no_helmet_seconds`. Agree one with CampNeuron.

## Open decisions

| Decision | Options | Who and how |
| --- | --- | --- |
| Alert time per incident | Decided 12 Nov, targets above | Us, from market research and severity |
| Worker at height near-edge time | 3 sec now; VLM answer \~1.7 sec plus frame wait gave 3 unverified highs in a test | Safety team |
| Worker at height low alert wait | 5 sec in the zone now (cut low alerts from 53 to 31 in 90 sec on the test clip) | Camp footage |
| Fire alert delay | 5 positive checks (\~22 sec) or fewer | Alert time target, real VLM speed |
| Ask the VLM only on change | Cuts VLM jetsons, risks missing slow smoke | If 4 VLM jetsons is too many |
| Man-down lower body rule | Graded (default, caught our fall video) or the repo's yes/no (missed it) | Labelled clips with `tools/replay.py` |
| Tracker | NvSORT now (ID switches handled by handover since 20 Nov), or NvDCF | Camp footage with people crossing |
| Man-down, crowd, housekeeping, motion as CampNeuron rules | Yes (suggested) or set by us per cam | Manager |
| Hub on its own jetson | Yes in the deck. Sharing .154 with a colleague's GPU work showed it needs its own | Manager |
| Power mode for edge jetsons | MAXN (tested on the pilot) or 50W | Manager: site power supply and heat in the enclosure |
| How to run on each jetson | Bare + systemd, one container per node (pilot now), or split containers; then Kubernetes (K3s) | Test plan in the Kubernetes round, after the review |
| False positive feedback | How dismissed alerts come back to the AI team | Manager |
| Dashboard frontend | Inside api-dashboard or own container | Once its code is shared |

## Roadmap

We are in P3, with most of P4 done early (health reports, node down / up, cam health). P2: the pilot node runs as a container (66 hr run, memory flat), without an SSD, so its disk is tight (\~1.3 GB free on 23 Nov, every store capped). Production edge jetsons use containers once they have SSDs; until then the install script (`tools/install_node.sh`). P4 to P6 start once the pilot jetson passes its realistic run.

Now: production-readiness review, module by module (node done, hub and system nearly done). Next, as its own round after the review: a test plan comparing bare, one container per node and split containers, then Kubernetes (K3s), first one node on the pilot, then across the 3 jetsons (needs free jetsons).

&#91;embedded content: delivery roadmap · P2 to P6, one gate\]

## Glossary

| Term | Meaning |
| --- | --- |
| Container | A sealed package of software that runs the same on every Jetson |
| DeepStream | NVIDIA's toolkit for running video AI on Jetson hardware |
| Edge node | A Jetson near the cameras that does live detection |
| Engine (TensorRT) | A model optimized for one GPU; built on the device that runs it |
| fps | Frames per second analysed, not the camera's own rate |
| Hub | The Jetson that stores alerts, runs the dashboard and holds settings |
| JetPack | NVIDIA's operating system for Jetson; images must match its version |
| Kubernetes (K3s) | Runs and manages containers across several jetsons; a later round |
| MAXN | The jetson's top power mode; GPU up to 1300 MHz (50W mode: 816 MHz) |
| NVDEC | The Jetson's hardware video decoder |
| Outbox | A local queue that keeps alerts safe while the hub is unreachable |
| PGIE / SGIE | DeepStream models on the whole frame (primary) or on each detected person (secondary) |
| Plugin | One use case's rules, in Python |
| Probe | The fast hand-off from DeepStream to the Python plugins |
| Tracker | Gives each person an ID that stays the same across frames |
| VLM | Vision-language model: answers questions about an image in words |
