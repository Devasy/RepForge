# Changelog

User-facing changes. Follow [the changelog format](docs/changelog-format.md).

## [Unreleased]

## [2.3.0]

### Features added

- Read desktop AI activity as a timeline that says what was looked up, what was found and which changes you approved. The raw data is still one tap away.
- Get a notification when a desktop AI change is waiting for your review, if you allow notifications. You can always find it under Changes to review on the pairing screen.

### Changes

- Keep desktop AI pairing on while you use other apps. Disconnect any time with Stop pairing on the pairing screen, or from the notification if you allow notifications. If Android does not let pairing run in the background, the pairing screen tells you to keep RepForge open.
- Let AI Coach and desktop AI answer questions about your training history with fewer lookups.

### Fixes

- Fix AI searches of your training data failing with a "database is locked" error.
- Show the right totals for sleep across month boundaries, and include the whole last day in workout date ranges.

### Known limitations

- Swiping RepForge away ends desktop AI pairing.

## [2.2.9]

### Features added

- Bring your workout history from Hevy or Strong with a .csv export. Open Profile, then Import from Hevy or Strong. You see what was found before anything is saved, and importing the same file again adds no duplicates.
- Keep exercises RepForge does not recognise under their own names, so your sets never land on the wrong lift.

### Changes

- Save long workouts faster.
- Name the app an imported workout came from in its details.

### Known limitations

- Warm-up sets, distance cardio and per-set effort ratings are left out of Hevy and Strong imports. The preview shows how many.
- Assisted and bodyweight pull-ups, dips and push-ups import with an unknown load, because the exports do not include your body weight.
- Workouts you already imported from Hevy or Strong can appear twice if you also import them from Health Connect afterwards.

## [2.2.8]

### Changes

- Give every screen the same header, rounded buttons, grouped lists, dialogs and messages, so the app feels like one design.
- Make violet text and icons brighter so they are easier to read on dark backgrounds.
- Match every switch to the rest of the app, including Timed work and Load volume in Analytics. With large text, options move to a second row instead of shrinking.

### Fixes

- Fix the workout progress bar growing from the centre instead of the left.
- Fix weights such as 80.0 being cut off in the weight card during a workout.
- Fix the Home greeting running off the screen on narrow phones.
- Show a message when a training program cannot be deleted, and block its menu while a delete is running.

## [2.2.7]

### Features added

- Choose Gemini Helium or Gemini 4 Hydrogen for AI features with a free Google AI Studio key. Both offer a new Extra high thinking level.
- Turn Coach web search on or off in AI settings. Google does not include web search with free AI Studio keys.

### Changes

- Show only AI Studio models that Google offers on its free tier. If you had picked Gemini 3.7 Flash, 3.5 Flash or 2.5 Flash, the app now uses the replacement Google recommends.

### Fixes

- Fix AI Coach stopping with a usage limit message on free Google AI Studio keys when only Google web search is unavailable. Coach now continues with your workout data.

## [2.2.6]

### Features added

- Pair RepForge with Codex, Claude Code, or Antigravity through the desktop MCP companion. Use your live workout history and available Health Connect data for analysis without exporting a backup.
- Ask Coach or a paired desktop assistant to revise a saved training program. Preview the proposed plan on your phone before approval, with completed workouts kept linked to the program.
- Find saved desktop sessions in AI Coach history without an app AI key. Read reports and interactive charts with no message box, and expand tool activity when you need the details.

### Known limitations

- Desktop pairing is an opt-in Android beta. It requires the companion and a shared local network. A session ends when you stop it, when RepForge goes into the background, or after two hours.
- Health Connect results depend on your device data, granted permissions, and available history. Advanced database queries may be unavailable while the local database is busy.

## [2.2.5]

### Changes

- Update the app to Flutter 3.50 and Dart 3.14, with refreshed charting, Health Connect, Markdown, sharing, file import and local storage dependencies.

## [2.2.4]

### Changes

- Defer new skin-temperature collection from Health Connect; existing saved readings remain available for Coach analysis, and existing backups remain compatible.
- Retain existing HRV recovery and readiness insights, sleep and heart-data sync, and workout imports.

### Known limitations

- New Home HRV and skin-temperature graphs are deferred to a future release.

## [2.2.3]

### Features added

- Track timed training with weekly active-exercise minutes, period totals and per-exercise longest-hold trends. Timed-only histories default to duration charts, while load volume remains available separately.
- Read skin-temperature deltas and optional baselines written to Health Connect by bridge apps, preserving their source for sleep and workout analysis by the AI coach.
- Ask Coach to create or edit custom exercises with primary and secondary muscle involvement estimates, with validation of muscle names and weights and clear labelling that these are estimates.
- View separate per-muscle resistance and stretch scores, including Coach-created multi-muscle exercises and enriched references for existing exercises.
- Download the optional 937-exercise extended library from the public JSON catalogue and keep it available offline without losing existing exercise IDs, edits or backups.
- Import saved workouts from Health Connect in Profile across connected apps, preserving supported exercise details and session summaries. Re-importing avoids duplicates and protects local edits.
- See resistance-weighted set exposure in muscle heatmaps when workouts have unknown loads, keeping bodyweight training visible without inventing kilograms.
- Store resistance and stretch maps together on each exercise, migrating existing muscle weights without rounding and removing the activation join table.

### Known limitations

- Skin-temperature analysis requires a supported Health Connect version, read permission, and recorded temperature and sleep data; temperature provides supporting context and does not change the readiness score.
- Health Connect imports require exercise-read permission; older history requires supported history access. Available exercise details depend on the source app. Unsupported movements are not guessed, and source deletions are not automatically applied to local history.

### Fixes

- Use the current calendar week for muscle highlights and drill-downs, so earlier workouts do not light up a rest week. Keep historical recovery information separate.
- Search imported workout titles, repair legacy personal-record IDs after backup restoration, and avoid assigning specific exercise variants from ambiguous Health Connect types.
- Resolve extended-library exercise names in personal records, repair affected saved records, and display timed imports like native holds.
- Fix Android Health Connect plugin attachment so workout-import permission requests can open correctly.
- Protect workout edits during imports, preserve decimal muscle scores on unrelated changes, and allow saved imports to retry an interrupted analysis refresh.
- Keep bodyweight muscle drill-downs and charts consistent with weighted-set exposure, retain known-load sets in mixed logs, and label unknown timed-set loads clearly.
- Correct import date boundaries, weekly grouping, muscle filters, Coach score responses and initial health-data backfills.

## [2.2.2]

### Features added
- Find your saved routines and programs together as matching cards in Training, with your followed program first.
- Start the next unfinished workout from a program card, or resume an in-progress program workout with your logged sets intact.
- Ask Coach to build a complete program from your conversation and training history. Review the weeks, exercises, sets, reps and rest times before saving; following or switching programs is a separate choice.
- See Google Search evidence and source links in Coach and Routine Optimizer replies, with Search suggestions on live replies.
- Connect Gemini using your own Vertex AI Express key, with provider and model settings separate from Google AI Studio.
- For developers: optionally enable Langfuse traces in debug builds, with secure credentials, usage details and separately optional conversation capture.

### Fixes
- Update program progress only after a workout with logged sets is saved; deleting that workout makes its program day available again. Cancelled, empty or failed saves do not advance the plan.
- Clear the followed-program selection when that program is deleted, so recreating it does not silently follow it again.
- Improve coaching comparisons using the requested dates and actual logged sets; distinguish strength evidence from workout volume and flag missing information.
- Recover from Search quota failures while keeping workout tools available, and let users replace an unreadable Vertex key without blocking app startup or provider selection.
- Report uncached, cached, response and thinking-token usage separately when estimating model costs.

### Changes
- The Routines navigation item is now Training. Tap New to add a routine or program; each card's menu keeps details, editing and routine optimization available.
- A refreshed loading and retry screen uses the RepForge signal mark, dark theme and violet accents.
- Automatic AI model fallback is optional and off by default; retries using the selected model remain available.

### Known limitations
- Older workouts are kept, but are not retroactively assigned to program days. Completion tracking uses linked workouts saved by this version.
- Programs follow their saved week/day order; missed workouts are not automatically rescheduled.
- Saved chat history keeps answer text and source links; live Google Search suggestion chips are not saved with messages.
- Langfuse is available only in debug builds. Estimated costs are informational and separate from provider billing.


## [2.2.1]

### Fixes

- Load and export large AI conversations without exceeding Android database row limits, preserving existing messages and attachments.
- Exclude internal AI checkpoints before reading backup settings and avoid reporting a dismissed share sheet as a successful export.
- Clarify readiness diagnostics when current health measurements are missing despite sufficient baseline history.

### Changes

- Add backup export diagnostics for data reads, encoding, file writing, sharing, and failures, including counts and elapsed time without logging backup contents.

## [2.2.0]

### Features added

- Resume saved AI coach and optimizer questions or proposed changes after reopening the conversation.
- Review and approve or decline AI changes to routines and exercises before they are applied.

### Fixes

- Allow up to five minutes for each Gemini model request, advance to fallback models after failures, and show accurate progress with a Stop control.
- Keep all changes in a proposal visible during approval, with numbered progress and applied or declined states.
- Copy and filter diagnostic logs from About, pause the log display while reading, and redact API keys.
- Derive release versions from rMAJOR.MINOR.PATCH branches, require matching changelog notes before merge, and publish only merged release PRs; ordinary PRs do not trigger releases.

### Changes

- Run coach and optimizer conversations through a shared workflow engine with durable checkpoints, execution limits, and safe provider failures.

### Known limitations

- A reply interrupted by an app restart must be stopped after checking any changes already made; write actions are never replayed automatically.

## [2.1.9]

### Changes
- Refresh the launcher icon with rounded violet weights, a cyan signal, subtle depth, a dark background, and a matching Android themed silhouette.

## [2.1.8]

### Features added
- Inspect offline movement illustrations for all 44 built-in exercises, with play/pause, restart, a repetition slider, and playback speed controls in exercise details and active workouts.
- View instructions for six built-in exercise variants and download their curated photo guides individually or all at once from Profile for offline viewing.
- Get a rest completion alert with optional sound and vibration; rest timers keep accurate time while the app is in the background.

### Known limitations
- Movement illustrations show representative technique and target regions; they do not assess form or measure muscle stretch or force. Custom and unknown exercises have no movement illustration.
- On Android 12 and newer, background rest notifications can arrive late when exact alarm access is unavailable.

## [2.1.7]

### Features added
- View detailed front and back muscle diagrams with selectable muscles and weekly volume shading.
- Existing users are asked for gender once after upgrading; the saved choice selects diagrams throughout the app and can subsequently be changed only in Profile.
- Explore labelled Stretched and Contracted exercise phases with blue and rose-red intensity scales for supported exercises.

### Known limitations
- Muscle phase views illustrate standard technique and catalogue target involvement; they do not measure live muscle stretch or force. Custom and unsupported exercises show target involvement only.

## [2.1.6]

### Features added
- Discover available stable Gemini Flash models from Google in AI settings.
- Read upgrade notes from the repository CHANGELOG.md, including skipped releases, with collapsible releases and change categories; show an update notice in Profile.
- Choose assisted or weighted load for pull-ups, chin-ups and dips; log push-ups with added weight.

### Fixes
- Debug installs can display release history and detect upgrades using the underlying app version.
- AI failures now show plain-language guidance instead of provider diagnostics, with a safe Retry action in the coach.
- Preserve training programs, personal records, coach and optimizer chats, and attachments in backups; reject malformed backups before importing.
- Preserve workout effort in SQLite and imported data.
- Accept settings-only backups and report refresh failures separately from failed imports.
- Skip malformed model and release entries without hiding valid discovery results.
- Keep legacy raw-load history separate from bodyweight-based trend and progression calculations (#67).
- Progress assisted exercises by reducing assistance; preserve bodyweight at logging time (#68).
- Preserve separate handle records with canonical exercise IDs across migrations and backups (#69).

### Known limitations
- Historical sets without a recorded bodyweight retain their original values. They cannot be converted reliably and are excluded from comparisons with the new load convention.
- Update notices use public GitHub releases; availability may differ by installation channel.
- Model discovery requires a valid Gemini API key. Refreshing the list preserves the selected model.

## [2.1.5]

### Fixes
- Remove unused Play Store deferred-component code from release APKs to satisfy open-source distribution checks (#84).

## [2.1.4]

### Fixes
- Align Android SDK 37 and release build settings for reproducible Android packages (#83).
- Fix Android SDK command-line tool setup in the build workflows (#83).

## [2.1.3]

### Features added
- Track time-based exercises with duration inputs, a countdown timer, and duration progression recommendations (#82).
- Record Best Hold personal records and automatically start rest when a timed set finishes (#82).
- Attach images to AI Coach conversations and preserve them in conversation history (#82).

### Fixes
- Correct time-based exercise metrics, personal records, and analytics displays (#82).
- Preserve countdown timer remainders when resuming and show session volumes in the selected weight unit (#82).

## [2.1.2]

### Features added
- Export explicit rest segments and real exercise names in Health Connect workout records (#78).
- Publish the app privacy policy for Google Play and Health Connect permissions.

### Fixes
- Preserve sets whose timestamps fall on workout boundaries during Health Connect export (#78).
- Export effective load for assisted exercises and retain useful notes when Health Connect segment weights are unsupported (#78).

### Changes
- Make the release available through Google Play closed testing.

## [2.1.1]

### Features added
- Show AI-generated charts, statistic cards, gauges, and other structured responses in AI Coach (#62).
- Migrate existing workout data from Hive to SQLite, retaining Hive as a fallback if migration fails (#62).
- Let AI Coach query workout, sleep, and heart-rate data through a read-only SQL tool (#62).
- Add recovery-, readiness-, and fatigue-aware workout recommendations and deload recovery guidance (#62).
- Add assisted-bodyweight load tracking, handle-specific personal records, and sleeping heart-rate analytics (#62).
- Configure Gemini thinking levels per model in AI settings (#62).

### Changes
- Refresh bottom navigation and shared screen layouts (#62).
- Update Android support and the build toolchain for Android 17 / API 37 (#62).

### Fixes
- Improve handling of malformed AI-generated UI payloads and Health Connect connection timeouts (#62).

### Known limitations
- Legacy raw-load sets and newer bodyweight-based sets can produce incompatible trend comparisons; corrected in 2.1.6 (#67).
- Push-ups and weighted pull-up, chin-up, and dip variants use the assisted interpretation; corrected in 2.1.6 (#68).
- Handle-specific personal records can break exercise-name resolution and exercise-wide queries; corrected in 2.1.6 (#69).

## [2.0.12]

### Removed
- Remove app telemetry, the analytics privacy toggle, and the telemetry backend integration (#75).

## [2.0.11]

### Fixes
- Disable telemetry by default for all installs, including existing installations (#74).

## [2.0.10]

### Features added
- Add a Privacy setting for opting into usage analytics (#73).

### Fixes
- Disable automatic telemetry for F-Droid installs (#73).

## [2.0.9]

### Changes
- Remove release-code obfuscation and enforce locked dependencies to improve reproducible builds (#72).
- Refresh the project documentation and app screenshots (#72).

## [2.0.8]

### Fixes
- Strip nondeterministic native build IDs from release builds to support F-Droid reproducibility checks (#71).
- Improve release build caching, concurrency handling, and signing-configuration errors (#71).

## [2.0.7]

### Changes
- Refresh F-Droid store metadata and publish an updated compatibility build (#70).

## [2.0.6]

### Changes
- Update F-Droid release version-code metadata; app functionality is unchanged in this release.

## [2.0.5]

### Changes
- Refresh app colors and styling through a centralized theme system (#56).

## [2.0.4]

### Fixes
- Remove Android dependency metadata signing blocks that caused F-Droid APK verification failures (#55).

## [2.0.3]

### Fixes
- Allow F-Droid to apply its own signing configuration without breaking release builds (#54).
- Shorten the store summary to fit F-Droid metadata limits (#54).

## [2.0.2]

### Changes
- Add F-Droid and IzzyOnDroid store metadata and pin dependencies for open-source distribution (#53).

## [2.0.1]

### Features added
- Show a post-workout summary with duration, volume, sets, exercises, and muscles trained (#48).
- Track weight, repetition, and volume personal records in Analytics and workout summaries (#48).
- Add Gemini AI coaching, AI program generation, and weekly workout insights (#48).
- Optimize routines through a conversational AI flow with follow-up questions and conversation history (#48).
- Add sleep and heart-rate readiness information, muscle recovery and growth tracking, and advanced strength metrics (#48).
- Edit training-program week structures, including deload weeks and intensity factors (#48).

### Changes
- Refresh navigation, responsive layouts, charts, and workout inputs (#48).
- Bundle Geist fonts locally so app typography does not require runtime font downloads (#48).

### Fixes
- Correct weekly volume date boundaries and weight-unit displays across workout and analytics screens (#48).
- Prevent crashes when a previously selected exercise is no longer available and improve workout-editing and input-timer handling (#48).
