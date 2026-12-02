# CLAUDE.md — spotter

Camera-based electronic scoring target for **air pistol / air rifle training**.
A webcam photographs a paper target, finds the pellet hole, and scores it to
ISSF decimal precision.

Named for the spotter at a range: the thing that tells you where your shot
landed.

## Why this exists

Started from a clone of [freETarget](https://github.com/ten-point-nine/freETarget),
which triangulates shots acoustically with four microphones. Two approaches
were evaluated and **rejected** — do not re-litigate these:

- **"Raspberry Pi replaces the custom board"** — impossible. freETarget times
  acoustic arrival on a 10 MHz clock (100 ns = 0.034 mm) and decimal scoring
  needs ~300 ns. Linux GPIO interrupt latency is tens of microseconds with
  unbounded jitter; a 50 us hiccup is 17 mm of error. No software fixes it.
- **Pi + Pi Pico hybrid** — technically the best acoustic option (PIO gives
  ~7 ns), but every acoustic variant still needs the analog front end: 4x
  electret mic + preamp + comparators with a programmable threshold. Rejected
  on hardware build burden.

Camera was chosen because it needs **no custom hardware**. The trade: it throws
away nearly all of freETarget's firmware (that code is almost entirely acoustic
timing) and replaces it with computer vision.

## Status

Phase 0 (feasibility) and Phase 1 (self-locating scorer) both **work**.

| measurement | result | budget | verdict |
|---|---|---|---|
| within-run noise floor | 0.0073 mm | 0.2 mm | PASS, ~27x margin |
| bull edge fit | 0.19 px RMS | — | excellent |
| camera drift over 37 min | ~0.53 mm | 0.2 mm | handled by design, see below |
| overlap limit | ~4 mm separation | — | open, see Phase 2 |

Real card scored end to end: **9.4 decimal / ring 9**.

**Camera now sits off to the side** (out of the line of fire), ~37 deg off-axis
on the 2026-11 rig. The geometry is a full perspective + lens-distortion model
fitted to every printed ring, per frame:

| measurement (off-axis rig) | result | budget |
|---|---|---|
| synthetic, 0-45 deg, exact truth | worst 0.018 mm | 0.2 mm |
| old ellipse-only model, same test | 1.6-6.3 mm | 0.2 mm |
| geometry score noise, real Kiyo (`bench`) | 0.003 mm | 0.2 mm |
| geometry score noise, Logitech C920 tuned, ~30 deg (`bench`) | 0.0026-0.0031 mm | 0.2 mm |
| ring fit residual, real card | 0.20 mm RMS, structured | see card flatness |

## Architecture

The repo has two halves: **`engine/`** (Python: camera, mic, geometry, scoring;
its own `.venv`, its run data in `engine/out/`) and **`web/`** (Rails). Shared
things stay at the root: `docs/` (the contract between them), this file, README.
The engine files below live in `engine/`; run engine commands from there.

| file | role |
|---|---|
| `scoring.py` | ISSF ring geometry + score. Pure maths, no OpenCV. |
| `geometry.py` | Find the target in the image, from the target itself. |
| `phase1.py` | Main CLI: `live` / `locate` / `score` / `shot` / `bench` |
| `target0.py` | Hole detection + Phase 0 rig tools (`jitter`, `drift`, ...) |
| `selftest.py` | Synthetic validation of detector AND off-axis geometry. No camera. |
| `cameras.py` | Enumerate cameras, map OpenCV indices to names |
| `audio.py` | Camera-mic shot TRIGGER (not positioning): impulse events vs running floor |
| `report.py` | Posts engine events to the web app (`--report-to`), off the scoring thread |
| `camstream.py` | Serves a local camera as MJPEG: tests the Pi stream path on the laptop |
| `camtune.py` | Tunes a camera ON THE RIG (focus / exposure / gain / WB sweeps scored by the engine, bench vs automatics) -> `pi/cameras/<usb id>.conf` |
| `liveview.py` | The engine's live picture (rings drawn on) for the range screen, `shot --auto --stream-port` |
| `web/` | Rails 8.1 range screen + shot review (SQLite, Hotwire, ViewComponent, RSpec). See `web/README.md` |
| `docs/engine-events.md` | THE contract between engine and web app. Change both sides together |
| `probe.py` | Camera permission / resolution check |
| `holemodel.py` | Learned hole locator, engine side (ONNX via cv2.dnn); shared crop/decode with `ml/train.py`. SCORES the shots since 2026-12-02 (rules in shadow) |
| `mleval.py` | Rules (and the model) vs the shooter's calls: the baseline to beat |
| `ml/` | Hole-locator training: own Python 3.13 + PyTorch venv, `setup.sh`, `train.py` |
| `voicelines.py` | What the engine says, as pieces; the 19 Kokoro voices (shared with `voice/`) |
| `course.py` | Match / final courses of fire as data + the virtual range officer (`Runner`) |
| `voice/` | The Kokoro announcer: own Python 3.13 venv, `setup.sh`, `speak.py` (see "Announcer voice") |
| `voice/personalities/` | One personality each: `katey.py` (voice, rules), `katey_seed.txt` + `katey_bank/` (her bank of lines; see "Announcer personalities") |

### The central design idea

**There is no fixed pixel-to-mm calibration.** Centre and scale are re-derived
from the card's own black aiming mark in *every frame*. Camera drift, thermal
creep and mount settling therefore cancel out completely, because the hole is
only ever measured relative to the **target**, never to the sensor.

This is not a refinement — it is the reason the 0.53 mm drift does not matter.
Never reintroduce a static scale. `calib.json` survives only as an optional ROI
crop (`--roi`) and its `mm_per_px` is deliberately ignored.

The same applies to perspective and lens distortion: `geometry.fit_perspective`
solves a homography plus two radial lens terms (k1, k2, centred on the image
centre) from the aiming-mark edge and every visible ring line, in every frame.
`TargetFrame.to_mm` / `from_mm` go through that model; never map pixels to mm
any other way (no `cx + r/mm_per_px`, no `cv2.ellipse` of a ring).
`mm_per_px` is the scale *at the centre* only; under perspective it varies
~20% across the card, so use `local_mm_per_px(x, y)` for anything positional.

## Running it

```bash
cd engine
./.venv/bin/python phase1.py live          # real-time HUD for aiming the camera
./.venv/bin/python phase1.py locate        # derived geometry + ring overlay
./.venv/bin/python phase1.py score         # find and score every hole
./.venv/bin/python phase1.py shot --expect 1   # before/after, scores the new hole
./.venv/bin/python phase1.py shot --expect 1 --count 5   # series; logs your by-eye call per shot
./.venv/bin/python phase1.py bench --label light-on   # A/B a rig/lighting change
./.venv/bin/python phase1.py listen --seconds 120      # what the default mic hears (--mic NAME)
./.venv/bin/python phase1.py shot --auto              # hands-free, mic-triggered
./.venv/bin/python selftest.py             # synthetic check, no camera
./.venv/bin/python camtune.py --pi mdao@spotter.local   # tune the Pi's camera (clean card up)
./voice/.venv/bin/python voice/speak.py say --voice af_heart "ready"   # the announcer
```

`shot --auto --course match|final|ranking` runs a course with the virtual range
officer; `kill -USR1 <pid>` ends a match's sighting time ("Start match").

Add `--image out/snap_raw.png` to any command to work from a file.
Add `--target rifle` for air rifle.

Rig: a **Logitech C920 on the Pi** (`http://spotter.local:8080/stream`), tuned by
`camtune.py` (profile `pi/cameras/046d-082d.conf`). It replaced the Razer Kiyo,
which BROKE on 2026-11-23; every measurement before that date is the Kiyo's.
A camera on the laptop: `cameras.py` gives the index (the Kiyo was 2, then 0).
macOS blocks camera access until Terminal/VS Code is granted it in
System Settings > Privacy & Security > Camera, then fully restarted.

## Setting up a machine (moving computers)

Code is in git; everything below is NOT, and has to be rebuilt or copied:

```bash
# scoring model: NOT in git (engine/out/ml/model/hole.onnx, ~1 MB) - copy it, or
# retrain: engine/ml/setup.sh, then `bin/rails ml:update` in web/
# engine: Python 3.15 (Homebrew), pinned requirements
cd engine && /opt/homebrew/bin/python3.15 -m venv .venv && ./.venv/bin/python -m pip install -r requirements.txt
./.venv/bin/python selftest.py                  # must pass

# announcer voice: ALREADY IN GIT for all 19 voices - the picker's samples
# (web/public/voice-samples) and every piece the engine says (web/public/voice-pieces,
# 5,662 files, 65 MB), so the range screen talks with no setup. Kokoro (Python 3.13 +
# ~350 MB model) is only needed to render NEW pieces: chatty mode's commentary lines
# (rendered at session start, ~40 min once per voice) and anything reworded.
brew install python@3.13 && voice/setup.sh
# after a wording change (voicelines.py / course.py): re-export, only new pieces render
#  voice/.venv/bin/python voice/speak.py export --all     # (and `samples` for the picker)
# chatty mode's lines are in git for SOME voices (Bella, Nicole, Heart, Michael); after a commentary edit:
#  (cd ../web && bin/rails voices:chatty_list)   # rewrites web/public/voice-pieces/chatty.txt
#  voice/.venv/bin/python voice/speak.py export --chatty --voice af_bella   # and af_nicole, af_heart, am_michael
# announcer PERSONALITIES (Katey): her bank of lines AND every piece of it in Nicole's voice are IN GIT
# (web/public/voice-pieces/af_nicole, list in personality-katey.txt); after a bank edit:
#  (cd ../web && bin/rails voices:personality_list ID=katey)
#  voice/.venv/bin/python voice/speak.py export --personality katey --voice af_nicole   # only new pieces render
#  voice/.venv/bin/python voice/speak.py piece --voice af_heart --speed 0.8 "ready"   # CompetitiveShooter.org's training cues (its bin/export-voice-cues): another speed is cached apart, as <slug>@0.8.wav

# web: Ruby 4.0.10 (rbenv; web/.ruby-version), SQLite
cd ../web && bundle install && bin/rails db:prepare && bundle exec rspec   # 474 examples, 0 failures (2026-12-02)
bin/rails spotter:tls                            # https for the laptop's mic (trust storage/tls/spotter-ca.pem there)
bin/dev                                          # http://localhost:3000 (+ https :3443), sign up (username + PIN)
```

- Sharing pictures need `rsvg-convert` (`brew install librsvg`; on a Pi `apt install librsvg2-bin`).
- **Not in git, copy by hand if wanted:** `engine/out/` (shot log `calls.csv`,
  every shot's before/after frames - the real-shot evidence behind "Known
  limits"; EXCEPT `engine/out/shots/demo/` (044_before + 044-053 after), which
  `bin/rails spotter:demo` replays: force-added to git (`out/` is ignored, so a
  new file there needs `git add -f`)),
  `web/storage/*.sqlite3` (users, sessions, the shooter's CALLS - the future
  training set; else start fresh), `web/storage/voices/` (rendered chatty-mode
  lines; regenerate by themselves).
- macOS camera AND microphone permission for the terminal / VS Code that runs
  `bin/dev` (the engine inherits it), then restart that app.
- Re-check the camera index with `cameras.py` (Kiyo was 2, then 0, on the last
  two machines); the setup wizard shows pictures, so pick by what it sees.
- **The Pi / a new camera:** `cd pi && sudo ./install.sh` on the Pi, `ssh-copy-id`
  from the laptop, then `engine/camtune.py --pi USER@spotter.local` with a clean
  card up (pi/README.md). A camera in `pi/cameras/` starts from its profile.
- Stale on the 2026-11-11 laptop: a root-level `.venv`, `__pycache__`,
  `calib.json` and `out/` from before the `engine/` split - unused, ignore.
- **A database made before 2026-11-11's sign-in change** has email + password,
  not username + PIN: that commit EDITED the existing `create_users` migration
  instead of adding one, so an old database never gets the change (sign-in then
  fails: "no such column: users.username" / "One or more password arguments are
  required"). A fresh `db:prepare` is fine. On the old laptop it was repaired by
  hand (add `username`, rename `password_digest` -> `pin_digest`, then
  `users:reset_pin`). Never let `db:migrate` on such a database re-dump
  `schema.rb`: it writes the stale users table into the repo (happened once).
  Rule from this: add a NEW migration, never edit one that has run anywhere.
- Restart `bin/dev` after `bundle install` (a new gem, e.g. `rqrcode`, isn't
  loaded by a running server: "uninitialized constant ... RQRCode").

## Where we left off (2026-11-23)

**The Kiyo broke; the Pi now streams a Logitech C920**, and setting up ANY camera
is now three steps (pi/README.md): `cd pi && sudo ./install.sh` on the Pi,
`ssh-copy-id` once, `engine/camtune.py --pi USER@spotter.local` with a clean card
up (sweeps + bench, writes `pi/cameras/<usb id>.conf`, applied on every stream
start and plug-in). See the C920 note under "Deployment direction". **Still to do:**
run the new `install.sh` on the Pi (needs the shooter's sudo; the installed
service still sets the Kiyo's focus 187 before start); a real shot on the C920;
`camtune --local` (a Linux laptop's own camera) has never run; the wizard
could offer to tune a camera with no profile.

## Earlier: 2026-11-12, end of day

All committed. Moving to another computer (see "Setting up a machine"; nothing
to copy unless the real-shot evidence / old sessions are wanted).

Built 2026-11-12 (all covered by specs; see "Web app" / "Announcer voice"):
guns + pellets (per lot), session diary, the JOURNAL (per-60 vs the 565 trials
benchmark, series, trend + forecast), session + journal REPORTS (print to PDF),
the SHOTMETRIX QR export, ring-only totals for pistol, card pages + deleting
shots (always renumbered), the FINISHED-session summary, range-screen layout
(zoom, ring numbers, sticky target, compact column), toast flash messages - and
the ANNOUNCER MOVED TO THE BROWSER: the engine hands each announcement to the web
app, the range screen plays it (Sound on/off), DIAGNOSTIC mode (off = number,
score, direction only) and CHATTY mode (written commentary, 10 phrasings per
moment), with every known voice piece for all 19 voices committed.

**Tried for real by the shooter (reported 2026-11-14), all of the former
"never yet tried" list:** the browser announcer on the rig (diagnostic mode off
and on, chatty mode, summaries); a Shotmetrix code scanned in their app; Print
to PDF from Chrome (session and journal reports); the setup wizard live with
the Kiyo and a shot; a match / final end to end; the range officer's commands
by ear; installing as an app; the camera fully visible in a live match on the
laptop. The browser trigger has run at the firing line too (sessions 10-11; see
"Session 11" under the deployment notes for its trigger level).

**Never yet tried for real:** sharing to CompetitiveShooter.org (2026-11-20): add
a key in Settings, share a session and a hand-picked day from the journal; check
the post and its pictures on the site.

**Announcer PERSONALITIES: built 2026-11-14** (Katey, a bank of lines; see "Announcer
personalities"). First check by ear on the rig. **Next:** 👍/👎 on her lines in real
sessions (a 👎 drops that line for good). Chatty's lines are in the
git export for Bella, Nicole, Heart and Michael only (2026-11-12; 1,005 pieces each with the
numbers filled in, ~12 min per voice); other voices render them at session
start. Splitting the numbers out of the lines would make all 19 cheap.
Still open: CSV export; Pi stream latency. DROPPED (the shooter, 2026-11-14):
importing the pre-web `engine/out/shots` log, and the caliper check of decimals.
Next session: the shooter lowers the browser mic's trigger (~+62, see "Session 11").
**"Bowed at the top" SOLVED (2026-11-14): the card's curl + the holder.** 9 of 12
cards' worst flatness patch sat upper-left in the picture (0.2-0.43 mm); a richer
lens model (free distortion centre + tangential terms, refit offline) did NOT remove
it and its parameters varied card to card (not a lens property). Mounted UPSIDE
DOWN, the patch WENT AWAY (did not move): the cards are printed landscape and curl
side to side, and the holder doesn't hold the lifted edge flat at the upper left.
Mount cards that way up (or clip the holder's upper left / flatten cards first).

## Learned scoring model (started 2026-11-13)

Goal: a model trained on the shooter's review calls replaces the hand-written
hole-POSITION rules. It predicts where the pellet's centre is (`scoring.py` still
turns that into ring/decimal) and how sure it is (P(ring), meant to replace the
fixed LINE CALL margin). Stages: dataset + baseline (DONE) -> model (DONE) ->
SHADOW mode (DONE) -> PROMOTED (2026-12-02).

**The model SCORES the shots since 2026-12-02** (the shooter, on the Scoring model page's
"ready": 30 live sessions, rings 1550/1587 vs the rules' 1547/1595; where they differed model
right 26, rules 15 - 23 vs 7 since blind calls, 10 vs 0 over the last 8 sessions). The shooter's
choices: (1) flags = the model's P(ring) < 0.9 (sent as `ambiguous`, "ring uncertain") + the
rules' OVERLAP; LINE CALL is gone (`phase1._model_row`, `MODEL_FLAG_P`); (2) a shot where the
rules read another ring is still a BLIND call (`Shot#model_disagrees?` compares
`rules_ring` vs `model_ring`, whoever scored); (3) on by default, `--scored-by rules` /
`SPOTTER_SCORED_BY=rules` puts the model back in shadow (`ModelProgress.scoring?` reads the same
env; `SPOTTER_HOLE_MODEL=none` = rules only). The model runs BEFORE the announcement now; no
model or a failed estimate -> the rules score that shot. The rules' whole result rides along in
`estimates.rules` (+ `estimates.scored_by` "model"); the close-ups stay centred on the RULES'
position. `TrainingExport` keeps `proposal` = the RULES (from `estimates.rules`) and judges
"accepted" against the rules' ring, so mleval's "rules" and train.py's accepted positions never
become the model's own output (no self-training). Verified: demo card through the real engine
(scored 6/9/8, rules in shadow), the reported event checked field by field, 464 specs.

- **After every session** the shooter calls only the shots WORTH A LOOK (2026-11-17:
  "going through every single shot is a lot"): the rules' flags (line call, ring
  uncertain, overlap) and any shot whose live model ring differs from the rules'
  (the shot page says so WITHOUT naming the model's ring - the call must be the
  shooter's own). `ShotReview`'s "Save and next" walks only those; the save that
  finishes them ACCEPTS every other uncalled shot (call = the rules' ring, no tap,
  i.e. kind "accepted") so the session still exports ~60 labels. Those shots
  are BLIND calls (`ShotReview#blind?`, until called): no estimate circles on the
  close-ups, no score / ring / "How it was scored", no ring pre-selected (a ring
  is required); the save's notice then reveals "You called 8; the engine scored
  9.4 (ring 9), the model ring 8". Why: 7 of the rules' 9 live "wins" were
  flagged line calls saved unchanged - an anchored call gives the tie to
  whatever was shown. Unflagged shots
  are no longer looked at, so an unflagged wrong ring now becomes a wrong label:
  watch the model page's "wrong rings it did NOT flag". Then:
  **`cd web && bin/rails ml:update`** - ONE terminal command (the shooter's choice,
  2026-11-13: a web button was built and removed): refuses while a session runs,
  lists sessions with shots not yet called (left out, not wrong), exports, prints
  the `mleval.py` report (saved to `out/ml/eval-history.jsonl`), retrains (full
  priority, ~15 min), then a RECAP: the latest session's rings matched by engine vs the
  live model, all sessions live, and the new model's held-out numbers.
  `STEPS=50` for a quick test run (it REPLACES the model - back it up first).
  The parts alone: `ml:export`, `ml:eval [SAVE=1]`, `ml:train`. The engine loads a
  new model at its next start (old one kept as `hole-prev.*`).
- **Progress over time** (2026-11-13, the shooter: "as much information as
  possible"): `ModelProgress` writes one row per trained model to
  `engine/out/ml/progress.jsonl` (ml:update; `bin/rails ml:progress` prints it and
  records a model missing from it). The **Scoring model page** (`/model`, menu):
  a readiness verdict from LIVE results only (needs 3 live sessions; "ahead" =
  more disagreements won AND at least as many rings), tiles, charts (live per
  session, held out and position error per training: `ModelChartComponent`),
  sessions table, every disagreement linked to its shot, calibration table,
  trainings table. mleval adds `head_to_head` (where engine and model differ,
  who was right) and `calibration` (p_ring bins vs actual); train.py stores the
  whole held-out check + training time/loss/steps in hole.json.
- `TrainingExport` -> `engine/out/ml/dataset/` (`index.jsonl` +
  `shots/<id>/{before,after}.jpg,label.json`): a MIRROR of the DB, incremental,
  demo user left out. Call kinds: `tapped` (position = label), `accepted`,
  `ring_only`. Taps happen mostly where the rules look off, so position error over
  tapped shots overstates it; ring agreement over every call is the headline.
- `engine/mleval.py`: rules / centroid / circle fit / model vs the calls (ring
  agreement with a 95% range, position error, radial bias, flags caught vs
  needless, touch-allowance sweep, worst shots as /shots/ID links). "model" there
  = the LIVE shadow estimates (`estimates.model`), made by a model trained BEFORE
  that session: the honest out-of-sample number. Compare models by version.
- `engine/holemodel.py` (engine side, numpy + cv2 only) holds EVERYTHING training
  and the live engine share: the crop (20 mm at 8 px/mm from the 20 px/mm
  close-ups' JPEGs - the live engine JPEG-encodes its close-ups first so it sees
  the same pixels), the 40x40 heatmap (0.5 mm cells) -> mean position, spread,
  P(ring) read from the heatmap itself (a tear's two ends keep both). Change it
  and retrain. ONNX run by `cv2.dnn` (~8 ms); train.py refuses to export if
  cv2.dnn and torch disagree. `phase1.py shot --auto` loads
  `out/ml/model/hole.onnx` if present (`--hole-model PATH|none`,
  `SPOTTER_HOLE_MODEL`), only when reporting to the web app, never fatal.
- `engine/ml/` (`setup.sh`, Python 3.13 + PyTorch on MPS; the engine's 3.15 has
  no torch): `train.py` = small FCN (`HoleNet`, ~0.24 M params) on before /
  after / difference, any-angle rotation + flip + 1.5 mm shift augmentation (the
  close-ups are top-down, so a hole is a hole at any angle), loss = target
  heatmap CE + soft-argmax L1 (tapped weight 1, accepted 0.5) + a ring term
  (probability inside the called ring). Held-out folds by SESSION, by CARD while
  there are < 3 sessions. `sigma_scale` calibrates the spread on held-out taps.
- **Tapping habit changed after session 8** (the shooter, 2026-11-13): session 8 was
  tapped heavily (49/60, easy shots too), later sessions only where the engine looked
  off (session 10: 23/60). Tap-distance numbers are not comparable across that change
  (session 8's look better only because easier shots were tapped); ring agreement and
  head to head are.
- One rig, indoors (the garage), fixed lighting: fitting the rig is the goal, but
  split by session (paper, diffuser wear, camera bumps).
- **Results 2026-11-13** (60 calls, ONE session, 6 held-out cards; small - the
  95% ranges overlap): rings agreed - rules 54/60, centroid 56, circle fit 53,
  MODEL 58/60. Median position error on taps 0.52 mm -> 0.25; > 3 mm "wrong
  spot" 7 -> 1. Flags: rules 27 (caught 6/6 ring changes, 21 needless); model
  8 at P < 0.9 (caught 1 of its 2 misses - /shots/124, an overlap, missed).
  The rules' big misses (4-8 mm) are mostly OVERLAPS, where they use the circle
  fit. No radial bias (median -0.03 mm). Touch allowance fit 0.55-0.85 (0.65 in
  use). Demo card (044-053, never trained on) in shadow: same rings as the rules
  on all 10; it flagged only 049 (P 0.56), the shot the shooter called 8 vs 9.0.

## Web app (`web/`, 2026-11)

Rails 8.1 · Ruby 4.0.10 · **SQLite** (a range device, later a Pi: no DB server) ·
Hotwire · Tailwind v4 · ViewComponent · RSpec + FactoryBot. Follows fl-shooters'
conventions (`../fl-shooters`; button/card/base components and palette copied
from there). The user commits; don't commit unless asked.

- Engine and web app are separate processes in one repo. The engine POSTs every
  event from a background thread and never waits on the web app; the web app
  stores it and pushes it live (Turbo Streams; `LiveBroadcast` replaces whole panels).
- **Users** (2026-11): Rails 8 authentication, OPEN sign-up, each user sees only
  their own sessions (every query goes through `Current.user`; another user's id
  is a 404). Sign-in is USERNAME + 4-8 digit PIN (`has_secure_password :pin`,
  username case-insensitive); email is stored, never used to sign in. No
  PIN-reset email (the app sends none): `bin/rails users:reset_pin LOGIN=... PIN=...`. Sign in/up at `/sign_in`, `/sign_up`;
  practice sessions at `/practice` (the login `Session` model is unrelated to
  `PracticeSession`).
- **The web app starts the engine** (decided over per-user tokens): Start creates
  the `PracticeSession` and `EngineRunner` spawns `phase1.py shot --auto` with
  `--session-id` and `SPOTTER_TOKEN=<session.run_token>`; the events API accepts
  only a session the web app created, with its own token. Stop = SIGINT = Ctrl+C
  (final check, then `session_ended`). One session at a time (one camera;
  `EngineRunner::Busy` says who). A watcher thread (and `reconcile!` on page load)
  ends a session whose engine died and keeps the log's tail in `engine_error`,
  shown live in `SessionStatusComponent`. Rig settings are env vars
  (`SPOTTER_CAMERA`, `SPOTTER_MIC`, ...; see web/README.md). Verified end to end:
  start -> ready -> stop -> ended, and a missing mic -> ended with the error.
- **Two lanes engine -> web (2026-11-12):** `report.Reporter` sends events WITH
  pictures (`shot_images`, `unscored`) in one queue and everything else at once
  in another. In one queue the announcer fell further behind every shot (on the
  laptop, with false triggers queuing two 1080p PNGs each). A `shot` goes without
  pictures; `shot_images` follows and is attached by `engine_shot_id` (no
  broadcast, no commentary). Verified with a web app taking 3 s per picture
  upload: announcement and score at once, pictures 3 s later.
- **How each shot was found, and how fast:** heard / seen / seen/heard per shot
  (`Shot#found_by`), with `detect_seconds` (sound to score; none for a camera
  find) in the shot list; card and session stats show the tally ("Found") and
  the median ("Sound to score"), so a slowdown over a session shows in numbers.
- `engine/camstream.py --image FILE` streams a still photo as a camera: tests
  and demos without the rig.
- **Live rig checks MORPH** (`RigCheck::LiveProcess#push`: `attributes: { method:
  :morph }` - a plain `method:` option is silently dropped by turbo-rails 2.0):
  the camera check's picture is the same `<img>` across updates, so it no longer
  blanks and jumps every second; it keeps a 16:9 box. Specs use their own
  `tmp/setup-test` (they used to wipe the running app's camera check).
- **Voice prewarm: ONE per voice, 2 cores** (`speak.py prewarm` takes a lock in
  the cache; 2026-11-12 three at once, all cores each, pushed the load to ~170
  and slowed a live engine).
- **Practice = the HOME page** (2026-11-23, the shooter: "a summary, and big buttons to decide what we do
  today"). `PracticeHome` (numbers) + `PracticeHomeComponent`: BUTTONS FIRST, then a "Lately" row (last
  session per 60, the Journal's recent pace, days trained of the last 7 + days in a row, live OR dry). Whole-tile buttons, ONE blue at a time: today's air blocks from the plan on
  CompetitiveShooter.org (`SitePlanTodayComponent`, full width, once a key is in) while one is still to do, else New
  session; New session becomes "Back to the range screen" while yours runs; then Hold / Slow dry fire /
  Timed fire (each "Last: yesterday"), Journal, Training plan. Then the latest 5 sessions
  (`RECENT_SESSIONS`), the rest under "Show all N" ON THE PAGE (not a Journal link: the Journal shows one
  target at a time and has no Delete).
  `StartSessionComponent` went (folded in).
- **Flash messages are TOASTS** (`FlashComponent` + `flash_controller.js`, 2026-11-12):
  fixed over the top of the page (no layout shift); a notice fades after 5 s
  (held while hovered), an alert stays until closed (role="alert").
- **Confirmations are a MODAL, never the browser's confirm()** (2026-11-12, the
  shooter's call): `ConfirmDialogComponent` (in the layout) +
  `confirm_dialog_controller.js` registers itself as `Turbo.config.forms.confirm`,
  so a plain `data: { turbo_confirm: "..." }` is all a button needs. A DELETE form
  gets a red "Delete" with Cancel focused; otherwise "Continue", or name it with
  `data: { confirm_button: "Start match" }` on the form. Esc / outside click =
  cancel. spec/system/confirm_dialog_spec.rb.
- **It's an APPLICATION, not a website** (2026-11-11, the shooter's words): no
  top nav bar. The menu is a drawer that slides out over the content from a ☰
  floated beside each screen's heading (`drawer_controller.js`; Esc / outside
  click / link closes it); `main` has no max width, and the range screen's target
  grows to `100svh - 7.5rem` (cap 60rem). Installable as its own window
  (`/manifest`, `display: standalone`). Keep new screens app-like: no site chrome.
- **Match and Final modes** (2026-11-11). `engine/course.py`: courses of fire
  as DATA (`Say` / `Pause` / `Window`) and a `Runner` thread (the virtual RO)
  on the wall clock; the shot loop only asks `ro.classify(impact_time)`.
  Rules VERIFIED against the ISSF 2026 pistol rulebook: match = 60 shots in 75
  min after 15 min sighting (unlimited sighters); pistol qualification whole
  rings, finals/rifle decimals. Finals: the 2026 GTR 6.17 text could not be
  found, so BOTH formats exist, picked per session: `final` (classic 24-shot,
  freETarget / Paris 2024) and `ranking` (ISSF Dec 2022 doc: 5-shot series
  then medal-match singles; 8 singles here, the fewest that reach 16 points).
  Shooter's choices: "Start match" ends sighting early (SIGUSR1; the 30 s
  pause becomes 10 s); out of time / extra shots are FLAGGED AND SCORE ZERO.
  A camera-found shot gets 2x--watch grace (its time is when SEEN). Speech now
  plays one announcement at a time (`_Speech.LOCK`), RO commands with no tone
  (kind "ro"). Web: `Course` mirrors course.py (spec checks), `EventStats`
  (sighters excluded, penalties zero, series), `CoursePanelComponent` +
  `countdown_controller.js` (ticks to `ends_at` between events). The engine
  ends the session itself after "the results are final".
- **New session = a setup wizard, every time** (2026-11-11, the shooter's call:
  "Rig setup" as a separate page went). `SessionSetupController`,
  `/practice/new/{camera,check,microphone,start}`: pick camera + target, live
  camera check, sound check, then Start. GATED with escapes: Next unlocks at
  "Ready to shoot" ("Continue anyway") and once a sound would trigger ("camera
  only"); the panels carry the Next button so a Turbo broadcast unlocks it live.
  Each step `RigCheck.stop_for!(user)`s the previous check (SIGINT + wait) so the
  camera/mic are free; `Locate.clear!` on each new check so a stale "Ready"
  can't unlock it. Routes sit BEFORE `resources :practice_sessions`, else
  `practice/new/camera` hits the session's `camera` member route. Voice picker
  moved to Settings (`/settings`). UI says "session", not "match".
- **A passed sound check is remembered** (2026-11-12, the shooter: don't redo it
  for a setup that passed before): `users.sound_check` {mic, at, loudest_db,
  trigger_db, trigger_ms}, written when a check hears a shot that would trigger
  (`SessionSetupController#remember_sound_check`, on the microphone and start
  steps). The microphone step then REDIRECTS to Start when the user's mic passed
  before and is still in the last device search; Start says "✓ heard a shot
  (sound check Nov 12) - check again or change" -> `?again=1`. A different or
  missing mic asks again. (Not invalidated by a TRIGGER_DB change - stored for
  that, unused yet.)
- **Camera picker** (wizard step 1): New session / "Look again" runs `cameras.py --json DIR`
  (`CameraProbe`, ~5 s, refused while a session runs) and shows a preview per
  camera - pick by PICTURE, names are only a hint. Or a stream URL. Remembered as
  `users.last_camera`, recorded as `practice_sessions.camera`. The same probe
  lists microphones; choosing a NEW camera selects its own mic (`CameraProbe.pair`:
  same device name minus "camera"/"microphone"; `SessionSetupController#pair_mic`).
  `--mic none` = camera only: no sound trigger, every shot found by the camera
  check (2-4 s), and NOT flagged "found without a sound". The mic goes to the
  engine as one `--mic=NAME` argument; `valid_mic?` refuses control chars and a
  leading "-". `EngineRunner`
  accepts only `\d{1,2}` or an http(s)/rtsp URL (`BadCamera`), since it goes on
  the engine's command line.
- **Stop shows "Stopping" live, not as a flash** (a flash never went away):
  `EngineRunner.stop!` sets status `stopping` + broadcasts, then SIGINT. Engine
  events go through `PracticeSession#show_status!`, which never overwrites
  `stopping` (a shot found by the final check would read "Ready"); only
  `session_ended` (or `reconcile!`) ends it. Verified in Chrome.
- **Reviewing shots walks the whole SESSION** (`ShotReview`): since 2026-11-17 only
  the flagged / model-disagrees shots (see "Learned scoring model"), cards in order. "Save and next" = next shot WITHOUT a call after this one,
  wrapping to the start (it used to go forward on the same card only, so opening
  shot 5 never visited 1-4 or later cards); the save completing the review goes
  back to the session; if all were already called, it steps on in order.
  `after_save` must be asked BEFORE `record_call!`. Shot page shows "Shot N of M"
  and previous/next links.
- **Scoring a capture by hand** (2026-11-12): an unscored capture's page shows its
  after picture - tap the hole, "Score this hole". `ShotPinpoint` runs the ENGINE's
  `phase1.py pinpoint --image AFTER --before BEFORE --px X Y --out DIR` (locates
  the target in THAT frame, perspective + lens; the tap -> target mm; writes the
  straightened close-ups), then `Shot#score_by_hand!`: scored by the Ruby
  `TargetSpec` (pellet rule), placed in FIRING ORDER (later shots on the card
  renumber; in a match it takes the stage of the shot before it and the next
  competition number, later ones renumbered), `pinpointed_at` set = "scored by
  you" (badge; the shot page says "Placed by you, by hand"). Fine-tune with the
  usual call circle. Verified: a round trip on real shot 044 came back within
  0.001 mm; a real-Chrome tap on its picture scored 6.5 like the engine (0.1 mm,
  click precision on the downsized picture).
  **"Missed shot" (2026-12-01, the shooter: no more clapping to make a capture):** a
  button in the live latest-shot panel (in the chips' row: the panel is no taller)
  -> `MissedShotsController#create` -> `EngineRunner.report_missed!` -> the live
  view's `POST /missed` -> the engine's `score_now(trigger="reported")`: the rules
  score the hole if they can see it once asked, else an unscored capture "the scorer
  missed it (you reported it)". The plot dialog waits for it (`frame_poll_controller.js`
  asks `#show` again every 0.7 s, up to 20 s - no Puma thread held while the engine
  reports) and opens the capture to tap, or shows "Found it". Shot `trigger
  "reported"` (`found_by` "reported"); the Scoring model page lists them ("Holes the
  scorer missed"), mleval counts them, the export marks `reported_missed`.
  EVERY shot plotted by hand now (1) counts as the shooter's CALL at once (`call_ring`
  = as placed, `called_at`), so it reaches the training set without a review, exported
  as "tapped" at the plotted spot (`TrainingExport#plotted_tap`); (2) is told to a live
  engine (`EngineRunner.plotted!` -> `POST /plotted`): it joins the card's holes ("shot
  N", "that's 10", the overlap check) and the match count, and the engine takes a
  baseline WITH the hole - unless another new hole is there too (kept for the camera
  check). Before this the engine never knew a plotted shot: its count ran one behind,
  and the final check could score the plotted hole again. A plotted 10th shot is
  announced "that's 10. new card please" (`Announcement.for_shot`). Verified with the
  real engine on the demo card (scratchpad script): no hole -> unscored "reported";
  044 shown -> scored 6.5 once asked; 045 plotted -> new baseline, nothing found after.
  Not built: adding a shot the system never saw at all (no capture).
  MID-SESSION (the shooter: "it says not scored - can I simply plot a shot?"): the
  live range screen's latest panel shows "Shot not scored - Plot it ->" (and
  "Not scored" rows in the list link the same way); it loads the capture into a
  `<dialog>`'s turbo-frame (`ShotsController#plot`, `plot_dialog_controller.js`)
  OVER the range screen - never leave the page, or the sound stops. Scored, the
  frame shows the result and the dialog closes itself; the panels update, the
  announcer reads it ("shot 4. 9.3, shot a touch low": `Announcement.for_shot`,
  worded as the engine words a shot) and chatty mode comments. NO DOUBLE COUNT:
  the engine kept its baseline, so its camera check may still find that hole
  later - an engine shot within `EngineEvent::TWIN_MM` (3 mm) of a shot plotted
  on that card in the last 15 min, found by the CAMERA (a new shot comes with a
  sound), updates the plotted shot instead of adding one. Camera-only sessions
  (no mic) could in theory merge a genuinely new shot within 3 mm of a plot.
- **Deleting a shot** (shot page, with a confirm; 2026-11-12): `Shot#remove!` -
  pictures and call go, and EVERYTHING after it renumbers (the shooter: "always
  renumber"): card numbers, and in a match / final the competition numbers, with
  a match's 10-shot series recounted (`Shot.series_for`; a final's series are
  timed windows and stay). New competition shots take `match_number` from the WEB
  APP's count, not the engine's, so a deletion leaves no gap (the engine matches
  events by `engine_shot_id`, so this is safe). The ENGINE is told too
  (2026-11-13, the shooter: "the audio is one shot ahead"): before a delete in a
  LIVE session `EngineRunner.forget!` POSTs the engine-scored shots (not ones
  placed by hand) to the live view's `/forget` {x_mm, y_mm, at, on_card, match};
  the engine drops the nearest hole (<= 1 mm, its own position) from the current
  card's list (`st["prior"]`: "shot k", "that's 10", overlap and same-card checks)
  and `Runner.forget(at)` takes one off the match count and its window (no early
  "extra shot"). Only to an engine whose log says "forget deleted shots: POST
  /forget". Verified on the demo card: delete shot 1, the next is "card shot 2".
  **Deleting a whole CARD** (card page, 2026-11-13; `Card#remove!`): shots,
  calls, pictures go, later cards move up a number, competition shots counted
  again from 1 (series with them). Mid-session any EARLIER card; the one ON THE
  TARGET is refused (`Card#on_target?`): new shots go on the latest card, so they
  would land on the card before it. Change cards first: the new, empty card then
  takes the deleted card's number.
  Any card of a session has its own page, `/practice/:id/cards/:number`
  (`CardsController`; linked from "Earlier cards this session"; prev / next card):
  target, card numbers, and `ShotListComponent(deletable: true)` with a Delete on
  each row that comes back to the card (`back=card`). Not broadcast: a static page.
- **Continuing a session** (2026-11-12, the shooter's choices: stop, improve
  something, carry on in ONE session): "▶ Continue session" on a FINISHED
  PRACTICE session from TODAY (`PracticeSession#continuable?`; not a match or
  final - their clock and series can't resume). One click, same rig and gear:
  `EngineRunner.continue!` reopens the session (new run token, the engine log
  appended) and starts the engine with `--resume FILE` - the last card's number,
  its holes (target mm) and the last shot's after picture. The engine runs
  `_same_card` on its first baseline: same card -> keeps counting it toward 10
  and checks overlaps against its holes ("same card, ready"); else `new_card`
  ("new card, ready"). `break_seconds` (the time it stood finished) is left out
  of the report's duration (`shooting_seconds`).
- **Deleting a session** (list and range screen, with a confirm): cards, shots,
  calls, pictures (purged at once - `dependent: :purge`, no job worker needed) and
  the engine log go too. Refused while live (`before_destroy ..., prepend: true`,
  so it runs before the cards cascade); `reconcile!` first, so a dead engine's
  session can be deleted. Deleted calls are gone from the future training set.
- **Pickers list only what was found** (`DeviceChoice`, the wizard's steps):
  the last probe's cameras/mics + stream URL + camera only. No built-in device
  (the web app used to default to "Kiyo" / camera 0 and show them even when
  absent). Pre-select: last choice if still found (a URL always) > `SPOTTER_*` if
  found > camera's own mic / first camera > camera only. Start with nothing picked
  is refused. The engine has no built-in device either: `--mic` defaults to the
  computer's DEFAULT INPUT (`audio.find_input(None)`), `--device` to index 0.
  Careful: `str(None).lower() == "none"`, so camera-only is tested as
  `a.mic is not None and ...` - else no `--mic` silently meant camera only.
  Specs use `tmp/cameras-test`: they used to wipe the dev server's `tmp/cameras`.
- **The wizard's checks** (were the Rig setup page), both LIVE through
  `RigCheck::LiveProcess` (runs an engine command printing JSON lines, streams
  each to the user's page over Turbo; one rig check at a time, never in a
  session; state in-process, `RigCheck.reset!` between specs; `at_exit` stops running checks, else a check outlives a server restart holding the camera or mic for minutes with nothing able to stop it - verified). Camera check =
  `phase1.py locate --json --watch SECONDS --overlay PATH` (a result about once a
  second, ~0.6 s solve, overlay written atomically; `sharpness` = Laplacian
  variance as a focusing aid; verdicts in `RigCheck::CameraVerdict`, plain
  words; flatness warns 0.15-0.5 mm and only blocks "Ready to shoot" beyond 0.5,
  because real cards read 0.2-0.6 and still scored right, and a used card's holes
  read as bow); sound check = `phase1.py listen --json` (`RigCheck::Listen`):
  "level" lines 4x/s drive a meter redrawn on its own (`ListenMeterComponent`),
  each sound marked `would_trigger` from the engine's own `TRIGGER_DB`/`TRIGGER_MS`
  constants (shared with `shot --auto`'s defaults). Start stops the user's own
  checks first and refuses while anyone else's runs. VERIFIED in real Chrome against the dev server (Ferrum, no reload):
  countdown and meter update live - which also confirms the Turbo push path the
  range screen uses. Note: system specs can't see live updates (test cable
  adapter); drive a real browser for that.
- **Stop must work even with SIGINT inherited as IGNORED** (a process started
  in the background from a script; Python keeps an inherited ignore). The engine
  installs SIGINT and SIGTERM -> KeyboardInterrupt in `main()`
  (`_stop_signals`). Found when the demo task, started in the background, could
  not stop its engine; without the fix the web app's Stop would silently do
  nothing under any service manager. Verified with an inherited ignore.
- `bin/rails spotter:demo` replays the real 10-shot card 044-053 (`engine/out/shots/demo`, in git) through the real
  engine (`camstream.py --playlist`, no mic) into a "Demo" user (`demo` / PIN 1010, or LOGIN=...),
  writing the engine's files to a temp `SPOTTER_OUT` so the real shot log is never
  touched. Default 10 s per image (>= 7 s enforced; 7 s lost shots while Spotlight
  indexing slowed solves 1.7x): camera-only needs two checks + scoring, and at 5 s
  two holes landed in one comparison and one was lost (6 of 10) - which is also
  the real limit for camera-only mode (no mic): shots < ~5 s apart can be missed.
- Browser specs: `spec/system` (Capybara + Cuprite, as fl-shooters) for screens
  request specs can't see; `SCREENSHOTS=1` saves tmp/screenshots/.
- **Proposal vs call:** a `Shot` keeps the rules' proposal (position, score, flags,
  every estimate, geometry health, frames, straightened close-ups) and the
  shooter's call (ring, decimal, TAPPED POSITION, note) in separate columns; their
  difference is the training label for the planned model that will replace the
  hand-written rules (fl-shooters stores proposal vs final holes the same way).
  Displayed scores go through `Shot#final_*` (the call wins).
- Close-ups are straightened top-down at 20 px/mm (`report.closeup`), so a tap is
  a position in target mm and the patches are uniform for training.
  The amber call circle is DRAGGED as in fl-shooters (`closeup_tap_controller.js`):
  grab keeps the grab offset (no jump), press elsewhere jumps then follows, arrows
  nudge 0.1 mm (Shift 1 mm); `touch-none` so dragging doesn't scroll on a phone.
  Verified in Chrome: drag (+60, +40) px moved it exactly that.
- `TargetSpec` (Ruby) and `shot_call_controller.js` re-implement `scoring.py`'s
  arithmetic; `spec/models/target_spec_spec.rb` pins the same values. Change all
  three together. Positions are mm, x right, **y UP** (fl-shooters stores y down).
- Time zone defaults to Eastern (`SPOTTER_TIME_ZONE` overrides).

- **Live camera view** on the range screen (2026-11): the engine holds the camera,
  so it serves it (`shot --auto --stream-port PORT`, `liveview.LiveView`, 127.0.0.1
  only): ~4 fps, 960 px, rings of the current baseline drawn on, encoded only when
  asked. `EngineRunner` picks a free port (`practice_sessions.stream_port`); the
  page polls `GET /practice/:id/camera` (relayed behind the login; 204 = no picture,
  410 = session over, picture removed). Polling snapshots rather than relaying
  MJPEG keeps no Puma thread open per viewer. The camera picture is outside
  everything `LiveBroadcast` replaces, else every shot would blank it; the panel
  is split into `live_target/latest/stats/list` for that reason. The header (status
  pill + Stop) is broadcast too, so Stop goes away when the session ends.
- **Guns and pellets** (2026-11-12, journal groundwork; the shooter's choices):
  `Gun` is ONE type (`kind` = TargetSpec key; can't change once it has sessions),
  `Pellet` is one row PER LOT (match shooters test/buy by lot). Both RETIRED, never
  deleted (`Retirable`), so old sessions keep them. A session's gun and pellets are
  OPTIONAL, pre-selected by `GearChoice` (last gun at this target; the pellets last
  used WITH THAT GUN), chosen on the wizard's Start step and editable on the session
  page (`SessionGearComponent`, outside `LiveBroadcast`). Pellets are typed in right
  there ("New pellets…") and remembered (`GearParams`, which also finds ids only
  through `Current.user`); "New lot of these" copies one so only the lot is typed.
  `practice_sessions.gun_adjustments` = what was changed on the gun that day (on
  the SESSION, not a log on the gun); the gun's page lists them as its history.
  Gear page: `/gear` ("Guns and pellets" in the menu).
- **Session diary** (2026-11-12, the shooter's choices): a Diary card on the session
  page, filled any time (`SessionDiaryComponent`, `PATCH /practice/:id/diary`,
  `DiaryParams`). Exercises = TAGS to tap (`Exercise` per user, `SessionExercise`
  join; typed once, offered after, most used first; a tag no session uses is
  deleted by `Exercise.tidy!`). Three boxes kept APART so the journal can list
  problems across sessions: `problems`, `fixes`, `learned`. NO location or weather:
  Spotter is an at-home rig (the shooter's call).
- **Journal** (`/journal`, 2026-11-12), built for the shooter's goal, the OLYMPIC
  TRIALS: pistol qualification is 60 shots in WHOLE rings, benchmark **565**
  (`Journal::DEFAULT_GOALS`; editable per target in `users.goals`, removable).
  `SessionSummary` per session: competition shots only, penalized = 0, call wins;
  score PER 60 (sessions under 10 shots aren't charted), complete 10-shot series
  (worst series matters most), 10s per 60, mean card group size. Charts are
  server SVG (`JournalChartComponent`, :line / :range; axis capped at the max
  possible, goal label in the right margin, hover = SVG title, the table is the
  data view). Filters (autosubmit): type, kind, gun, pellets, exercise, period.
  Decimal average deliberately NOT the headline (finals only; decimal accuracy
  is unverified). Headline tiles (the shooter is still FAR from 565, so
  progress, not pass/fail): recent pace (last 5), to goal + closing vs the 5
  before, trend per month + forecast date (least squares; only after 8 sessions
  over 2 weeks; no forecast unless climbing), personal best (date first set),
  worst recent series. Below the charts (2026-11-17, also in the report):
  "Series through a session" (each series NUMBER's worst/average/best across
  sessions: fading or a cold start), "Where your shots land" (`RingSpreadComponent`:
  share in X/10/9/8/7/<=6, last 5 sessions vs the 5 before vs all) and "Where the
  misses go" (`MissRoseComponent`: shots of 8 or worse by the announcer's 8
  directions, last 5 filled vs the 5 before dashed), "Group size" (each session's
  mean card group; hover = where the group's centre sat, `SessionSummary#group_centre`)
  and "Your rhythm" (the landing grid by seconds since the shot before:
  `SessionSummary#rhythm` counts only gaps on the SAME card and <= 90 s - card
  changes measured 96 s+, within a card 18-33 s, median 22; camera-found shots
  are timed when seen, ~1-2 s late).
- **Shotmetrix QR export** (2026-11-12): `/practice/:id/shotmetrix`, from the
  session page's Export card. Open format (github.com/shotmetrix/Shotmetrix-QRCode,
  Apache-2.0, no API key/registration): `ShotmetrixCode` is a port of their Python
  reference encoder (X25519 + HKDF-SHA-256 + AES-256-GCM, Base32, always QR v24),
  verified BYTE FOR BYTE against their test vectors (copied to
  `spec/fixtures/files/shotmetrix/`). `ShotmetrixExport`: final values (call wins),
  pistol whole rings / rifle + finals decimals, sighters flagged, penalized = 0
  with NO position (else it fails their value-vs-position check, +-0.3 / +-1 ring),
  a call too far from its position is sent as the position's own value, >120 shots
  = several codes, id fixed per session+part (HMAC of secret_key_base) so a session
  imports once. Their check measures from the pellet CENTRE (ISSF gauge); ours is
  at most ~0.1 more generous - inside the tolerance. The name "Shotmetrix" may only
  describe that we produce their codes (their NOTICE).
- **Sessions on CompetitiveShooter.org; the site shares them (2026-11-30, decided with the user one at a time,
  `../fl-shooters/docs/plans/spotter-sessions.md`).** Spotter no longer draws or posts pictures: a session goes to
  the site WHOLE (`POST /api/v1/air_sessions`, `CompetitiveShooter#send_session!`; target, kind, start, time,
  whole rings or decimals, series size, `group_of`, exercises, gun and pellet names and lot, every pellet fired,
  the plan block if any, and each card's competition shots as called: y DOWN, an inner-ten 10 is "X", out of time
  is "0" with `penalized: true` at its place, a match's `series`). The site keeps it on a private page and draws
  the pictures there (its `AirSharePicture` is a port of the `ShareSet`/`SharePicture` that lived here, with the
  site's mark and a "Scored by Spotter" credit). Which sessions go: a plan session by itself (as before), any
  other only once the shooter presses "Send to the site" on its page (`practice_sessions.site_wanted`), and both
  are kept in step after that (`SiteSessionSender`, renamed from `SitePlanSender`: on a thread, inline in tests,
  when it ends, after any shot change on review, after a Continue, digest-skipped when unchanged).
  `SiteSessionComponent` on the Export card: "On CompetitiveShooter.org ✓" with a link (`site_url`), or why not,
  "Send to the site" / "Send again" (`site_send`), and "Share on CompetitiveShooter.org" (`site_share`: sends it if
  it changed, then redirects the browser to the site's share page, `site_share_url`; Turbo off for that form, the
  page is another host). Deleting works from either side: the site answers 410 for a session the shooter deleted
  there (`CompetitiveShooter::Gone`), which sets `site_deleted_at` and stops automatic sends until "Send again"
  (sent with `restore: true`); deleting a session here deletes it there (`delete_session!` on a thread, only if
  it was ever sent, a 404 is fine). Taken out the same day: `SharesController` and `/share`, `ShareSet`,
  `SharePicture::*`, `ShareSvg`, `ShareColorway`, `ColorwayPickerComponent`, `share_preview_controller.js`,
  `CompetitiveShooter#post!`/`#send_result!` and its topics, and the Journal's tick-to-share column. The
  `shared_posts` table (7 posts made from 2026-11-20 on, `SharedPost` kept as a bare model so deleting a user
  still works) and `users.share_colors` stay in the database, unread.
- **Session report / PDF** (2026-11-12): `/practice/:id/report` (Export card),
  `layout "report"`: paper, LIGHT ONLY (no dark: classes), no app menu; "Save as
  PDF" = the browser's print dialog (`print_controller.js`), no PDF gem - targets
  stay vector. Header (shooter, gun, pellets + lot, duration, exercises), the
  session's numbers (`SessionSummary`, match total via `EventStats`), each card's
  target + shot table (`break-inside-avoid`), notes. JOURNAL report:
  `/journal/report` with the journal's filters (tiles, both charts with
  `paper: true`, sessions, notes); `Journal#tiles/score_points/series_points`
  are shared by page and report.
- **Scores shown as the session is scored** (the shooter, 2026-11-12: "78 (81.8)
  makes no sense"): `PracticeSession#whole_rings?` (pistol practice and matches =
  whole rings; rifle and finals = decimals) -> `CardStats#score/score_average`.
  Totals/averages never mix the two. Per-shot decimals still show per shot.
- **A FINISHED session opens on the whole session** (2026-11-12, the shooter's
  call, every kind of session): all competition shots on one target, numbered in
  firing order across cards (`TargetSvgComponent in_order:`; a match's own numbers
  win), `SessionResultComponent` (match/final total "of 60 shots" via EventStats,
  else whole rings for pistol / decimals; series with the worst outlined;
  sighters and out-of-time zeros noted; the session's group) and every card
  linking to its card page. LIVE is unchanged. When a session ends,
  `LiveBroadcast` sends a Turbo REFRESH instead of section replaces, so an open
  range screen reloads into the summary.
- **Range screen by SHAPE, not width** (2026-11-13): Tailwind variants in
  `application.css` - `wide` (landscape >= 1024: laptop, iPad sideways; the
  side-by-side layout, was `lg:`), `short` (landscape, narrower: a phone sideways -
  ONE grid, target down the left full height + sticky, capped at `100vw - 23rem`;
  header and panels beside it, the inner grids `short:contents`), `tall` (portrait
  >= 768: iPad upright - target capped at `100svh - 24rem`, panels in TWO columns
  under it, list full width), none (phone upright: one column; live, the title is
  sr-only so the status sits by the menu; Pause / Re-find are icons). By width alone
  a 13" iPad upright (1024 wide) got the laptop layout with a 0 px side column.
  A SQUARE window is portrait: Cuprite's default 1400x1400 gets `tall`, so a spec
  about the side-by-side layout must resize to landscape. Device emulation
  (`Emulation.setDeviceMetricsOverride`) sticks to the shared browser - clear it
  after (range_screen_spec does). `main` pads by `env(safe-area-inset-*)`.
- **Right column, compact (2026-12-02, the shooter: the whole target on the left, more packed on the right):** live,
  the site's plan block renders INSIDE `#range_side` (`SitePlanBlockComponent compact: true`: name, shots and
  instructions in small type, the send status under "more"), not above the grid - above it, it pushed the
  target's bottom off the window (the target is sized `100svh - 7.5rem`, the header only). The card's numbers are
  `CardStatsComponent compact: true` (five to a row, small labels); the card page keeps the full one.
  The latest-shot panel shows the card's "Total · Avg" under "shot N · direction" (`LivePanelComponent#card_totals`;
  beside the big score, so no extra height - in the chips' row it wrapped at ~7 shots and pushed the camera off a
  1322x729 screen; hidden `tall:`, where it pushed the panel off an upright iPad's first screen).
- **The range screen's header NEVER MOVES** (2026-11-19, the shooter on the iPad in a
  match: buttons staggered over two rows, jumping with each status). Title + pill
  left (truncate, the title first); ONE toolbar right: Pause / Re-find / Stop
  (`SessionStatusComponent` part `:controls`, its own broadcast target beside
  `:status` and `:error`), then Mic / Chatty / Sound (outside every broadcast;
  wrappers are `display: contents`). Wide: one row, no wrap. Every button keeps
  its slot - DISABLED, not removed, when unusable (paused: Re-find; stopping: Stop)
  - with a minimum width, and disabled ones keep their short label (the pill says
  "Resuming" / "Stopping"); the mic's flash is "Heard +72 dB" to fit its slot.
  range_screen_spec checks positions across six statuses at 1322/1180/1024 wide.
- The range screen sizes the target by window height (`LivePanelComponent::TARGET_SIZE`,
  `100svh - 7.5rem`, cap 60rem) so the whole card is visible without scrolling.
- **Range screen layout (2026-11-12, by the shooter's eye):** target ZOOMS
  (`TargetSvgComponent` `:fit`): framed on the black, out a WHOLE ring at a time only
  as far as the widest shot needs (live, per shot); ring numbers 1-8 on the axes as
  printed, only bands fully in view. Right column capped at 32rem, the pair centred
  (`#range_side`); the target is `lg:sticky` beside it. Column order: course panel
  (compact: clock + Start match, then one score line), latest shot (no heading; big
  decimal, an arrow at the shot's exact angle, then this card's shots as WHOLE rings,
  the call winning), camera (thin frame, no heading), stats, shot list. Must fit a
  1322x729 laptop window with the whole camera visible in a match (spec checks it).
  Colours shared by target and ring row: latest = amber ring, flagged = red,
  penalized = grey struck 0. Mic check: verdict + Next above the sounds, newest 5
  shown, the rest in a `<details>`.

- **The plan on CompetitiveShooter.org (2026-11-29/30; decided with the user one at a time, fl-shooters
  `docs/plans/training-plans.md` "The Spotter link"):** every training plan lives on the site and Spotter only
  runs its AIR blocks through the camera; everything else in a day (dry fire, holds, timers, rest, moving days) is
  done on the site. `CompetitiveShooter#training_days` / `#send_result!` (the key must be ticked for the training
  plan there too; since 2026-11-30 the shots go with the whole session, `#send_session!` with `block_id`, see
  "Sessions on CompetitiveShooter.org" above), `SitePlan` (the week through today in one read, cached 2 min, a site out of reach remembered 1
  min; `Day`, `Block` with `per_card` 10, `group` 5 for 5-shot series, `course` "match" for `air_match_simulation`;
  `scored: false` = "Shoot the white", blank paper, never offered), `SitePlanTodayComponent` at the top of Practice
  and on `/plan` once a key is in (today's runnable air blocks, "Start the session" -> `setup_path(site_block:)`,
  held on `users.setup_site_block`), the Start step's plan option (`PlanChoice.from_site`; `mode=plan`, its own
  choice under "What are you shooting?", "Shots per card" and "Groups" follow the choice,
  `start_choice_controller.js`, spec/system/plan_start), `practice_sessions.site_block_id` + `site_block` (a copy,
  so the page reads the same offline), `SitePlanSender` (since 2026-11-30 `SiteSessionSender`; on a thread, inline in tests: when a linked session ends,
  after any shot change on review, after a Continue; digest-skipped when unchanged; shots as called, sighters and
  unscored out, out of time = "0", y flipped DOWN, session id = `engine_session_id`), `SitePlanBlockComponent`
  (instructions + "Sent to your plan: 20 of 20 shots" or why not, "Send again" = `site_send`),
  `SitePlanLinkComponent` ("Count it as…" for an unlinked session of the last week, the day's blocks of its kind,
  sent inline = `site_link`). `/plan` (menu "Training plan", `TrainingPlansController`): today's work and the way to
  the whole plan there with a key; without one, where plans live and the three steps to connect. The Journal
  leaves plan sessions out of its numbers and charts unless they are match simulations (`SessionSummary#counted?`,
  `plan_session?`); they stay in the Sessions table, marked. Deleting a sent session here deletes it on the site
  (2026-11-30, `SiteSessionSender.delete_later`).
- **Spotter's own plan, 2026-11-19 to 2026-11-30, taken out** (decision 6 of "The Spotter link"): a 12-week
  `config/training_plan.yml` with a calendar at `/plan` (swaps, "Rest instead", "Make it a match"), day pages with
  ticks, notes, timers and a post composer, `PlanEnrollment` / `PlanWorkout`. All of it is gone (git history has
  it); migration `20261130100000_take_out_the_yml_plan` dropped `plan_enrollments`, `plan_workouts` and
  `users.setup_plan_block`, after moving the 4 day notes into the first session of their day (the diary's "What I
  learned", the shooter's choice; the database was copied to `web/storage/backups/` first). What stays is the
  HISTORY: sessions shot for a block keep `plan_week/plan_day/plan_block` and a copy of the block in
  `practice_sessions.plan_copy` (from `db/data/yml_plan_blocks.json`, a frozen snapshot of the yml's shooting
  blocks, "match:" for a range day made a match), read by `PracticeSession#old_plan_block` for the session page's
  "Plan" bar (`PlanBlockComponent`), its 5-shot groups and the Journal's match-simulation rule; drills keep
  `plan_week/plan_day`, shown as plain "Plan week 1 · day 2" text. Timers no longer take `?plan_day=`.
- **5-shot groups on one card, LIVE** (2026-11-21, the shooter: groups of five without changing the card): a
  session with `group_of` 5 (chosen at Start, or its plan block's) splits the current card into runs
  (`CardStats#groups(of:)`, firing order, sighters out). Range screen: the target fades earlier runs and draws the
  CURRENT run's group marks + its widest pair as a red line with the size (`TargetSvgComponent group_of:`), a
  "Group 2: 14.3 mm (2 to go)" badge on it; beside the latest shot each run is a row of chips with its size (the
  current one highlighted, it stays current once full until the next shot); the card's numbers say "Groups of 5".
  spec/components/live_groups_spec.rb.
- **"Since last shot" clock** (2026-12-02, the shooter): `ShotClockComponent`, a BADGE over the target's top-right
  corner (`live_target`; beside the latest shot it pushed "shot N · direction" under the score and the camera off a
  1322x729 screen in a match; the 5-shot group badge moved to the bottom right), in EVERY live session from the
  card's latest shot, "10:00+" after 10 min. The server sends the shot's AGE so clocks need not agree. A plan block
  with a pace (`PracticeSession#rhythm`, read from its INSTRUCTIONS, "every N to M seconds" - the site sends no
  field) colours it grey / green / amber; else grey. SETTINGS > Shot clock (`users.shot_clock` show/hide,
  `users.shot_clock_beeps`: "plan" = the window's ends, none without one (default) / "none" / seconds "30,40", up to
  6, 1-600 s; `User#shot_clock_beeps_for`). Beeps = `announcer:tone` ("rhythm" high, the last of several
  "rhythm_late" lower), played only while Sound is on; a redrawn clock skips beeps already past.
  `shot_clock_controller.js`; specs components/shot_clock, requests/shot_clock_settings, system/shot_clock.
- **Timed fire timer** (2026-11-20; Pardini DRY fire - the FWB 65 is never dry-fired, a spring piston slams
  without a pellet): `/timed` (menu "Timed fire"), `/timed/new?strings=&seconds=&shots=&rest=` is the timer
  (`timed_drill_controller.js`, built on the hold drill's: elapsed clock, WebAudio tones, Kokoro cues fetched
  first, wake lock, Pause / Stop). Per string: "ready" + a RANDOM 4-7 s wait (shown as dots, so the start can't be
  anticipated), a long beep, the string's seconds with "Shot k of N" and an optional soft tick at each shot's share
  of the time (smooth, not fast), stop beep + "stop" + "rest", a rest (30 s default; none after the last string)
  whose last 3 s are counted. A string stopped before its stop beep does not count. **Both dry-fire timers (timed
  and slow) start with a 10 s LEAD-IN** after Start (2026-11-21, the shooter: time to get into position;
  `LEAD_IN_SECONDS` in each model, counted down, "three two one" aloud; the timed timer's random ready wait comes
  after it). Specs stub it to 2 s. `TimedDrill` {strings, shots, string_seconds, rest_seconds, strings_done};
  `TimedDrill::CUES` = ready stop rest three two one done, all already exported for the 19 voices (they are RO /
  hold-drill pieces; `voicelines.TIMED_DRILL` mirrors, spec-checked). JOURNAL: `TimedDrillStats` ->
  `journals/_timed_drills` (runs, strings, dry shots, fastest string, a chart of the share of strings finished)
  and runs as dated "Timed fire" rows in the Sessions table (`:timed` in `Journal#session_rows`; left out under a
  kind / gun / pellet / exercise filter, period applies; not in the printed report). Specs: models/timed_drill,
  requests/timed_drills, system/timed_drill.
- **Slow dry fire timer** (2026-11-20; Pardini dry fire, same rule as above): `/slow` (menu "Slow dry fire"),
  `/slow/new?shots=&limit=&between=&string=&string_rest=` (`slow_drill_controller.js`). Per shot: 3 s to raise
  and settle, then `limit` seconds (12 default) to BREAK the shot - tap Shot / Space as it breaks; Let down /
  Escape, or the time running out, does NOT count and the shot is taken again, so the run lasts until `shots` are
  fired. Rest between shots (10 s), between strings of 10 (60 s), none after the last shot. Cues are the hold
  drill's (raise hold lower rest three two one done: nothing new to export). `SlowDrill` {shots, string_size,
  limit_seconds, between/string_rest_seconds, shots_fired, let_downs, break_seconds (summed raise-to-break)}.
  JOURNAL: `SlowDrillStats` -> `journals/_slow_drills` (runs, shots fired, first-time rate = raises that became a
  shot, mean time to break, a chart) and "Slow dry fire" rows (`:slow`). Specs: models/slow_drill,
  requests/slow_drills, system/slow_drill.
- **Hold drills** (2026-11-19, the shooter's ask: a guided timer, standalone, in the Journal).
  `/holds` (menu "Hold drills"): settings form + recent drills; `/holds/new?reps=&hold=&rest=`
  is the timer (`hold_drill_controller.js`): per rep a 3 s raise-and-settle, the hold, then a rest (none
  after the last), a big countdown, WebAudio tones and optional `speechSynthesis` cues (preference in
  localStorage), wake lock, Pause, "Let down" (ends a hold early, counted as let down) and Stop. The clock
  runs on ELAPSED time and carries any overshoot into the next phase. At the end the page submits
  `HoldDrill` {reps, hold/rest seconds, reps_done, let_downs, held_seconds} to `HoldDrillsController#create`
  (a drill with no holds is not saved); settings are clamped (`HoldDrill::LIMITS`). Journal: `HoldDrillStats` -> `journals/_hold_drills` (drills, time
  held, steadiness = holds not let down, longest clean run, a steadiness chart); period filter applies,
  gun/pellet don't. NOT in the printed journal report. Nothing fires: the text says unloaded, no trigger.
  **Cues are spoken in the user's Kokoro voice** (the one PICKED in Settings, `Voice.picked` - NOT `Voice.for`, which a personality overrides with its own: Katey is Nicole, so the picker looked broken): the pieces
  raise / hold / lower / rest / three / two / one / done are `voicelines.HOLD_DRILL` (in `pieces()`, so they are
  EXPORTED to `web/public/voice-pieces/<voice>/` for all 19 voices, in git; `HoldDrill::CUES` mirrors it, spec-
  checked, and a spec fails if any voice's file is missing: re-run `voice/.venv/bin/python speak.py export
  --all`). The page gets each cue's URL (`Voice.piece_url`), fetches and decodes them all before the first hold
  (CUE_LOAD_S 4), and plays them through WebAudio after the tone; the last 3 s of a rest are counted aloud. A cue
  that did not load falls back to `speechSynthesis`. A new cue word needs the export again.
  The Journal's Sessions table lists hold drills as dated rows among the sessions (`Journal#session_rows`; left
  out when a kind / gun / pellet / exercise filter is on, since a drill has none of those).
  Specs: models/hold_drill, requests/hold_drills, system/hold_drill (real 3 s timers).

Not built yet: see "Where we left off" for the agreed order.

## Announcer personalities: Katey (2026-11-14)

A personality = a VOICE + a large BANK OF LINES it picks from. One so far:
**Katey**, designed by the shooter one question at a time: a MEAN GIRL, the
high-school queen bee as in the movie (in spirit; no quotes or names from it;
was a flirty goth Instagram girl until 2026-11-14) in Nicole's voice
(af_nicole), with a bit of goth edge now and then. Her rules are at the top of
`engine/voice/personalities/katey.py`; the shooter's tone calls stand (don't
soften her lines): mean is fine AS LONG AS IT'S FUNNY, very light flirting,
swearing sometimes, NEVER anything near suicide or self-harm, never the 565
goal, no pet names, no time of day.

- **The bank:** `personalities/katey_seed.txt` (lines the shooter approved one
  by one + the rejected ones with why: the style guide) and `katey_bank/*.txt`,
  ~2,300 lines, one per line, `situation | line`. Situations: the shot's step
  (inner, ten, s95, s90, eight, seven, awful = 6 or worse; the steps of
  engine/directions.json), moments (tens_streak, nine_run, drop_after_run,
  flyer, `tip <direction>` = a real tip for a right-handed shooter after three
  the same way), card_done (+ `card_done better` / `best today` / `not best`,
  said only when true), series_done, new card please, halfway, last series,
  match_done, session_end, sighter, penalties, diagnostic flags, and the
  engine's lines (ready, card off, new card...). Placeholders {n} {total}
  {shots} {avg} {best}. A new bank's review = a ~25-line sample (the shooter
  doesn't skim the whole bank).
- **What she says** (`PersonalityAnnouncer`, `PersonalityBank`): after a shot,
  the SCORE AND DIRECTION as the standard announcer says them (ring only below
  10; always right), then her line: the moment if there is one (Commentary's
  rules + a bad shot after 5+ in the nine; ~5% of real shots), else one for the
  shot's step only 5% of the time and never within 3 shots of her last remark
  (`PLAIN_RATE` / `PLAIN_GAP`; the shooter, 2026-11-17: she spoke after EVERY
  shot, "much too chatty"); every
  10 shots the card total her way (+ "new card please" in practice); flags in
  diagnostic mode; penalties say why and "zero". The engine's SHOT announcement
  is HELD until the shot event (else played after HOLD_S 4 s); engine lines hers
  else standard; the RANGE OFFICER stays standard; chatty mode SKIPPED (she
  covers it); session / match end hers, in line. Never the same line twice in a
  session until a situation runs out (in process). Shorter pauses
  (`GAPS` 0.3 / 0.15 s) and `supersede: "shot"` (a newer shot line drops an older
  one still waiting), so she is never more than a line behind.
- **Voice pieces are rendered ahead and IN GIT**: `PersonalityBank.pieces` =
  every piece with numbers filled in (streaks in words, card totals 50-100,
  shots 1-150, averages 5.0-10.9; 6,336 pieces) -> `bin/rails
  voices:personality_list ID=katey` (writes public/voice-pieces/personality-katey.txt)
  -> `speak.py export --personality katey --voice af_nicole`; a plain export
  keeps them. A match's totals (hundreds) and the halfway total render on
  first use (1-5 s, once).
- **Web:** `Personality` (mirrors personalities/*.py, spec-checked; ready =
  bank + voices here), `users.personality`, Settings > Announcer voice >
  **Personalities** (None / Katey). `Voice.for` = the personality's voice; the
  voice grid still shows the user's own. Specs check every situation exists,
  the characters, the placeholders, no goal and nothing near suicide.
- **Tried first and dropped (2026-11-14):** a small local language model (Llama
  3.2 3B, LoRA, writing each line live). It mostly recombined its material, took
  0.7-3 s a line, and anything it wrote went out unchecked by the shooter; the bank
  is instant and every line can be vetoed. In git history (`talk.py`).

## Announcer voice: Kokoro (2026-11)

The shooter rejected the Mac voices (incl. Premium) for **Kokoro** (kokoro-onnx,
Apache-2.0): 19 of its 28 English voices (the shooter dropped Jessica, Kore, River, Echo, Eric, Liam, Onyx, Puck and Lewis on 2026-11-12), each USER picks theirs.

Built and committed:
- `engine/voicelines.py` (pure Python, shared): `VOICES` (19 ids), `split(text)`
  -> sentences -> pieces, `pieces()` = every piece the engine can say (~300:
  "shot 1".."shot 60", "0.0".."10.9", direction phrases, flags, fixed lines,
  "that's N", the range officer's commands from `course.phrases()`),
  `SENTENCE_GAP_S` 0.55 / `COMMA_GAP_S` 0.25. **The shooter wants clear PAUSES
  between statements** (run-together phrases are hard to take in while shooting):
  each piece is rendered alone and joined with real silence, never one long text.
- **Wording the shooter chose (2026-11-11), by ear:** a single word rendered as
  its own piece sounds wrong ("check.", "low."), so: no spoken "check" on a
  flagged shot (the check TONE marks it; score first, then why: "shot 4. 9.0,
  shot a touch low. line call"), and the direction is ONE piece with how far out.
  **2026-11-14, the shooter: many more steps and ways to say each:** 7 steps by
  the DECIMAL score (ring units, so pistol and rifle match) - 10.x not inner
  ("just", "a hair", "a whisker"...), 9.5-9.9 ("a touch", "nudged"...), 9.0-9.4
  ("slightly", "a shade"...), 8 ("shot low", "drifted"...), 7 ("a good bit",
  "quite"...), 6 ("well", "a long way"...), 5 or worse ("way", "miles"...) - six
  phrasings each, never the same one twice running in a step. ONE file,
  `engine/directions.json`, read by the engine (`voicelines.spoken_direction`)
  AND the web app (`Announcement.spoken_direction`, shots plotted by hand); a
  spec runs the engine to check both pick from the same step. 337 pieces; a new
  phrase needs `speak.py export --all` (Nicole's are in git; the other 18
  voices render them on first use until exported). Inner ten stays "center, inner ten". End of card: "that's 10. new card please"
  (not "10 shots, change the card"). When Rails takes over the announcement
  (below), it must build the same text.
- `engine/voice/`: own **Python 3.13** venv (Kokoro's onnxruntime/scipy have no
  Python 3.15 builds; the engine venv is 3.15). `brew install python@3.13 &&
  engine/voice/setup.sh` (venv + ~350 MB model, both gitignored with `cache/`).
  `speak.py serve|prewarm|sample|samples|say|list`; pieces cached per voice in
  `cache/<voice>/pieces/*.wav` (~1.3 s a piece on the old laptop; the 2026-11-11
  laptop rendered all 28 samples in ~2 min). The cache is keyed by the piece's
  TEXT: any wording change needs the samples rebuilt (`rm cache/*/sample.wav &&
  speak.py samples`); stale pieces are just unused.
- **The BROWSER plays the announcements** (2026-11-12, built): web-started
  sessions run the engine with `--announce web` (no `--voice`): `say()` in
  `phase1.py` takes (phrase, diagnostic) parts and, instead of speaking, emits
  an `announce` event - sentences of voicelines pieces, each marked
  `diagnostic`, `kind` / `plain_kind` (tone with / without the diagnostic
  parts; null = silent then), the gaps (docs/engine-events.md). RO pacing uses
  `_WebSpeech` (an estimated end; the engine can't hear the browser).
  `Announcement` (Rails) drops diagnostic sentences unless
  `users.diagnostic_announcements` (Settings, "What the announcer says"; off by
  default) and Turbo-APPENDS it to `#announcements`; `announcement_controller.js`
  hands it to `announcer_controller.js` (`AnnouncerComponent`, the Sound button
  beside Stop - outside every broadcast part; ON BY DEFAULT, turned off it is
  remembered per device in localStorage; browsers play only after a tap or key
  press on the page - arriving via the app's own Start usually counts (Turbo keeps
  the document), else "Tap anywhere for sound" and the first tap/key anywhere
  starts it, keeping only the latest announcement meanwhile): one at a time, a
  WebAudio tone (made in JS - no Apple sound files in a public repo; none for
  "ro"), then each piece fetched from `GET /voices/:id/piece?text=` and
  scheduled gap-exact. No Kokoro on the server -> the browser's own voice.
  Terminal runs (`--announce local`, default) still speak through `_announce`
  / `KokoroVoice` / `say`, ALL parts.
- **Diagnostic mode** (the shooter: "only the shot number, the score and
  direction"): OFF says lead + score + direction (+ inner ten), the match facts
  (sighter, "out of time, scores zero") and the end of card; ON adds line call,
  ring uncertain, overlaps a hole, rough hole, found without a sound, view
  moving, geometry warning. Every other line (ready, card off, new card, not
  scored, camera lost, the RO) is always said.
- **Known pieces are IN GIT; anything new is rendered on first use** (the
  shooter, 2026-11-12: generate what we KNOW we need ahead, like the samples).
  `speak.py export --all` renders every `voicelines.pieces()` (~300: numbers,
  "shot N", directions, flags, fixed lines, the RO's commands) for all 19 voices
  as 32 kbps AAC into **`web/public/voice-pieces/<voice>/<slug>.m4a`** (DONE
  2026-11-12: 298 pieces x 19 voices = 5,662 files, 65 MB (28 voices took ~2 h on the old
  laptop); re-run after a wording change: only new pieces render, pieces no
  longer said are removed). Without Kokoro on a machine, an announcement whose
  pieces are all exported still plays in the voice (`Announcement#payload`
  `kokoro`); only then does the browser's own voice stand in. `Voice.piece_url` points the browser at
  that static file; a piece outside the set (future personality lines) goes to
  `GET /voices/:id/piece` -> `Voice.piece!` -> `speak.py piece` (~1-5 s once,
  then cached in `web/storage/voices/`, gitignored). `Voice.prewarm!` at session
  start renders only what is neither exported nor cached. Personalities plan:
  pick variations only among pieces already available, render the rest in the
  background, so the announcer never waits.
- **Chatty mode = live COMMENTARY** (2026-11-12, the shooter's design; WRITTEN
  RULES with many phrasings, not AI): `users.chatty` (Settings, and the range
  screen's "💬 Chatty / Quiet" button - a JSON PATCH, no page load, since a load
  turns Sound off). `Commentary` (Rails) runs after each engine event
  (`EngineEvent#apply!` -> `Commentary.after_event`), competition shots only,
  scored as the session is:
  after a shot AT MOST ONE remark, in priority order - 3+ tens in a row, 5 or 10
  in a row in the nine or better, three in a row on one side (+ advice), a flyer
  (> 2.5x mean radius from the group), a 7 or worse, an inner ten; every 10
  shots a SUMMARY (card / series total, best today or personal best or up/down
  on the last);
  a match also "halfway" + total at 30 and "last series" at 50; when the RO's
  phase is "done", the MATCH SUMMARY (final score, best series).
  A PRACTICE session's end (`session_ended`, no course) ALWAYS gets a spoken
  SUMMARY, chatty or not (2026-11-13, the shooter asked): "that's the session.
  shots today, 34. average, 9.2. best card, 94" (best card only with 2+ full
  cards; whole rings for pistol). `EngineEvent#apply!` delivers it BEFORE the
  broadcast's Turbo refresh, so the range screen holds the reload until it is
  said (sent after, the page could reload first and lose it).
  The JOURNAL GOAL (565) IS NEVER SPOKEN - no pace, no "short of" (the shooter,
  2026-11-12: it is so far off that hearing the gap is demoralizing; the
  journal page still shows it). Lines: `config/commentary/default.yml` (a
  PERSONALITY = another file like it; `say` never repeats the last phrasing,
  via Rails.cache). Delivered as an Announcement of kind "chat" (no tone).
  `Commentary.pieces(user)` = every line with numbers filled in, pre-rendered at
  session start (`Voice.prewarm!(extra:)` -> `speak.py prewarm --extra FILE`).
  IN THE GIT EXPORT for af_bella, af_nicole, af_heart and am_michael (2026-11-12, the shooter's picks):
  `bin/rails voices:chatty_list` writes the list (default goal, 565) to
  `web/public/voice-pieces/chatty.txt`; `speak.py export --chatty --voice V`
  renders it; a plain `export` never removes a piece on that list. A user goal
  other than 565 renders its few goal pieces on first use. The page's end-of-session Turbo refresh WAITS until
  the announcer is idle (`turbo:before-stream-render`), so the match summary
  isn't cut off - and ALWAYS waits 1.5 s first (`REFRESH_GRACE_S`): the dev
  server's async cable adapter delivered the refresh BEFORE the summary sent
  ahead of it (2026-11-13, session 10: no recap heard; spec/system/announcer_spec
  reproduces it). Verified: spec/models/commentary_spec.rb, a real demo run.
  Not yet: personalities to choose from; qualifying-place remarks (needs other
  shooters' scores).
- **The 19 picker samples ARE in git**: `web/public/voice-samples/<voice>.m4a`
  (32 kbps AAC via macOS `afconvert`, 1.6 MB total; the shooter chose 32 kbps by
  ear), so a fresh clone can audition every voice without Kokoro.
  `speak.py samples` rebuilds them (and `SPOTTER_VOICE_SAMPLES`). Measured: all
  ~300 pieces x 28 voices would be ~370 MB as WAV, ~71 MB as 32 kbps AAC.
- Web: `users.voice`, `Voice` model (mirrors VOICES; `voice_spec` checks they
  match), Settings "Announcer voice" picker (`VoicePickerComponent`).
- Verified 2026-11-12: real engine + dev server (`spotter:demo`): 33 announce
  events accepted; real Chrome (spec/system/announcer_spec.rb): Sound on ->
  pieces fetched, decoded, played in order. Heard by the shooter on the rig (reported 2026-11-14).
- Open: the `--speaker` mic mute assumed the engine plays the sound; with the
  browser it can't know (off by default: earbuds).

## Deployment direction: Pi = camera, laptop = everything else (2026-11)

The shooter has a **Raspberry Pi 3** and shoots alone. Decided: the Pi at the
target ONLY streams the camera (the Kiyo, a C920 since 2026-11-23; MJPEG over Wi-Fi; `ustreamer` on the Pi, which
forwards the camera's own MJPEG without re-encoding); the laptop at the firing
line runs the engine and the web app. Reasons: a Pi 3 cannot run the engine
(geometry fit ~0.25 s/frame on the laptop, likely 10-20x slower on a Pi 3, and the
2 s camera check would not keep up), and a Pi 5 needs 5 V / 5 A, which ordinary
power banks and tool-battery USB adapters do not provide (USB-PD caps 5 V at
3 A). A Pi 3 runs off any power bank.

- `--device` takes a camera index OR a stream URL (`target0.parse_device`).
  `_LiveCamera` reports "camera connection LOST" after 3 s without frames and
  reopens every 2 s; `grab` raises `CameraLost` meanwhile. `--auto` keeps its
  baseline through an outage (a shot fired meanwhile is found by the camera
  check once frames return) and says "camera connection lost" at most once a
  minute.
- `engine/camstream.py` serves a local camera as MJPEG, to test the stream path
  on the laptop without a Pi. Python's HTTPServer looks up the host's FQDN on
  bind, which HUNG on macOS: `Server.server_bind` skips it.
- **JPEG compression does not affect scoring:** re-scoring six real shots from
  JPEG frames, quality 95/85/75 kept every score; positions moved <= 0.02 mm.
  1080p at JPEG q95 and 15 fps measured ~32 Mbit/s - too much for a Pi 3's
  2.4 GHz Wi-Fi (~20-40 Mbit/s real); lower fps or quality on the Pi.
- Sound trigger options with the Kiyo's mic now at the target: (1) the laptop
  mic at the firing line hears the GUN (loud, 1 m away; other shooters' guns are
  rejected by the no-new-hole check), (2) run `audio.py` on the Pi and send only
  triggers, (3) camera-only (2-4 s per shot). Start with (1); thresholds were
  tuned on the Kiyo hearing impacts and must be re-measured (`listen --mic`).
- **The Mac Studio runs everything; the laptop is just a browser** (2026-11-12,
  the shooter's call: the MacBook Neo felt slow). The Studio ("Sussudio",
  M1 Max, 64 GB) is WIRED, so the Pi's frames cross Wi-Fi once, not twice.
  `web/.env` (gitignored, this machine only) sets `SPOTTER_BIND=0.0.0.0`, which
  `Procfile.dev` passes to `rails server -b`; development.rb allows `.local`
  hosts and Action Cable origins from `.local` names and IPs (without that the
  page loads but nothing updates live and the announcer is silent). Range screen:
  `http://Sussudio.local` on the laptop (ports 80 / 443 since 2026-11-23: `PORT` and
  `SPOTTER_HTTPS_PORT` in the Studio's `web/.env`; https links drop `:443`, `SpotterHttps`). Installing as an app needs HTTPS
  off localhost, so not from the laptop. The Studio is too far from the firing
  line for a mic: sessions run CAMERA ONLY until the laptop can send the trigger.
  **BUILT 2026-11-13: the BROWSER as the trigger** (the shooter's idea): session 8
  ran with the Studio Display mic and ALL 60 shots were camera-found - it heard
  them at +50.7..+56.6 dB (276-330 ms) against TRIGGER_DB 62, and a sound check
  remembered from when the trigger was +45 hid it. Now the wizard offers "This
  device's microphone" FIRST: the range screen's browser (the laptop at the
  firing line) listens with `lib/shot_listener.js` - engine/audio.py's
  EventDetector ported line for line into an AudioWorklet (echo cancellation /
  noise suppression / AGC OFF; wake lock while listening) - and posts every sound
  within NEAR_DB (12) of the trigger to `POST /practice/:id/trigger` ->
  `EngineRunner.trigger!` -> the engine's live view `POST /trigger` (session token
  in X-Spotter-Token) -> `--mic browser`'s queue, through the SAME rule as a local
  mic (too quiet / too short / echo / paused; near misses logged "(browser)"). The
  browser sends `ago_ms` (since the sound BEGAN), so the two clocks never need to
  agree. The wizard's sound check runs in the page too (`BrowserListenComponent`,
  `SessionSetupController#heard` remembers it). `SoundTrigger` (Ruby) = the
  engine's TRIGGER_DB/MS, spec-pinned to phase1.py. A remembered sound check now
  counts only at TODAY's trigger level (`User#sound_checked?`).
  VERIFIED: the JS detector on the real shot recording and a synthetic one gives
  the engine's events EXACTLY (times, dB to 0.1, ms) - `spec/system/
  shot_listener_spec.rb` pins it (OfflineAudioContext; Chrome's
  --use-file-for-fake-audio-capture gave silence, its fake beep device works and
  drives `spec/system/browser_mic_spec.rb`); the engine scored a relayed trigger
  on the demo card (9.6 = shot 045) with the camera check slowed to 30 s; wrong
  token 403. NOT yet tried at the real firing line: the browser's levels for the
  laptop mic may differ from sounddevice's (+67..+74 measured) - the sound check
  shows them.
  **HTTPS is needed for a page to use the mic** (off localhost): `bin/rails
  spotter:tls` makes a local CA + server cert (Ruby OpenSSL, in
  `web/storage/tls`, gitignored; re-run keeps the CA) and Puma serves https on
  SPOTTER_HTTPS_PORT (3443) beside http 3000 IN THE SAME PROCESS (the dev cable
  adapter is async: a second process would get no live updates). `bin/dev` now
  runs PUMA DIRECTLY (Procfile.dev): `rails server -b` replaced every bind in
  puma.rb, the https one with it; `SPOTTER_LOG_TO_STDOUT` keeps the log in the
  terminal. Trust `spotter-ca.pem` once on the laptop; sign in again on https
  (separate cookies). Also unblocks installing the range screen as an app.
  **Session 10 (2026-11-13, first real browser-trigger session): ~35 heard, 35
  camera-found.** Three causes, all fixed the same day: (1) 7 shots read
  +58..+62 in the browser, under the fixed +62 -> the TRIGGER LEVEL IS PER MIC
  (`SoundTrigger.level`, `users.trigger_levels`), set in the sound check
  (`TriggerLevelComponent`; the browser check re-judges what it heard at once),
  recorded per session (`practice_sessions.trigger_db`) and passed to the engine
  as `--trigger-db` and to the range screen's browser; (2) 8 shots were "echo of
  last shot" after a sound that found NO hole -> only a SCORED shot opens the 2 s
  echo window now (`last_trig` set after `score_now` succeeds; reproduced and
  fixed with the real engine); (3) 20 shots fell in stretches of minutes with no
  sound from the browser at all - the shooter was on other pages (leaving the
  range screen stops its mic AND announcer) -> the live range screen deletes
  shots and earlier cards IN PLACE (Delete + the confirm modal, answered with a
  Turbo Stream toast, `ApplicationController#render_toast`; the live broadcast
  redraws), and opens a shot's / card's page in a NEW TAB. 23 sounds found no
  hole (14 in the first two minutes): harmless.
  **Session 11 (2026-11-14): 40 heard, 20 camera-found** - the browser mic's
  trigger was +70 (set in that day's sound check, test shot +75.7) and heard
  shots read +70..+79, so +70 was the BOTTOM EDGE: 15 of the 20 were heard as
  shot-shaped sounds (310-400 ms) at +62..+70, "too quiet"; 2 loudest +59/+61; 3
  had no sound reach the engine at all (page hidden?). Replayed against that
  log: +62 would have caught 15 of 17 with 3 false triggers in 55 min (harmless:
  no new hole -> ignored, baseline kept; two were 886/984 ms, longer than any
  shot). Levels move between days/placements (session 10: +58..+62 missed at
  +62), so set the level LOW, near the quietest real shot - a false trigger
  costs nothing.
  **Later option: the trigger from the camera's mic ON THE PI** (measured with
  the Kiyo's; the C920 has one too, untested). It hears
  IMPACTS at the target (the hole exists when it sounds; no coughs, cocking
  clicks or announcer) - the original +45 dB / 180 ms tuning. Plan: a Pi service
  (like spotter-camera) streaming raw PCM from `arecord` to whoever connects; the
  engine takes `--mic tcp://spotter.local:8081` into the same EventDetector
  (shot --auto, listen, the wizard's sound check); trigger level by source (45 at
  the target, 62 at the firing line), re-measured through the Pi first. First
  step on the Pi: `arecord -l` and a 5 s test recording with taps on the trap.
- **The Pi stream is SET UP (2026-11-12, `pi/README.md`):** Pi 3 hostname
  `spotter`, `spotter-camera.service` runs ustreamer on boot; the app's camera
  step takes `http://spotter.local:8080/stream`. Measured 1080p MJPEG at 7-8 fps,
  ~22.5 Mbit/s. Focus LOCKED at 187 (swept); exposure / WB / sharpness stay AUTO
  (manual exposure is broken on the Kiyo - see pi/README.md); trigger = the laptop's
  mic (gun). Jitter with this: ~1 um centre, ~2-3 um scale.
  **The Kiyo BROKE (2026-11-23): the Pi now streams a Logitech C920.** It came up
  on AUTOFOCUS (sharpness 16 vs 118 tuned): ustreamer reopened the new camera
  itself, so the service's start-up settings never ran, and a C920 forgets its
  settings without power. Now ANY camera is set up the same way (pi/README.md):
  `pi/install.sh` on the Pi, then `engine/camtune.py --pi USER@spotter.local`
  from the laptop with a clean card up - sweeps focus (coarse, then fine; picks
  the best EDGE FIT among the >= 80%-sharpest), exposure (longest that clips
  nothing, capped at 70% of the stream's frame time), gain (until the paper reads
  ~200), locks white balance, benches against the automatics, and writes a
  PROFILE `pi/cameras/<vendor>-<product>.conf` (commit it) that it also puts in
  the Pi's `/etc/spotter/cameras/`. `spotter-camera-controls` applies the profile
  matching the camera's USB id after every stream start AND every plug-in (udev).
  C920 on this rig: focus 30, exposure 700, gain 64, WB ~5000: edge 0.06 px,
  rings 0.078 mm, geometry noise 0.0031 mm (automatics 0.26 / 0.102 / 0.0060).
  Gotchas: one plain ssh per control (a ControlMaster's background master held
  captured pipes and hung a restore); the Pi's address is resolved ONCE (macOS
  mDNS took 5-30 s per lookup at times); a run that loses the card (the light
  went off mid-run) stops, writes no profile and restores the camera. `bench`'s
  numbers are `phase1.bench_stats` (shared). NOT yet: a real shot on the C920;
  the wizard offering to tune an untuned camera.
- Still to do on the Pi: measure the latency from the Pi 3.

## Domain facts (verified against a physical card)

Ring diameters follow `d(n) = d10 + (10 - n) * step_d`.

| | 10m Air Pistol | 10m Air Rifle |
|---|---|---|
| 10-ring | 11.5 mm | 0.5 mm |
| step (DIAMETER) | **16 mm** | 5 mm |
| black aiming mark | ring **7** = 59.5 mm | ring **4** = 30.5 mm |
| outer ring 1 | 155.5 mm | 45.5 mm |
| decimal step (radius) | 0.80 mm | 0.25 mm |
| card | 170 mm | 80 mm |

Air pistol steps **16 mm in diameter, not 8**. Getting this wrong puts the
black mark at ring 4 and the outer ring at 83.5 mm, and the ring overlay then
visibly fails on a real card. The rifle table reproduces freETarget's
`AirRifle.cs` exactly, which is the cross-check.

Decimal scoring is **piecewise**: outside the 10-ring each ring divides into
ten bands of `step_radius/10`; inside the 10-ring the disc divides into ten
bands so dead centre reads 10.9. Treating the 10-ring as just another annulus
gives a maximum of 10.7 and is wrong.

Scoring uses the hole EDGE nearest the centre (`r_edge = r - pellet/2`),
because ISSF awards the higher value when the hole touches the line.

## Gotchas that cost real time

**Detector (`target0.detect_holes`)**
- Plain Otsu fails on a real target: paper is brighter than the black bull, so
  "brighter than average" selects the paper and its grain fragments into ~55
  false blobs. Use the white **top-hat** (SE ~3x hole width) plus a roundness
  filter.
- Gaussian blur must be **scaled to the hole** (`sigma = hole_px/8`). Paper
  grain is 1-3 px, a hole is ~28 px. With too little blur the morphological
  opening tracks the grain minimum, the top-hat reads large everywhere, and the
  noise-based threshold explodes past 255 and finds nothing.
- Threshold is `median + 5*MAD` of the top-hat. Never use a fraction of the
  global max: one bright artefact elsewhere drags the floor above the hole's
  own peak and erodes it to a tiny core.
- Blur inflates blob areas, so the overlap "% of a full hole" reference must be
  measured from a real baseline hole, not computed from pellet diameter.

**Geometry (`geometry.py`)**
- `flatten_illumination` is mandatory before thresholding. A 68-level lighting
  gradient made Otsu merge a dim corner with the bull into one blob covering
  27.8% of frame at circularity 0.249.
- **A dark surround that RINGS the whole card is not the aiming mark**
  (2026-11-12, the Pi rig): its outer contour encloses the card, so it passed
  the fill and roundness tests, and as the largest dark region it won whenever
  its hull had 5+ points - a few pixels in a corner decided between a perfect
  fit and none. `find_target_frame` now rejects any region touching the
  picture's edge (a clipped mark could not be fitted anyway); selftest
  `test_dark_surround` reproduces it (fails without the rule, 64 px off).
- `refine_bull_ellipse` search window must be **0.85-1.15x** the bull radius.
  The printed white rings INSIDE the black (ring 8 sits at ~0.73 of the bull
  radius) will capture the rays if you search further in — that produced a
  38 px RMS garbage fit.
- A downscaled solve returns edge RMS in **downscaled pixels**. Divide by the
  scale factor or the focus check is silently too lenient.
- Scaling a downscaled solve back up must use `TargetFrame.scaled(k)`, which
  applies cv2.resize's pixel-CENTRE convention (`new = (old+0.5)k - 0.5`).
  Plain multiplication shifted everything ~0.7 px.
- The aiming mark alone **cannot** reveal perspective: a circle in perspective
  images as an exact ellipse, but its centre is not the ellipse's centre. At
  37 deg the ellipse model put the 10-ring ~1.8 mm off and ring 1 ~9 mm off.
  Only the concentric ring lines fix it.
- **Lens distortion is real on the Kiyo** (k1 ~ -0.19, k2 ~ +0.29). A
  homography alone left a ring-by-ring curve of -0.4 to +0.5 mm. That also
  means the old square-on rig carried uncorrected error at the outer rings.
- `fit_perspective` adds rings outward from the aiming mark in stages and only
  frees k1/k2 once every ring is in; the starting ellipse model is too far out
  at ring 1 to search there directly.
- **Card flatness matters off-axis.** A bump of height h shifts by ~h*tan(view
  angle). The real card left smooth +-0.4 mm residual patches shared by
  neighbouring rings (random part only 0.034 mm). `locate` warns when a ring's
  mean residual exceeds 0.1 mm. Mount the card flat.

**Registration (`shot`)**
- Before/after frames are registered through the target via
  `geometry.register` (dense remap: after-px -> mm -> before-px) before
  differencing. Without it, camera movement turns every printed ring line into
  a bright edge. A real run produced **55 phantom shots**. A 3x3 warp cannot
  express lens distortion, which is why this is a remap, not warpAffine.
- The difference is `geometry.new_light`: after minus a 5x5 MAX-filtered
  registered before. A plain difference lit every printed line and numeral
  (frames differ in sharpness/scale - autofocus is unlockable on macOS), gave
  up to 114 regions per shot, and LOST holes on the aiming-mark edge or a ring
  line by merging them with the line residue. 2026-11 series of 5 real shots:
  plain 3/5 rings matched the shooter's call, max-filter 5/5.
- Diagnostic: evenly spaced detections at constant x or y, **exactly one ring
  apart** (8 mm for pistol), always means registration error, never shots.
- Do not set `min_circularity=0` to let overlap crescents through. It disables
  the filter entirely and floods the results.

**Audio trigger (`shot --auto`)**
- The mic only says WHEN; vision says WHERE. This is not the rejected acoustic
  approach, which needed sub-microsecond timing for position.
- Measured 2026-11 (Kiyo mic, metal trap): shots clip at ~0 dBFS, +59 to +65 dB
  over the room floor, ringing 280-370 ms; a faint secondary sound follows
  ~0.7 s later. Loudest non-shot +43 dB. Defaults: trigger >= +52 dB and
  >= 100 ms, capture 1.0 s after impact, 2 s echo window.
- A trigger with no new hole is ignored AND the baseline is kept, so a missed
  hole can never be silently absorbed into the baseline.
- `shot --auto` announces each result (macOS `afplay` + `say`): Glass +
  spoken score = ok; Sosumi + "check shot N, <reason>" = flagged; Basso +
  "shot not scored" = failed. `--no-speak` turns it off. Through a laptop
  speaker near the Kiyo, Basso measured +52.6 dB (over a shot); `--speaker`
  ignores the mic while an announcement plays. Default is OFF (earbuds).
  "not scored" is spoken at most once per 10 s as a loop backstop.
- **The camera is a second trigger** (2026-11: one real shot made no sound
  trigger; the next comparison held two holes and `--expect 1` dropped one).
  Every `--watch` s the camera compares the card with the baseline; a
  hole-sized new region (peak >= 40, area >= half a pellet) still there on the
  next check is scored and announced "found without a sound". Sounds within
  12 dB of the trigger threshold are always printed, so a quiet miss is
  visible next time.
- **Movement guard** (2026-11 phantom: a magnet's clang while the shooter -
  caught in the baseline - mounted the card). `_scene_moving` = >1% of the
  card bbox changed beyond everything nearby, BOTH directions (a plain
  |difference| counted shifted printed lines as movement, and the resulting
  re-baseline SWALLOWED a real hole). A capture whose view changed that much
  is not scored; after movement, once still for two checks, a fresh baseline
  is taken - but only after checking the old baseline for a new hole first.
- **Every BASELINE is verified** (2026-11-12, camera moved BELOW the card, ~30 deg,
  looking up: the baseline taken as a card went up fitted badly - inner rings
  drawn low and squashed for the whole card, on the live view and in the camera
  check - while frames a moment later fitted all 10 rings to 0.08 mm). `baseline()`
  in `_shot_auto` (session start, after movement, card back, re-find) tries up to
  5 frames and keeps the first `_fit_ok` one (perspective model, <= 0.4 mm,
  >= 1000 ring points; set on all 328 saved frames: genuine <= 0.32 mm from >=
  3071 points, misfits 0-132 points / no perspective), else the best. After a
  shot, an after frame that fits poorly also uses the baseline's geometry.
- **"⏸ Pause" / "▶ Resume" scoring** (range screen, 2026-11-13; the shooter: change
  cards without false shots): `EngineRunner.pause!` -> SIGTSTP, `resume_scoring!` ->
  SIGCONT (status `paused` / `resuming`, set at once and broadcast; the engine
  confirms with a `paused` event). Paused = sounds "ignored: paused", NO camera
  checks. Resume = a fresh verified baseline + `_same_card`: same card (or no
  holes yet) -> a hole against the OLD baseline is scored first (fired before
  or during the pause - else the new baseline would swallow it), then "same card,
  ready"; else "new card, ready"; no card in view -> "card off" and the card-back
  flow. Button only for an engine whose log says "pause scoring: SIGTSTP" (an older
  one would be SUSPENDED). Ctrl+Z in a terminal run pauses too. Header labels are
  short ("⌖ Re-find", "■ Stop") so it fits the 1322x729 layout spec. Verified on the
  demo card through camstream: hole shown while paused -> nothing scored; resume
  -> scored 6.5 (= demo shot 044).
- **"⌖ Re-find target"** (range screen, beside Stop; the shooter bumps the camera
  sometimes): `EngineRunner.refind!` -> SIGUSR2 -> the engine takes a new verified
  baseline from the card as it sits now and says "ready". Only sent to an engine
  whose log says "re-find target: SIGUSR2" (an older one DIES of SIGUSR2). A shot
  fired since the last baseline and not yet scored would be absorbed - between
  shots only.
- **A hole on the aiming mark's RIM can misfit the after frame** (2026-11-12:
  two shots ~27 mm out, the black ends at 29.75): the after frame solved 63-69 mm
  off at ~-88% scale, the frames then read 45% "changed", the movement guard
  rejected the shot ("not scored, view moving") and the camera check scored it
  seconds later - the shooter heard "not scored", a pause, then the score.
  `score_now` now checks `_same_view(tf_after, tf_baseline)` (15 mm / 15%; all
  144 real pairs differ by <= 4.2 mm / 4%) and on a misfit uses the BASELINE's
  geometry (the camera can't move in a second; real movement still shows under
  it) - both shots then scored within 0.1 mm of the later scores. The camera
  check's own `locate` is unchanged (a misfit there must repeat twice to count).
- `_scene_moving` is measured INSIDE RING 1 only: the card's outer edge is
  beyond the fitted rings, its registration is an extrapolation that shifts
  2-3 px between frames minutes apart, and the outline alone read 2.1%
  "changed" on a still scene - enough to reject a real shot. Real shot pairs
  read 0.10-0.46% against the 1% limit. A movement rejection is announced and
  its frames saved; it is never silent.
- Ctrl+C runs a FINAL CHECK for an unscored hole (waits up to ~6 s for a still
  view): the last shot of a session has no later check to catch a missed
  sound (2026-11: the 10th shot of a string was lost this way).
- Sound misses EXPLAINED (2026-11 output): the announcement mute stamped an
  announcement's end lazily, at the next sound - so the next SHOT was
  "ignored: own announcement" (7 shots in one string; the camera net rescued
  most). Fixed (`_track_announcements` every loop pass), and the mute is now
  OFF unless `--speaker` (the shooter uses earbuds). Shots also ran as quiet
  as +48.5 dB: trigger is now >= +45 dB AND >= 180 ms (shots 204-370 ms;
  card-change / magnet sounds at most 160 ms).
- A re-baseline after movement must not proceed when the hole it found could
  not be scored (that swallowed the 10th shot); it keeps the old baseline for
  up to 3 tries, then warns.
- **Camera-found shots in ~1.9 s (was ~3.2; 2026-11-12):** a QUIET check (card
  on, nothing moving) reuses the baseline's fit - no re-fit, no registration
  (~0.4 s, was ~0.8). A new hole seen there is scored from a frame taken at least
  `SECOND_LOOK_S` (0.5 s) later with a FULL fit: that is the second sighting (a
  0.3 s hole-like flash scored nothing - tested). Nothing found -> the spot is a
  "ghost" until the baseline changes, so a false alarm can't repeat. Anything
  unusual takes the full check on the same frame; its confirmed hole is scored
  from the frame that confirmed it. Card off / new card verified unchanged.
  **`engine/speedtest.py`** times every step on synthetic cards (no camera):
  `--stream URL`, `--sustain 120` (does the machine slow as it heats?), `--save`,
  `--compare A.json B.json`. Studio: fit 0.33 s, quiet check 0.39 s, camera-found
  shot 1.84 s, heard shot 2.13 s (the 1 s settle now dominates heard shots).
- **Card changes are detected** in `--auto`: every `--watch` s (1; was 2 until 2026-11-12, one new frame per check) between
  shots it checks the target is in view. Gone for 2 checks = "card off"; back
  for 2 checks = new baseline, and `_same_card` decides new vs same card by
  whether the earlier holes (bright through the diffuser) are still at their
  positions - new card clears the earlier-hole list used by the overlap check.
  Validated on saved frames: same card / same card pre-holes / different card.
- **The laptop mic at the firing line (the Pi setup, 2026-11-12)** hears the GUN:
  20 shots +67 to +74 dB; cocking, loading and coughs +46 to +57 (all ">= 180 ms"
  enough to pass), other sounds to +59.7, a card change +63.6. `TRIGGER_DB` is
  now **62** (was 45, for the Kiyo hearing impacts as quiet as +48.5 - use
  `--trigger-db 45` with that mic). "Not scored" is NEVER SPOKEN any more (the
  shooter: false triggers made it annoying); still logged and reported.
- **Heard shots are LOOKED AT UNTIL FOUND (2026-11-13):** on the WIRED Studio the
  Pi's frames arrive ~8 ms after capture (median; X-Timestamp vs arrival, clocks
  within 4 ms) and OpenCV's MJPEG reader adds nothing (measured with a numbered
  local stream) - the 0.2-1.6 s lag below was the LAPTOP over Wi-Fi. Session 10
  (sound to score): 21 shots 1.82-1.98 s (fixed 1.0 s wait + ~0.85 s), 9 shots
  3.1-3.6 s (needed a later look; why was never logged). Now the first look is
  at `--settle` 0.5 s (was 1.0), then EVERY new frame until the hole shows, up
  to LOOK_FOR_S 3 s; a card moving inside that window is looked at again (was:
  rejected at once). Each look is logged ("looks: +0.55 s hole; done 1.39 s
  after the sound") and stored as `estimates.timing`. Demo card through the real
  engine: hole ready 1.39 s (was ~1.85); hole at +1.5 s scored 2.79 s (was ~3.2);
  no hole gives up at 3.65 s. A look costs ~0.8 s - mostly the full fit, kept
  on purpose (every frame its own geometry). UNVERIFIED: whether a torn flap still
  settling at 0.5 s moves the hole's position - watch the eval's position error
  per session (`ml:update`) and the looks; `--settle 1.0` restores the old wait.
- **Heard shots, faster (2026-11-14): CHEAP LOOKS + the BASELINE's fit.** The hole
  reaches the engine's frames ~0.55-0.95 s after the gun is heard (session 11: the
  first full look at ~0.67 s saw it on 13 of 40; a miss meant the next look at
  ~1.4 s, score ~2.2 s). (1) Until QUICK_LOOK_UNTIL_S (2 s) EVERY new frame gets
  the camera check's hole test under the baseline's fit (`_quick_new_hole`,
  ~0.04 s; no movement check per frame - it cost 0.1 s and the full scoring checks
  it), then the full path. (2) A QUIET view of a HEARD shot (`_scene_moving` under
  the baseline's fit says no) is SCORED on the baseline's geometry: no re-fit, no
  registration (scoring ~0.3 s, was ~0.8). HEARD ONLY (session 15): for a CAMERA
  find the second sighting must stay independent - on the baseline's fit a card
  corner shifting after real shots (a magnet's edge, lower left; the curled edge
  had just been moved there) passed both looks and scored 0.0 three times (277,
  282, 286); its own fit + registration rejected all three, and the 17 real
  camera finds came out the same both ways. Camera, sound_camera and final_check
  finds keep the full per-frame fit. Measured first on 120 real shots (sessions 10-11),
  own fit vs baseline fit: position median 0.04 mm, 90% < 0.15, worst 1.04 (a
  torn hole's circle fit, not geometry), **0 rings changed**, 7 decimals by 0.1;
  your taps tie (0.69 vs 0.73 mm). The fit ALSO showed the card "moving" 0.03 mm
  median (to 0.25 mm, +-0.3% scale) between before and after - the shot itself
  shifts the geometry (paper/holder on impact, or the new hole on a ring line):
  the per-frame rule does real work at that level. Hence the shooter's call:
  **decimals below 10 are no longer spoken** - the ring is ("shot 4. 9, a touch
  low"; `phase1._spoken_score`, `Announcement.spoken_score`, spec-pinned); 10 and
  up keep the decimal. DRIFT GUARD: a shot scored on the baseline's fit gives the
  next baseline ITS OWN fit after the score is out (else the geometry would never
  be re-derived); a poor refit keeps the last one ("! the new baseline fitted
  poorly") until the next shot. `estimates.geometry_from` = "baseline" / "frame".
  Real engine, hole shown 0.4 / 0.75 / 1.1 s after a relayed browser sound
  (camstream --hold --first): sound to score 1.37 / 2.01 / 2.13 s -> 0.93 / 1.23 /
  1.57 s; two shots in a row scored 6.5 and 9.6 (demo 044, 045). **Session 15
  (first real one): heard shots median 1.19 s (0.84-1.49), was 2.23 s** - the
  hole showed at +0.6..+1.2 s, scoring then a steady ~0.26 s. Judge it live by
  the looks and `detect_seconds` per session, and the eval's position error.
- **The Pi stream lagged 0.2-1.6 s** (ustreamer's X-Timestamp vs arrival), so the
  first capture after a sound could show the card BEFORE the pellet: in one
  session 13 of 20 shots read "no new hole" and the camera check found them
  seconds later. After a SOUND with no hole yet, `score_now` looks again
  (`LATE_LOOKS` 3 x `LATE_LOOK_S` 0.6 s; movement still guarded). Verified with
  a fake mic + a hole shown 1.4 s late: old code "not scored", new code scored.
- **Heard shots are timed by when a frame was TAKEN (2026-12-02).** The Studio had
  dropped to Wi-Fi (en0 inactive): the Pi's frames arrived 2-4 s late, so 11 heard
  shots of a session were looked for in pictures from BEFORE the pellet ("no new
  hole" after 3 s; the saved frames had no hole) and the camera check found them
  seconds later; the model was not the cause (sound to score with fresh frames
  unchanged, median ~0.95 s). Now `_LiveCamera` reads an http stream itself
  (`target0.MjpegStream`, not cv2) to keep ustreamer's X-Timestamp per frame;
  QUICK_LOOK_UNTIL_S and LOOK_FOR_S count in frame-TAKEN time (wall cap
  LOOK_CAP_S 12), looks log "(taken +x)" and store it as each look's 3rd element,
  a camera find's `at` is its frame's capture time, and the engine sends
  `camera_lag` (newest frame > 1 s old) -> "⚠ Camera N s behind" on the live
  target (`practice_sessions.camera_lag_s`). The session log ends with the lag's
  median / worst. Test a lagging stream with `camstream.py --delay SECONDS`
  (stamps X-Timestamp): 3.5 s lag scored at 4.3 s (was "not scored"); no lag
  0.89 s as before; a sound with no hole gives up after 3 s of frame time.
- Never discard queued audio after scoring: a shot fired during scoring would
  be lost. The echo window handles the trap's ringing.
- The camera stays open in a reader thread (`_LiveCamera`); release it only
  after the thread leaves `cap.read()` or AVFoundation can hang.
- Testing from a script: background jobs ignore SIGINT, so Ctrl+C-style
  `kill -INT` does nothing there. Use plain `kill`.

**Platform**
- On macOS, OpenCV/AVFoundation reports `autofocus=-1 auto_exposure=-1
  auto_wb=-1`: these cannot be locked from code. Work around it by killing room
  lights so the dominant light source is stable. Proper control returns on the
  Pi via `v4l2-ctl`.

## Known limits / next up

- **Overlapping shots and paper tears: fixed in synthetic, NOT yet on real
  holes.** `target0.fit_pellet` fits a circle of the known 4.5 mm pellet
  diameter (in target mm, so off-axis ellipses are handled) to the round part
  of the region's half-height edge, by RANSAC. Synthetic: overlap at 2 mm
  separation 0.61 -> 0.04 mm; torn flaps 0.5-1.6 mm -> 0.03 mm. `shot` uses it
  when it finds >= 150 deg of round edge, else falls back to the centroid and
  says so.
  First real shot (paper target, 24 deg, torn ~11 mm long): the fit found only
  108 deg of arc and chose the tear's upper edge, not the round left end the
  shooter identified as the impact. Real tears are rougher than the synthetic
  model. `shot` saves every shot as `out/shots/NNN_before.png` / `NNN_after.png`;
  replay with `shot --before out/shots/NNN_before.png --image out/shots/NNN_after.png` and collect
  real cases (with the shooter's by-eye call) before tuning further.
- **Torn white-paper holes can be ~1 mm off.** Shot 006 (2026-11) touched the
  7 line by eye; the circle fit put its edge 1.23 mm outside (6.8), the
  centroid 0.03 mm outside. On another torn shot the centroid was the worse
  one. Neither is trusted alone: `report` flags RING UNCERTAIN when the span
  between the two estimates (+-0.25 mm, `LINE_CALL_MM`) crosses a ring line,
  and LINE CALL when the edge is within 0.25 mm of one. On white paper the
  hole itself looks DARK (dark backstop) inside a ring of bright torn fibres,
  and the light-change detector finds the fibres; a dark-change channel was
  tried and did not fix 006.
- **Eye calls on a FINISHED card are contaminated by later shots.** Shot 011
  was ~0.3 mm short of the 8 line when fired (system 7.9); a later shot tore
  the paper between them, so on the finished card it "touched" and was
  called 8. Ground truth must come from the photo taken right after each
  shot (`out/shots/NNN_after.png`) or a call made before the next shot - the
  shot-by-shot capture sees each hole before later damage.
- **Touch rule is "pellet" (default for `shot`, 2026-11).** Reviewing shots
  one by one, the shooter judges by the PELLET'S OWN MARK - folding tears
  back - not the visible tear. Fitted on 20 shooter-called real shots:
  position = region CENTROID (the circle fit chose the wrong end of a tear
  several times; the shooter said the centroid was closer 4 of 6 times), mark
  diameter `PELLET_MARK_MM` = 4.5 + 2*0.65 mm. Matches 20/20 (plain 4.5 mm
  gauge 17/20 - it always erred OUTWARD; visible-hole rule 18/20 - a tear
  reaching a line the pellet did not). 0.65 is mid-window (0.45..0.91), so
  only ~0.2 mm margin: LINE CALL / RING UNCERTAIN flags stay essential
  (5 of 19 flagged). Overlapping an earlier hole -> circle-fit position (the
  centroid is dragged into the old hole). `--rule gauge|visible` remain.
  OUT-OF-SAMPLE CHECK (2026-11, first 10-shot single card, 044-053, not used
  for tuning): 9/10 rings right; the miss (049, called 8, scored 9.0) was
  flagged LINE CALL. Re-fit on all 30 calls: centroid + 0.5-0.8 mm = 29/30;
  037 (needs >= ~0.45) and 049 (needs <= ~0.25) contradict each other by
  ~0.2 mm - that is the measurement's precision on torn paper, so line calls
  stay flagged and the shooter decides. Circle fit vs centroid as the better
  position: split (shooter picked fit 4x, centroid 3x on that card).
  The visible rule's implementation notes (`target0.visible_edge`): reads the
  PLAIN difference at 30% of peak, all fragments - see git history.
- **Line calls go both ways within ~0.4 mm** - not a bias: 006 and 013 (gauge
  rule) read 0.03 / 0.36 mm outside lines the shooter saw touched; 021b
  (visible rule) read 0.10 mm INSIDE a line the shooter saw clear. The 0.5 mm
  LINE CALL flag caught every one; the shooter's call is final on flagged
  shots (recorded in `your_call`).
- **Line calls may lean outward.** Two touching-line shots the shooter called
  (006: 7, 013: 6) the system put just OUTSIDE the line (013: 0.36 mm). Either
  the eye judges the visible torn hole (wider than the 4.5 mm the system and
  the official plug gauge use) or there is a small outward bias - not yet
  separated. `LINE_CALL_MM` widened 0.25 -> 0.5 mm so these get flagged.
- **Diffuser behind the target (2026-11):** a sheet of printer paper ~1-2 cm
  behind the card, lit by the trap's side LEDs, makes holes BRIGHT everywhere
  (they were dark-on-black in the bull). Side effects: holes on the aiming
  mark's rim notch its outline, so `find_target_frame` judges roundness on the
  convex hull (+ solidity >= 0.85, or a frame-shaped background passes); a
  wide torn target hole can line up with a diffuser hole and show a dark patch
  that splits the region (replace the diffuser often). Holes still tear to
  7-13 mm on this paper; that needs card targets / wadcutters, not light.
- Decimals are TRUNCATED (`scoring.score`), not rounded: rounding showed a
  ring-6 shot as "7.0".
- **Decimal accuracy on real shots is UNVERIFIED** (deliberately deferred).
  Integer rings matched the shooter's call on 5/5 real shots (2026-11), but
  calls were integers only. Holes straddling the aiming-mark edge are the
  weakest case (part of the hole is on white paper, low contrast); one moved
  7.2 -> 7.4 between differencing methods. A caliper check was considered and
  DROPPED (the shooter, 2026-11-14); the shooter's calls are the reference.
- **Static `score` loses holes near the white rings inside the black.** The
  top-hat keeps the white ring lines, and a hole within ~1.5 mm of one merges
  into a ring-sized blob that fails the size/roundness filters. It also picks
  up the white numerals. `shot` is unaffected (differencing cancels print).
  On the 2026-11 card `score` found 46 regions and neither real hole.
- **Oblique view of a hole** (unverified estimate): at 30-40 deg the camera sees
  part of the hole's inside wall, possibly shifting its apparent centre ~0.1 mm.
  Check with a physical measurement.
- `RING_LINE_MM = 0.2` (line centre half a width inside the nominal radius) is
  an assumption, not measured. Ring 10 fits +0.14 mm and the aiming-mark edge
  -0.09 mm on the real card, which may point at it.
- Live solve takes ~210 ms at half scale with the perspective fit.
- **Kiyo ring light: no effect on the card** (contrast 155 vs 154, geometry
  noise ~0.0025 mm either way once settled; light-on has slightly lower pixel
  noise, 2.3 vs 3.25). Its only effect was a flickering glint on a shiny object
  in the background, which `shot` counted as false shots. Detections are now
  limited to the card outline (`spec.card_mm`), so background changes are
  ignored. Wait ~30 s after touching the camera before measuring: the first
  light-on run right after pressing its button showed 4x the geometry noise.
- Frame averaging buys nothing (1-frame and 16-frame are identical), so the
  system is not sensor-noise limited. Single frames are fine and faster.
  `--frames` now DEFAULTS TO 1 (was 8, 2026-11-12): over the Pi's Wi-Fi only
  ~4 fps reach the laptop, so waiting for 8 new frames cost 2-3 s on every
  shot (1 frame: 0.24 s). Each viewer of `spotter.local:8080` shares that
  bandwidth - close ustreamer's page in the browser during a session.
- Lighting is currently front-lit with glare. Backlighting is better: the air
  rifle target's whole high-value area is black paper, where a hole is
  invisible under front light. Backlit, a hole is bright on a dark field.
- Not yet built: CSV export, announcer personalities, piezo auto-trigger,
  Raspberry Pi deployment (see "Where we left off"; the journal, reports,
  Shotmetrix export and the browser announcer are built).

## Conventions

- Verify against physical measurements, not assumptions. The ring-spacing error
  and the tilt-vs-pixels question were both settled by measuring the real card,
  not by reasoning about it.
- When a result looks good, check what the test *cannot* see. `jitter` passed
  with 14x margin while being structurally blind to the 0.53 mm drift, because
  it references every round against round zero of the same run.
- Keep `selftest.py` passing. It establishes that the algorithm is not the
  limiting factor, so any worse result on real frames is optics, lighting or
  rig stability.
