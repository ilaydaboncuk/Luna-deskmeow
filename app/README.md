# DeskLoaf for macOS

Build with the Xcode Command Line Tools on macOS. The script produces an ad hoc
signed bundle for the build machine's architecture, targeting macOS 13 or later.
Quit a running copy before rebuilding. The build packages unchanged M1 runtime
files with additive M3.1 clips into `app/.build/DeskLoaf.app` in this worktree.

```sh
./app/build.sh
open app/.build/DeskLoaf.app
```

**If macOS won't open DeskLoaf:** The app is signed locally, not notarized by
Apple. If you built it yourself from this repository and macOS says it can't
verify the developer, try opening it once, then go to **System Settings →
Privacy & Security → Open Anyway**. This exception is for this app only. If
macOS says the app is damaged or may harm your Mac, don't override the warning.
See [Apple's official instructions](https://support.apple.com/en-us/102445).

## Menu controls

- **Autonomous Mode** starts enabled with fresh preferences. The pet rests
  between activities, walks to destinations on the primary display, and uses the
  approved clips to move among seated, loaf, and sleep poses.
- **Pause / Resume** freezes and resumes the current playback and behavior
  timer. **Hide / Show Pet** hides the overlay and also suspends playback.
- **Animation** overrides autonomy. Walks stop at the edge or finish their
  current cycle when you choose another activity. Stretch and yawn return to
  seated idle. Manual seated idle, loaf, and sleep hold for 90 seconds when autonomy
  is on. With autonomy off, those poses hold until you choose another activity.
- **Demo Mode** repeats loaf, both walks, sleep, stretch, yawn, and seated idle.
  Turning it off settles into seated idle. Selecting an animation exits the
  demo. Autonomy resumes after the manual activity or demo ends.
- **Activity Level** changes the length of autonomous seated, loaf, and sleep rests.
  **Character Height** offers 64, 96, and 128 points, measured against the seated
  silhouette.
- **Ground Offset** raises or lowers the ground line by 1 point at a time,
  independently of character height, within −32 to +32 pt. **Reset to default**
  aligns the sprite anchor to the bottom of the primary display's visible area
  (0 pt offset).
  The app refreshes placement on display changes and at scheduled playback
  updates to account for Dock geometry. [Apple's visible-frame documentation](https://developer.apple.com/documentation/appkit/nsscreen/visibleframe)
- **Quit DeskLoaf** closes the app.

Size, activity level, ground offset, visibility, and the Autonomous Mode
setting persist across launches. Pause, demo, and manual selections are
session controls.

## Character configuration

The bundle includes the approved Yoko M1 export and additive approved P09–P11
runtime clips, plus the
[Yoko behavior profile](Characters/yoko.json). The neutral seated silhouette
sets a shared scale for every pose. Frame rectangles, clip modes, timing, and
the ground anchor come from the runtime metadata. The renderer caches the
sprite frames, uses nearest-neighbor sampling, and aligns the overlay to backing
pixels.

| Setting | Yoko default |
| --- | --- |
| Seated rest | 20–90 seconds at Normal, 27–121.5 at Calm, 14–63 at Active |
| Loaf | 60–240 seconds at Normal; profile multipliers adjust Calm and Active |
| Seated blinks | 6–14 seconds, from the M1 metadata |
| Sleep | 60–300 seconds, ending at a full breathing cycle |
| Walk | 3–12 complete cycles where space permits, about 89–354 pt at 96 pt |
| Stretch after waking | 60%, after a 2-second seated rest |
| Yawn | Independent of stretch, with a 240-second cooldown |

After seated rest, eligible choices use weights 30 walk, 40 loaf, 20 sleep,
and 10 yawn. From loaf, seated and sleep use 60/40; from sleep, seated and loaf
use 60/40 when loaf timing and runtime clips are available. Invalid choices and
yawns on cooldown are removed before weights are normalized. Loaf breathing completes its cycle before leaving; sleep wakes at a
breathing-cycle boundary. Sleep can wake directly to seated, with the existing
60% stretch chance only on that route. A profile-configured window limits a contiguous sleep/loaf alternating suffix
to three rests; a seated rest breaks that suffix. Walks from loaf pass through seated.
One timer schedules the next frame or behavior change, with movement updates up
to 30 times per second during walks. Hiding,
pausing, display loss, and system suspension freeze playback without advancing
through missed time.

To preview another compatible runtime export, point to its runtime metadata and
adjacent sheets. An optional adjacent `behavior.json` uses the same keys as
Yoko's profile. Profiles without loaf timing/config continue to use the M3
seated, walk, sleep, stretch, and yawn behavior.

```sh
open -n app/.build/DeskLoaf.app --args --runtime /absolute/path/to/runtime.json
```

## Walking speed comparison

At the existing 100 ms frame cadence, 150, 180, and 210 source pixels per
second translate 15, 18, and 21 source pixels per frame (about 41, 49, and
57 pt per second at the default height). Across the six right-walk handoffs,
overlap of pixels at least 50% opaque in the 10-pixel band just above the ground anchor
was 15.6%, 15.0%, and 14.5%, respectively. This rough paw-contact comparison
shows small differences and does not track individual paws. M3 keeps
180 source pixels per second. The slightly unnatural gait and other
earlier visual limitations
remain for later visual review.

## Verification

Run `./app/test.sh` for exact reverse-frame/delay and endpoint checks, byte-for-byte
M1 sheet compatibility, reproducible exports, native transition and override
checks, display bounds, and seeded 24-hour Calm/Normal/Active simulations.
Set `DESKLOAF_PYTHON` to a Python environment with Pillow if `python3` lacks it.
The test entrypoint and candidate app remain inside `.build`.

### Measured M3.1 behavior

Three 24-hour runs per profile used seeds 11, 42, and 99. Occupancy is seated,
loaf, sleep, and combined walk plus transition/expression time (motion); walks,
yawns, and stretches are bouts per hour. Alternating reports the number of
three-rest alternating windows; max chain is capped at three. In-flight marks a
non-rest phase at the simulation horizon and is distinct from invalid routing.

| Level | Seated / loaf / sleep / motion % | Transitions/h | Walks/h | Yawns/h | Stretches/h | Alternating windows / max chain | In-flight at horizon |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Calm | 26.46 / 41.02 / 31.03 / 1.49 | 27.69 | 2.94 | 1.35 | 2.24 | 26 / 3 | 0 |
| Normal | 24.56 / 41.11 / 32.49 / 1.85 | 34.52 | 3.71 | 1.63 | 2.69 | 32 / 3 | 0 |
| Active | 22.45 / 40.64 / 34.51 / 2.40 | 45.20 | 4.79 | 1.99 | 3.24 | 43 / 3 | 0 |

The Normal aspirational mix (15% seated, 35% loaf, 48% sleep, 2% motion) is
not a target. The requested dwell ranges and stock choice weights yielded more
seated time and less sleep and motion, so the starting weights were retained.
Calm, Normal, and Active differ repeatably through Yoko's profile dwell
multipliers.

### Local resource measurements

An instrumented release build ran for 120.1 seconds on an Apple M4 MacBook Air
with macOS 15.6. A shortened exercise profile covered seated idle, walking,
and a full sleep and wake sequence. CPU is
process CPU time divided by elapsed time during completed activities. RSS is
the median of samples taken every half second in those same activities.

| Activity | Timed activity | CPU (% of one core) | Median RSS |
| --- | ---: | ---: | ---: |
| Seated idle | 20.1 s | 0.226% | 35.9 MiB |
| Walking | 7.3 s | 5.815% | 56.8 MiB |
| Sleeping | 59.5 s | 0.247% | 52.8 MiB |

### Desktop acceptance checklist

- Let Autonomous Mode run through seated idle, a walk, and sleep. Watch the
  handoffs and note the walking cadence in both directions. Demo Mode can
  preview both directions and all transitions sooner.
- Set 64, 96, and 128 pt. Try **Raise by 1 pt**, **Lower by 1 pt**, and
  **Reset to default** with the Dock visible and auto-hidden. Check the paw
  line against the Dock and confirm the offset survives relaunch.
- Try **Pause / Resume** and **Hide / Show Pet** during a walk. After waking
  the Mac, check that the pet continues without jumping ahead.
- Click through the pet onto an underlying window. Confirm the menu controls,
  manual override, and Quit.

## Building a separate character

The default `bash app/build.sh` remains the Yoko M3.1 build. To build a different runtime, set `DESKLOAF_RUNTIME_DIR` to a directory containing `runtime.json`, `sheets/`, and normally `behavior.json`; set `DESKLOAF_CHARACTER_ID` to a stable unique slug, and set `DESKLOAF_OUTPUT_DIR` to an isolated location. The output is `DeskLoaf-<id>.app` with its own preference domain. `DESKLOAF_BEHAVIOR_FILE` can select another explicit profile. Generic mode requires the runtime and isolated output settings, while no arguments preserve Yoko behavior. See the [runtime package guide](../docs/SPRITE_PROCESSING.md#runtime-package-and-build) for clip requirements, templates, and a copyable command. The generic path validates and packages the runtime without running the Yoko-only M3.1 asset extension. It does not copy to Applications.
