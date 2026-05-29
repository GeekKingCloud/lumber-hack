# Project Context

## Original Ask

Build TrackShift, a Windows executable that lets a user open a video file, inspect its separate audio tracks, place control points on a timeline to adjust volume for selected portions of those tracks, preview the result, and export a corrected video.

## Scan Findings

### Repo Classification

- **Classification**: greenfield
- **Evidence**: The repository contains product notes and setup stubs, but no committed application runtime yet.
- **Planning Implication**: Treat desktop bootstrap, media integration, timeline editing, preview playback, and export as first-class MVP work.

### Repository Snapshot

- **Files scanned**: 8
- **Source-like files detected**: 0
- **Package manager / workspace**: not detected
- **Representative paths**:
  - `README.md`
  - `notes/vision.md`
  - `.lumber-hack/config.env`

### Technology Signals

- **Languages**: none detected
- **Frameworks / tooling**: none detected

### Missing Foundations

- No desktop runtime has been chosen or wired for a Windows executable MVP.
- No renderer bootstrap exists yet for the editing UI.
- No file-open or drag-and-drop flow exists for local video import.
- No FFmpeg integration boundary exists yet for probing tracks, extracting waveform data, previewing edits, or exporting a final file.
- No local playback pipeline exists for synchronized video preview plus track-level audio gain changes.
- No export/render path exists for applying edited gain envelopes back into a saved output video.
- No project/session model exists yet for representing imported tracks, pinned control points, and segment-level gain adjustments.
- No timeline or waveform representation exists yet for displaying and editing track changes over time.

### Red Flags

- No additional red flags detected from static repo signals.

## Current State Notes

- The first goal is a local Windows MVP, not a hosted service.
- Prefer the simplest mature desktop/runtime stack that can call FFmpeg locally.

## Constraints

- Timeline / milestone: Proof-of-concept first
- Team / ownership: Single local builder workflow
- Integration / compliance notes: No backend, cloud, or multi-user requirements unless later requested
- Non-goals / out of scope: Enterprise hardening, hosted sync, collaboration, and cross-platform expansion are out of scope for the first pass

## Planning Notes

Favor KISS assumptions. Treat Windows-local execution, FFmpeg-first media handling, and a simple end-to-end editing workflow as the default unless a truly blocking question remains.
