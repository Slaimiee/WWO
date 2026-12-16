# Project handoff

## Codex-Hermes checkpoints

### Discord report stalls

- 2026-12-16 Asia/Saigon · Codex · done · branch `main`
- Goal: Keep screen scanning and Continue responsive through report failures and make delivery failures diagnosable.
- Changed paths: `HANDOFF.md`, `MatchReports.ahk`, `wolvesville.ahk`, `wolvesville-ocr.ahk`, `Studio/DiscordReportQueue.cs`, `Studio/DiscordReports.cs`, `tests/DesktopBaseline/DiscordReportQueueTests.cs`, `tests/DesktopBaseline/MatchReportTests.cs`, `tests/DesktopBaseline/Program.cs`, `tests/DesktopBaseline/README.md`.
- Verified: Reproduced and fixed DNS backlog behavior. WPF and DesktopBaseline builds passed. REPORT-QUEUE, REPORT-01-match, REPORT-02-mid-match and TX-04-timer passed. The covered fixture proceeded through Play again and OK, then scanned the next round with an upload still pending. Diff check passed.
- Pending: Confirm the replacement webhook from Studio on a connection that reaches Discord.
- Blockers: Public Discord HTTPS timed out from the test environment. No live report was posted.
- Next safe step: Open the rebuilt Studio and use the read-only webhook connectivity check with a replacement URL.

### Discord session overview

- 2026-12-16 14:20 +07:00 · Codex · done · branch `main`
- Goal: Implement approved Step 7 with periodic overview, run and outcome accounting, and interrupted-session recovery.
- Changed paths: `HANDOFF.md`, `Studio/SessionOverview.cs`, `Studio/DiscordReportQueue.cs`, `Studio/DiscordReports.cs`, `Studio/PipeServerManager.cs`, `Studio/ScenarioProfiles.cs`, `MatchReports.ahk`, `docs/pipe.schema.json`, and DesktopBaseline report fixtures.
- Verified: WPF build passed. Local queue tests covered configurable active-time scheduling, pause, duplicate matches/outcomes, interrupted recovery, plain JSON, retry snapshots and delivery receipt. Native covered-window OCR identified both outcomes before Continue. An isolated WPF UIA run passed interval default, invalid input, saved value and navigation.
- Pending: Optional verification with a live game and Discord channel.
- Blockers: None in the delivered scope. Delivery verification used local HTTP only.
- Next safe step: Check the configured webhook from the Reports page when using the rebuilt Studio.

### Scan latency and Studio layout

- 2026-12-16 14:10 +07:00 · Codex · done · branch `main`
- Goal: Improve Voting/Continue latency, instrument the scan path, and rebuild Studio navigation and monitoring using Lucian UX/UI patterns. Preserve the in-progress Discord fixes and approved reporting plan.
- Changed paths: `HANDOFF.md`, `Studio/App.xaml`, `Studio/MainWindow.xaml`, `Studio/MainWindow.xaml.cs`, `Studio/RunMonitor.cs`, `Studio/BlockWorkspace.cs`, `Studio/ScenarioAdapter.cs`, `docs/pipe.schema.json`, `wolvesville.ahk`, `wolvesville-rules.ahk`.
- Verified: Trace attributed roughly 3.2 seconds to the first own-name scan. All eight ASSET cases passed after slicing it. Twelve repeated screenshot runs passed with 1,006–1,721 ms to click, and the longest reported scan was 953 ms. Printed and visually checked isolated WPF at 1160×790 and 840×570, corrected sidebar content rendering, and passed native UIA navigation and focus. LP-02, TX-04 and GAME-01 passed.
- Verified on final worktree: WPF scenario sections, report input, keyboard focus and monitor tabs passed. The screenshot clicked in 1,082 ms. GAME-01 and both REPORT cases also passed. Diff and pipe JSON checks passed.
- Pending: Optional timing on a live game or other hardware.
- Blockers: None in the delivered scope.
- Next safe step: Use monitor scan duration and pending-item age to investigate any specific slow profile.

### Studio launcher file lock

- 2026-12-16 14:49 +07:00 · Codex · done · branch `main`
- Goal: Restore normal launch when a running Studio instance locks the default build executable.
- Changed paths: `HANDOFF.md`, `Wolvesville-Studio.cmd`.
- Verified: Launcher detected the responsive existing Studio and kept the same process list. The separate launcher build passed with zero errors and warnings, and its new executable passed isolated native WPF smoke.
- Pending: User closes the existing edition normally before opening the new build.
- Blockers: Loading the new edition in the user's session requires closing the current window.
- Next safe step: Close Studio normally and run the updated launcher again.

### Runtime layout, JSON migration, and portable release

- 2026-12-16 19:18 +07:00 · Codex · done · branch `main`
- Goal: Move the AHK engine into Runtime, isolate legacy import, make a portable Windows package, and document the verified architecture.
- Changed paths: `HANDOFF.md`, `Runtime/`, `Studio/PackagedRuntime.cs`, `Studio/PipeServerManager.cs`, `Studio/MainWindow.xaml.cs`, `Studio/ScenarioProfiles.cs`, `Studio/DiscordReports.cs`, `Studio/WolvesvilleStudio.csproj`, `scripts/Publish-StudioPortable.ps1`, DesktopBaseline source, `README.md`, `docs/config-and-pipe-v1.md`, and `.gitignore`.
- Verified: Runtime moved, all INI reads isolated in one migration module, obsolete writes removed. LEGACY-01, AUTHOR-01-roundtrip and REPORT passed. Official AutoHotkey v2.0.34 ZIP matches SHA-256. Single-file publish completed and isolated WPF launched twice using the bundled .NET/WPF and AutoHotkey; JSON remained unchanged and the exact worker exited on shutdown. The architecture map now includes startup, migration, and Discord data flow.
- Verified on final worktree: Source builds, LEGACY-01, AUTHOR-01-roundtrip, ASSET-VOTE-SCREENSHOT, REPORT-QUEUE, both REPORT desktop cases and PIPE-02-watchdog passed. The host trace confirmed self-contained execution. Executable is at `artifacts/portable/WolvesvilleStudio.exe`.
- Pending: Optional testing on another Windows x64 machine.
- Blockers: None in the delivered scope.
- Next safe step: Open the portable executable and use profile import to bring in an existing JSON profile and Resources.
