# Execution Memory

## Settled Decisions

- Requested outcome: Build TrackShift, a Windows executable that lets a user open a video file, inspect its separate audio tracks, place control points on a timeline to adjust volume for selected portions of those tracks, preview the result, and export a corrected video.
- The first goal is a local Windows MVP, not a hosted service.
- Prefer the simplest mature desktop/runtime stack that can call FFmpeg locally.
- Should the first Windows MVP assume a desktop shell that can call FFmpeg locally and keep all processing on the user's machine? -> Yes. Keep the first version fully local and use the simplest mature desktop/runtime stack that can call FFmpeg reliably on Windows.
- Is session persistence or autosave required for the first pass, or can the MVP focus on one manual edit-and-export workflow per opened file? -> Focus on a manual edit-and-export workflow first. Session save/load and autosave can wait until after the first useful MVP exists.

## Queue Rationale

- Architecture work establishes the Windows desktop shell and edit-session model before media and UI work depend on them.
- Core work owns media import, timeline data, preview gain envelopes, and final render behavior.
- Frontend work owns file open, timeline rendering, point editing, and preview/export controls.

## Proof Obligations

- Verify the desktop shell opens locally with the renderer entrypoint loaded.
- Verify a sample media file can be inspected and mapped into editable track/timeline data.
- Verify preview gain changes can be heard before export.
- Verify exported output preserves video content while applying the requested audio adjustments.

## Explicit Non-Goals

- No backend service, cloud sync, collaboration, enterprise hardening, or cross-platform expansion in the first MVP.
- No autosave or session persistence requirement for the first useful pass.

## Timing Risk Signals

- Preview and export controls mix user-visible UI with runtime wiring and should be sized conservatively or split if implementation starts to sprawl.

## Verification Expectations

- Prefer local smoke checks with a sample media fixture for import, preview, and export behavior.
- Keep verification tied to the Windows-local happy path before broadening coverage.
