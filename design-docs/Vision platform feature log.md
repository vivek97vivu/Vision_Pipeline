# Vision platform feature log

## Day 21 · 23 Nov

1. **Slow cams alert** (`camera_slow`, `camera_slow_end`) - a cam whose 2 min median fps is under 90% of its target. Before, a busy GPU slowed every cam with no alert.
2. **Stress test at 50W** (`tools/stress_ppe.sh`) - PPE model on all 16 cams: every cam fell to ~4.8 fps, GPU 80-99%, alert delay p95 3.0 sec. Every 2nd frame was worse, not better.
3. **MAXN kept** - same test in MAXN: all 16 cams at target, alert delay 1.5 sec (95% within 2.2 sec), 71 C flat. Pilot-01 stays on MAXN.
4. **Disk crisis** - only 1.1 GB free. Old snap versions and old images from builds. Snap keeps 2 now, `docker image prune` after every build, 4.3 GB free.
5. **Alerts wait for their photo** - the hub holds an alert up to 3 sec for its photo (it comes ~15 ms later), so CampNeuron gets the snapshot link with it.
6. **Incident order** - an end can no longer reach Kafka before its start, on the node and on the hub. Rare (0 of 36,668 in a day), but now impossible.
7. **Node warnings close on restart** - `vlm_down`, `disk_low`, `settings_*` and `engine_missing` stayed open forever (5 on the hub, oldest 10 Nov).
8. **Rejected events not lost** - events the hub rejects are sent again, given up after 3 tries and counted (`events_refused`). Before, the node marked them sent anyway.
9. **Single zone must be a box** - a polygon in `zone` for motion, housekeeping or fire broke the probe on every batch of that cam. Now refused with the reason.
10. **Hub settings reach the container** - 5 settings in `.env` did nothing, compose never passed them. A test now checks every one.
11. **vision.health in site time** - it carried the jetson's own clock (UTC in the container), not Dubai time like the alerts.
12. **One command for all tests** (`tools/run_tests.sh --hub`) - 25 test files, node and hub.
13. **Handover and roadmap updated**, **Kafka contract changes** written for the Java team (`docs/kafka_contract_changes.md`).

## Day 20 · 20 Nov

1. **Tracker ID switches don't split incidents** (`handover_s`) - a new track ID where a person was lost a moment ago takes over their timers and open incident. PPE and height 3 sec, man-down 10 sec. Someone still in view is never taken over.
2. **One crop helper** - there were two `crop_color`, the second silently replaced the first.
3. **Snapshot errors counted per instance**, compiled Python files no longer in git.

## Day 19 · 19 Nov

1. **Man-down size guard** - checks the box's longer side (someone lying is wide, not tall). A person unseen for 60 sec ends the alarm with why: lost.
2. **Man-down test clip** - an adult worker falling, fixed cam.
3. **Crowd** - same crowd by track IDs or by place, confirmation must be continuous, one alert per crowd.
4. **Housekeeping** - people and vehicles remembered for a while, so a still worker flickering in and out is not a left object.
5. **Spill** - confirmation sightings must be close together (3 sec). Scattered blips made almost every live alert (~300 a day). The spill model runs only on cams with a spill rule.
6. **Plugin counts in health** - motion, housekeeping and spill report what they see, so a quiet cam shows it is still looked at.
7. **Hub closes incidents whose end can't come** (`incident_closed`) - on a node restart, a schedule pause, a plugin reset, after review (dashboard Close button) and old backlog quietly. First hub tests on a scratch database.

## Day 18 · 18 Nov

1. **Worker at height** - crop from the same frame as the boxes, too-small people stay unverified with the reason, pause after unreadable answers.
2. **Fire and smoke** - only a clear true or false counts, unclear answers stay unknown and are counted.
3. **PPE incidents end** - wearing, outside the zone or left. Before, they never closed. Short detection gaps keep the timer.

## Day 17 · 16-17 Nov

1. **Code review, module by module** - the main loop, worker, delivery, health, settings, pipeline and VLM checked one by one and fixed:
    - **Settings**: thorough check with reasons, last known good kept, rollback after 3 failed starts.
    - **Pipeline**: leaky queues with an overrun count, engines checked before start.
    - **Probe**: never raises into DeepStream, snapshot requests expire.
    - **Worker**: bad settings stay with their cam, fresh plugin after 10 errors in a row.
    - **Delivery**: photos sent on their own and never block alerts, numpy values can't break an event.
    - **Health**: always sent, cam watchdog has a start-up grace, outbox kept 2 days.
    - **VLM**: 8 sec timeout, busy refuses instead of queueing, slots per cam, worker at height asks the most urgent person first.

## Day 16 · 16 Nov

1. **Weekend soak passed** - pilot-01 in the container ran 66 hrs, no restarts, nothing lost, memory +34 MB a day. Last pilot gate item closed.
2. **.154 cams as a service** - .154 lost power on Fri, its fake cams didn't come back and pilot-02 ran blind all weekend (it did raise cam offline alerts). Now a service, plus the memory logger.
3. **Hub back on the pilot** - .154 is busy with a colleague's GPU work, so the hub moved back and our containers there are stopped. 1,581 waiting alerts delivered in 90 sec.
4. **Spill** (`vp/plugins/spill.py`) - the spill model is YOLO26n detection (not segmentation as the README said), so it reuses our YOLO26 parser. Ported the repo's filters (person overlap 40%, 500 px, zone) and added confirmation (3 checks over 2 sec) and spill\_end. Live on cam05 and cam06, every 5th frame. Needs a spill video to test for real.
5. **Kafka contract** - doc for the Java team: every field and event we send, incidents, delivery rules, open questions.
6. **vision.health live** - each jetson's status to Kafka once a minute (fps, GPU, temps, memory, alerts waiting, settings version), in site time.

## Day 15 · 13 Nov

1. **Test bench survives reboots** - fake cams, both stand-in VLMs and clocks all came back by themselves.
2. **Both nodes on the new hub** - pilot-01 moved to the hub on .154, old hub stopped.
3. **Failover tested live** - stopped pilot-01: node down in 75 sec, failover warning naming 8 uncovered cams, pilot-02 took fire, man-down, height and PPE cams (90 alerts sent for them), gave them back when pilot-01 returned.
4. **Memory logger as a service** (`tools/ctr_memlog.sh`) - writes "container\_not\_running" instead of stopping silently.

## Day 14 · 12 Nov

1. **Container memory flat** - 3,401 to 3,429 MB over 20 hrs, no restarts, full load. The normal node grew 0.5-1.6 GB a day, so the leak is likely in a jetson library, not our code.
2. **One VLM down alert** (`vp/vlm_watch.py`) - checks the VLM every 30 sec, one `vlm_down` after 2 failed checks, `vlm_up` closes it. Per cam VLM errors no longer go to CampNeuron.
3. **Disk low closes** (`vp/retention.py`) - one `disk_low` when free space drops under 2 GB, `disk_ok` closes it once back over 2.5 GB. Same for storage full.
4. **Hub clean-up** (`hub/app/background.py`) - every 10 min, deletes photos of sent alerts older than 30 days or over the cap (3 GB on the pilot), never unsent ones or the last hour. Found by the disk drill: hub photos had grown 8.3 GB in 2 days.
5. **Test kafka keeps 1 day** - was 7 days, 1.2 GB.
6. **Backup VLM** (`vp/vlm.py`) - if the main VLM fails, the same question goes to the backup at once. Test: main VLM off 100 sec, backup answered 121 questions, one alert naming the dead server.
7. **Test bench starts at boot** - fake cams and both stand-in VLMs are services now. Test only, never on production jetsons.
8. **Production settings template** (`hub/.env.example`) - hub address, password, defaults. Pilot hub address set to 192.168.0.139, man-down debug off.
9. **Hub disk alert** - the hub warns about its own disk ("Hub health"), for when it is on its own jetson.
10. **Alert time targets agreed** - fire 30 sec, man-down 15, worker at height 5-10, PPE 15. Measured: alerts reach the hub in 1.5 sec (95% within 2.3 sec). All met.
11. **Pilot gate passed** - except the realistic run (VLM jetson down, no camp footage). Memory closes with tomorrow's 24 hr container run.
12. **Three jetsons** - .139 (pilot, edge 1), .154 (931 GB SSD, hub + edge 2), .119 (old VLM jetson, hung, needs a restart at the jetson).
13. **Hub on its own jetson** - new hub on .154 with its own password, on the SSD.
14. **Second node** - pilot-02 on .154, 8 cams (cam16-cam23), settings made by `tools/make_node_config.py`, which checks no camera from the old node is left. Same image built on the second jetson in 5 min, and the copied engines worked.
15. **Failover** (`hub/app/failover.py`) - if a node goes down, its partner gets its cams, most serious first (fire, man-down, height, PPE), up to 16. The hub alerts which cams are not covered. Live test tomorrow.

## Day 13 · 11 Nov

1. **Node in a container works** (`docker/Dockerfile.jetson`, `docker/compose.node.yaml`) - tested on the pilot without SSD. Same fps as the normal node, 137 alerts in 2 min reached the hub, nothing unsent.
2. **Container builds its own engines** (`models/trt-10.3.0.26/`) - its TensorRT is 10.3.0.26, the jetson's is 10.3.0.30, and an engine only works on the version that built it. Built once in \~45 min.
3. **Settings change and reboot in the container** - restarted by itself 51 sec after a settings change, back by itself 19 sec after a reboot.
4. **Clocks locked at boot** (`tools/jetson-clocks.service`) - the container can't do it, so the jetson does.
5. **Image fixes** - parsers compiled on the jetson (NVIDIA image has no CUDA headers), OpenCV 4.7 (4.8 needs a newer numpy), libpython added for pyds.
6. **Memory log overnight** (`data/ctr_memory.log`) - container node uses 3.3 GB at start, checking it doesn't grow faster than the normal node.

## Day 12 · 10 Nov

1. **Camera health incidents close** (`vp/watchdog.py`) - cam offline and back online now come under one incident, and back online closes it in CampNeuron.
2. **Worker at height as per repo** (`vp/plugins/worker_at_height.py`) - low alert after 5 sec in the zone, high if harness, helmet or vest is missing or no VLM answer in 10 sec (3 sec near an edge). High alerts stay open till someone reviews them.
3. **Vest in the worker at height check** - for worker at height the VLM checks harness, helmet and vest. PPE cams check only helmet and vest, with the PPE model. Vest on the VLM needs a check on the real VLM.
4. **Stand-in VLM answers all checks** (`tools/standin_vlm.py`) - default answer covers fire, harness, helmet and vest, so a missing answer file doesn't give false alerts.
5. **Network drill passed** (`tools/net_drill.sh`) - hub, cams and VLM cut for 2 min. Nothing lost (17 alerts on jetson, 17 on hub), node down and up raised, all 16 cams came back by themselves. Simulated on one jetson.
6. **Disk nearly full drill passed** (`tools/disk_drill.sh`) - free space down to 1.5 GB for 5.5 min. disk\_low warning reached the hub, nothing lost, jetson kept running.
7. **Node down after 90 sec on test hub** - 30 sec was the same as the health report time and gave false node down. 120 sec in production.
8. **No false cam offline on restart** - a normal restart gives 0 cam offline alerts.
9. **Portable node** (`models/`, `parsers/`) - models moved into the project, YOLO26 parser source in the repo, configs use relative paths. Nothing points to `/home/megha/vision-trial` anymore.
10. **Install script** (`tools/install_node.sh`) - sets up a new jetson like the pilot: packages, pyds, parsers, engines built on the jetson (\~45 min), power mode, service, tests. `--check` only reports. Ran on the pilot with nothing to change.
11. **Storage checked for containers** - jetson image is \~8-11 GB (the 21 GB was the PC image), only 13 GB free after cleanup. Containers on edge jetsons wait for production SSDs, the install script is used till then.
12. **Freed 5.6 GB** - removed an unused python 3.13 folder in conda and caches. Conda still works.

## Day 11 · 6 Nov

1. **Memory guard** - if the main process goes over 8 GB it restarts by itself. Memory is also in the health report now. Checked that it's not fragmentation (MALLOC\_ARENA\_MAX didn't help).
2. **Settings in CampNeuron format** (`vp/rules.py`) - detection types and safety rules same as CampNeuron screens. Helmet and vest are separate rules, stability "8 of 10 frames", min object size, confidence per cam, High/Medium severity, draft rules don't run.
3. **Real hub on the jetson** (`hub/`) - api-dashboard, postgres and kafka in containers, replaces the stand-in hub.
4. **Alerts to kafka** - hub sends every alert to `safety.alerts` in CampNeuron format, marked sent only after kafka confirms.
5. **Node down / up** - hub raises node\_down when a jetson stops sending health reports, node\_up when it's back.
6. **Settings from the hub in CampNeuron format** - jetson starts with just its name and the hub address (`config/bootstrap.yaml`), kafka messages show rule names like Helmet Compliance and Electric room.
7. **Start on reboot service installed** - reboot test passed. Node came back by itself in 18 sec, used the local copy since hub was not up yet, cams reconnected by themselves.
8. **Worker at height checked** - unverified alerts were because the test VLM answer file was missing (`/tmp` clears on reboot), not a bug.

## Day 10 · 5 Nov

1. **24 hr soak passed** - ran 23.7 hrs with no restarts, fps stayed at 5, snapshots stayed at the 2 GB cap, temps under 56 °C and all alerts reached the hub.
2. **Snapshot writer fix** (`vp/snapshots.py`) - soak showed it stopped silently after 15.5 hrs. Now if one snapshot fails it skips that one and keeps going.
3. **Snapshot errors in health report** - so the hub can see if snapshots are failing.
4. **Outbox indexes and batch cleanup** - fixes the database lock that stopped the snapshot writer.
5. **Memory check** (`VP_TRACEMALLOC`, `tools/rss_watch.sh`) - python memory is fine, main process still grows around 1.6 GB a day, checking it.

## Day 9 · 4 Nov

1. **Safe soak start** (`tools/soak_start.sh`) - won't start if a soak is already running, and keeps the old run instead of deleting it.
2. **Start on reboot service** (`tools/vision-node.service`) - ready, will install and test with a reboot after the soak.
3. **Git cleanup** - removed snapshots and outbox from the repo (jetson and github). `.git` went from 2.6 GB to 152 MB, jetson free space 9 to 12 GB.

## Day 8 · 30 Oct

1. **NvSORT tracker** - around 15-20% fewer ID switches on 16 cams, so less duplicate alerts.
2. **Worker at height frame every 0.5 sec** (max 0.75 sec old) - crops match the person better, unverified alerts went from 2 to 0.
3. **Storage cleanup** (`vp/retention.py`) - deletes old snapshots and sent events, never deletes anything not yet sent to the hub.
4. **Schedules** - a check runs only in its time window (like PPE only in shift hours).
5. **Settings from the hub** (`vp/remote_config.py`, `tools/run_node.sh`) - jetson gets its settings from the hub and keeps a local copy. Restarts by itself when settings change, and starts from the local copy if hub is down.
6. **Alerts in CampNeuron format** (`vp/alert_format.py`) - rule, instance, model version with confidence and local time, ready for kafka topic `safety.alerts`.
7. **PPE as per CampNeuron rule** - alert after 10 sec without helmet/vest, then cooldown, only inside the zone, with confidence per cam.
8. **Health reporter** (`vp/health.py`) - sends fps, offline cams, workers, unsent alerts, GPU and temps to the hub every 30 sec.
9. **Overnight soak** - first try of the 24 hr pilot test, with a report script (`tools/soak_report.py`).

## Day 7 · 27 Oct (on PC, jetson was down)

1. **Requirement files** (`requirements.txt`, `apt-packages.txt`, `requirements-tools.txt`) - what to install and from where. OpenCV, NumPy and PyTorch should not be pip installed on the jetson.
2. **Plugin tests on PC** - all 7 pass with python 3.12, so the rules don't depend on the jetson.
3. **api-dashboard v0 with postgres** - real hub in containers. Takes alerts and snapshots, groups incidents, health check also checks the database.
4. **Portable project** - relative paths, parser code in the repo, `models/` folder and looping test clips, so the same config works on any jetson, PC or container.
5. **vision-pipeline container** (DeepStream 7.1) - builds engines for whichever GPU it runs on. Image builds, first full run pending on the jetson.

## Day 6 · 26 Oct

1. **Uploader** (`vp/uploader.py`) - alerts and snapshots now go from the jetson to the hub.
2. **Incident IDs** - start, escalation and end of the same thing come under one incident.
3. **No loss when hub is down** - alerts wait on the jetson and retry every 10 sec, critical ones go first.
4. **Stand-in hub** (`tools/standin_hub.py`) - to test uploads without the real hub.
5. **Video clip test** (`tools/sr_probe.py`) - clips are possible, but we are using only snapshots for now.
6. **Tracker comparison** (`tools/tracker_compare.py`) - NvSORT kept IDs best on the test clip and was around 9% faster.

## Day 5 · 23 Oct

1. **Man-down scoring from repo code** - now uses the actual formulas from the repo.
2. **Graded lower body setting** - repo's yes/no rule missed our fall video, this one catches it (temporary default).
3. **Record and replay tools** (`tools/record_poses.py`, `tools/replay.py`) - any clip can be checked offline in seconds, to tune settings.
4. **VLM client** (`vp/vlm.py`) - VLM calls don't block the video, and messy JSON replies are still read.
5. **Stand-in VLM** (`tools/standin_vlm.py`) - to test VLM use cases without a real server.
6. **Fire and smoke plugin** - from the repo, one alert per fire, and VLM failure is reported (not treated as no fire).
7. **Worker at height plugin** - height zones, edges, repo's PPE prompt and levels. All timings are settings.
8. **Full size colour frames for plugins** - VLM needs colour and harness needs full resolution.
9. **No snapshots for health warnings** - not useful for a VLM failure.
10. **VLM benchmark** (`tools/vlm_bench.py`) - on the VLM jetson: 0.44 sec per fire check, 1.7 sec per PPE check, 6.2 checks per sec together.
11. **Fire and worker at height on real VLM** - full path works over the network, no slowdown, no dropped frames.

## Day 4 · 22 Oct

1. **Pose model (RTMPose) on each person** - man-down needs body joints.
2. **Bigger crop before pose** - RTMPose needs a bit more area around the person, otherwise joints were off.
3. **Joints passed to rules** (`keypoints`) - any rule can use body posture now.
4. **Per cam model routing** - each model runs only on the cams that need it. GPU went from 85% to 59%.
5. **Man-down plugin** - alert when someone is down for 6 sec, with the repo's weights and thresholds.
6. **Hysteresis in man-down** - a person lying still was missed when the score was close to the threshold.
7. **Man-down debug** (`debug_every_s`) - shows what the rule sees, for tuning.

## Day 3 · 19 Oct

1. **RF-DETR in TensorRT and DeepStream** - the model type used for PPE, spill, machinery and crack works fast on the jetson.
2. **RF-DETR parser** - needed for DeepStream to read RF-DETR output, one parser for all RF-DETR models.
3. **Normalisation tool** (`tools/rfdetr_normalise_inside.py`) - moves RF-DETR normalisation inside the model, can reuse for spill and machinery.
4. **Bilinear resizing** - small far objects are detected better, no extra cost.
5. **Merged PPE model, batch 1-16** - one model for helmet and vest, 8.7 ms per image.
6. **Extra models in settings** (`models:` in `node.yaml`) - PPE and later spill and machinery can be added without code change.
7. **Model tag on detections** (`source`) - so a helmet box is never counted as a person.
8. **PPE plugin** - one alert per person per missing item, checked over a few frames. No box means unknown, not violation.
9. **Queues between stages** - a slow model doesn't slow down the 10 fps cams.

## Day 2 · 16 Oct

1. **Camera watchdog** - a cam that stopped sending video was not alerted before.
2. **Motion plugin** - one alert per motion, not every 5 sec.
3. **Crowd plugin** - one alert when people gather, even if people come and go.
4. **Housekeeping plugin** - alert when an object is left for 20 sec.
5. **Vehicles in the detector** - so housekeeping ignores parked vehicles.
6. **Ghost check in housekeeping** - empty background was being taken as a left object.
7. **Evidence snapshots** - snapshot shows what triggered the alert.
8. **Automated tests for each plugin** - to catch issues before they reach a cam.
9. **Clean test clip** - the old loop video had corrupted frames and gave false alerts.

## Day 1 · 15 Oct

1. **YOLO26s TensorRT engine** - fast person detection on the jetson, used by all use cases.
2. **YOLO26s parser** - needed for DeepStream to read YOLO26s output.
3. **Tracker** - gives each person the same ID across frames.
4. **Test cameras** (mediamtx with looping streams) - to test 16 cams without real ones.
5. **Settings file** (`node.yaml`) - add or change cams without code change.
6. **Plugin workers with auto restart** - a rule crashing can't stop the cams.
7. **Outbox with snapshots** - every alert is saved with a photo, even when hub is down.
8. **Soak test script** - checks the jetson stays stable over time and when a cam fails.
