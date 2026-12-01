# UX-04B device review: first-class native pronunciation, no login

**This current section supersedes every historical instruction to connect a family account or remote provider for pronunciation.** The native Speak lesson now owns reference playback, record, replay and automatic local Polish recognition feedback directly.

## Phone acceptance steps (current PTP-C candidate)

- [ ] Open the five tabs; none leads to the prior Family URL/email/password form as a prerequisite for learning.
- [ ] Choose an original source-backed Speak card, play the Polish MP3 and see the existing English meaning.
- [ ] Record and stop. On the first deliberate Record action, the app may begin downloading the multilingual Polish model over Wi-Fi, with no account. Inspect errors and retry if model installation is unavailable. No model download occurs just from opening Home.
- [ ] With a recognized take, the **original word text** changes colour by source segment and one /100 **recognition-agreement estimate** appears directly beneath it. Missing recognition must not create a score.
- [ ] Record a deliberately different utterance and confirm coloured segments and score respond to the changed *recognized transcript*.
- [ ] After first model install, switch to Airplane Mode and complete another scored take. There should be no speech network request or sign-in.
- [ ] Repeat across guided, original core, tourist and focused-test Speak; new takes and navigation must clear stale feedback. Try a manual stop close to the ten-second automatic stop; exactly one take should be accepted.
- [ ] In Practice → Focused tests, complete vocabulary, reading and listening questions using previously introduced words. The result history is separate by skill. Confirm that a correct retest clears mistake priority, and pronunciation can save an ungraded attempt without retaining the audio.
- [ ] In Sound Lab, open a contrast lesson, compare original word recordings and use the mic icon for whole-word speaking practice. Check English meaning and guide, automatic colour review and return to the same sound group. Test my ear must wait for successful playback, reveal the original answer after selection, then offer review/retest of only missed items. No Sound Lab XP or course completion is awarded.
- [ ] In a DEBUG build, open Home → Pronunciation timing after normal Speak exercises. Reset before a deliberate test series; capture the completed cold and warm counts, scored counts, inconclusive/failed counts, capture and quality rejection reasons, and scored p50/p95. Aim for at least 20 warm scored takes, and report cold results separately. The timing is Stop to first feedback publication, not rendered frame or calibrated sound accuracy.
- [ ] Verify number recognition (e.g. pięć) still displays the original word, even if the recognizer writes a standalone digit. Ambiguous source alignment may be neutral rather than assigning a false sound correction.
- [ ] Test speaker/headphones, two lesson resumes, Home activity and Progress totals, as well as playback latency. Record any existing right-channel issue separately.

**Important:** It is a real, entirely on-device speech-to-text match system, not yet validated acoustic Polish phoneme/true syllable scoring. This remains an iPhone beta acceptance gate, not certified accuracy.

---

# V3 UX-04A — iPhone UI/UX and pronunciation acceptance

**Owner priority (2026-11-11):** Validate all five navigation-tab responsibilities and the source-matched coloured-word + single overall-score experience **before** another curriculum tranche. This is an owner/device acceptance guide, not proof that a physical test has happened.

**Source state:** UX-04A implementation commit `b3cb989dfd105db3b58e2cb7e694fd629e6f05b1` passed native Simulator compilation, curriculum/media checks and XCTest in [Actions #43044266104](https://github.com/AndrewDionne/LearnPolish/actions/runs/43044266104). Draft [PR #169](https://github.com/AndrewDionne/LearnPolish/pull/169) stays open; physical test is unverified. Use the latest exactly certified native revision for the device build, not this historical SHA or an unverified development head.

## Run the actual SwiftUI app

Use the existing isolated iPhone-build setup described in [IOS_DEVICE_SMOKE.md](IOS_DEVICE_SMOKE.md) so the production checkout remains undisturbed. Run `git status --short` and `git worktree list` before creating/reusing a worktree; do **not** overwrite a dirty device-test worktree. The existing `v3/ios/scripts/open-ios.sh` prepares the original source-locked content/audio, generates the Xcode project and opens it. Choose the **PathToPolish** scheme and physical iPhone in Xcode. This is the full V3 native SwiftUI app, not the legacy browser or an audio-only spike.

## UX acceptance — work through in this order

- [ ] **First open:** Home appears without forced sign-in, onboarding account, CloudKit prompt or network requirement. Today XP and attempts start at genuine local values; a new learner has no invented history or family score. One primary Continue opens Practice.
- [ ] **Library:** Journey 1 opens its eight source-backed chapters and 35 activities. Search for a chapter and for an existing lesson title. Selecting an activity changes the bottom tab to **Practice**. Extras (Sound Lab, scenarios) launch in Practice too; Library itself does not duplicate the exercise.
- [ ] **Practice:** Start a short guided lesson and one core lesson, record/replay, use Next/Skip, then visit Home/Library/Expedition and return. Check each lesson resumes from its own saved item, while only a genuinely submitted attempt earns XP. Force-quit/relaunch and repeat. Check scheduled review and optional previously introduced reinforcement.
- [ ] **Home:** After real attempts, recent activity displays the actual Polish phrase, activity mode and timestamp. Local today's XP/attempt counts change only for saved learning events. The Continue route chooses the next source-ordered activity not yet covered, not the last merely opened lesson or an earlier failed assessment. If an adult voluntarily connects a verified family account, family weekly XP must match the *server response*, not local personal XP.
- [ ] **Expedition:** Open the existing Poland regional map, inspect unlocked versus locked status, choose a permitted region and confirm local XP is consistent. Do not mistake family weekly XP for personal exploration XP.
- [ ] **Progress:** Inspect per-chapter attempted counts, actual answer-based matching accuracy, local practice/XP and regions. Open **Data and account** one level deeper and confirm archive/restore/account options are accessible without displacing the learning statistics or silently signing in.

## Pronunciation acceptance — real take only

Use the current phone acceptance steps above. No sign-in, remote pronunciation pilot, provider approvals or connected service is part of this device test. The original source word, English meaning, one recognition-match estimate and original colour segments remain the live interface. The experimental Polish Core ML encoder is not bundled or enabled as a grader.

## Report back for the next UI/UX iteration

Record **device model / iOS**, **fresh or existing learner**, and for each of the five tabs **pass/fail + first visible defect**. For pronunciation record **connected vs offline**, whether the model was already ready at Stop, **score shown yes/no**, **segments coloured yes/no**, and **record/replay + left/right earphone behaviour**. Add screenshots only of public/lesson UI, not personal credentials, identifiers, recorded audio or speech-provider payloads.

**Acceptance gate:** User physically verifies the five navigation roles, saved-position transitions and at least one actual local coloured recognition result (or explicitly reports model preparation/recognition blocked). Keep PR #169 draft until recorded device findings are addressed. Do not merge to main, rework the curriculum, assert acoustic calibration, or change the production Neon/Render family service in this handoff.


## Optional acoustic runtime experiment (DEBUG only)

Separate from normal functional acceptance. No microphone or grading is involved.
The 369 MB FP32 model remains the numerical reference. On a Mac with Python
3.11, Node and Xcode command-line tools, from the current certified isolated
worktree run:

```bash
bash v3/ios/scripts/prepare-acoustic-device-benchmark.sh "$HOME/Downloads/PTP-acoustic-research"
```

The output path must not exist. The script downloads pinned public model/source,
uses a disposable virtual environment, converts and verifies all 13 original
public reference recordings against PyTorch, and publishes the folder only
after the desktop Swift parity witness passes. It does not modify normal app
resources or install anything. Copy the folder to Files on the iPhone (e.g.
AirDrop a zipped folder and unpack locally). In a DEBUG build with the
benchmark screen, choose Home → Acoustic runtime → CPU only → Choose research
folder. After a successful result, optionally repeat with All available units.
Share only the JSON research receipt or report the failed stage. Model package
compilation is temporary, not a persistent model install; no mic samples,
learner state, or accounts are involved. The file picker accepts an explicitly
selected local folder, not a remote service URL. A successful benchmark
establishes device numerical/latency parity only, not pronunciation accuracy.
No new acoustic grade is enabled. Delete the research folder when finished.

## Current adaptive journey and combined acoustic acceptance (2026-12-01)

Use a fresh isolated worktree of the **latest exactly certified** native revision, not an arbitrary branch tip. Connect and unlock your iPhone, run `xcrun devicectl list devices`, and pass its actual identifier to `PTP_DEVELOPMENT_TEAM=<existing-team-id> bash v3/ios/scripts/Install-PathToPolish-Verified.command <identifier>`. The installer resolves the CoreDevice identifier and hardware UDID separately from one physical iPhone. Confirm Home → About displays the intended full Git SHA. Keep the existing app and learning data; do not uninstall or reset.

1. Normal app first, no acoustic setup required: Home → Continue; study several original words with audio, translation and optional recording. Continue without recording must persist exposure without XP or an answer. Verify closed-book reading/listening, then written and English-cued spoken recall. Do not expect every modality on the first batch. Deliberately miss one question; keep moving forward. Verify later open-book study and delayed independent retest, not mandatory return to the old lesson. Skip is not a wrong answer or a grade. Reopen after force-quit, verify forward cursor, Library coverage, and distinct measured skills on Progress.
2. On-device recognition: first intentional Record may download its public model; repeat offline after preparation. Verify original coloured text and single honest recognition-match estimate; no additional sign-in or uploaded recording. Confirm unusable/inconclusive takes do not show fabricated grades.
3. Separately, optional combined W23 DEBUG test: follow [private candidate preparation and transfer](research/W23_LOCAL_PRODUCTIZATION.md). The combined 46-class FP32 package has passed native Mac parity on 13 public recordings (warm median inference ~155 ms). This is not iPhone latency or learner accuracy. Transfer one private zip, unpack, select folder in W23 public reference benchmark, then separately enable real-take comparison. Do not enter model identifiers manually. Test CPU and, if useful, All available units. Share only aggregate public benchmark and real-take timing receipts; do not share the package or recordings. Disable afterward.
4. Physical acceptance records installed SHA, iOS/device model, existing vs new profile, first defect in each tab, ordinary recognition offline/latency/colours, adaptive progression and optional W23 aggregate timing/evidence coverage. No automatic release promotion. Real human-adjudicated calibration remains necessary before numerical acoustic grades or validated correction cues.

Historical pre-adaptive smoke instructions above are superseded where they imply mandatory recorded attempts or matching recaps to advance.

Physical signing: XcodeGen recreates the project. Pass the existing Apple Developer Team ID using the local PTP_DEVELOPMENT_TEAM environment variable. The installer explicitly passes DEVELOPMENT_TEAM and automatic signing to xcodebuild; it stops before asset preparation if the ID is absent or malformed. Never commit a personal team ID or switch signing teams merely to bypass provisioning errors. The exact previously certified application can be retried from its already generated project by passing DEVELOPMENT_TEAM and CODE_SIGN_STYLE=Automatic to xcodebuild and preserving its embedded commit/version checks.

Build identity: a real source Info.plist in `v3/ios/Config/Info.plist` provides the custom AppGitCommit key with Xcode build-setting expansion. Do not rely on arbitrary INFOPLIST_KEY_* settings to synthesize custom keys, and do not edit an already signed app bundle. Native CI now verifies the built Simulator app's actual full Git stamp, bundle identifier and build number before XCTest. Physical installer still verifies its signed bundle and device-reported build number before claiming installation.

### Refined atlas physical acceptance

Before installing, review source-based full/local atlas preview with the owner. Verify exact certified revision. Home and Expedition must show actual offline monochrome cartography, with real generalized built-up polygons blue/yellow for reached/next and charcoal elsewhere; small marker only where footprint unavailable. Check current/last names are legible, nearby branches tappable, local/full transitions and pan are responsive on the physical phone. Confirm airplane-mode map renders, attribution remains visible, and completing a set changes the overlay once without XP gating or new data. No additional map account or download. No new map mechanics until visual acceptance.
