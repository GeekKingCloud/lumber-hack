# TrackShift Planning Seed

TrackShift is a Windows-local video/audio editing MVP. It should let a user open
a local video file, inspect distinct audio tracks, place volume control points
over time, preview the edited result, and export a corrected video.

The goal is to support:

- a first runnable Windows desktop shell
- local video import and track discovery
- timeline-oriented track and control-point editing
- preview playback for the current edit
- local export of a corrected output video

This fixture represents planning notes for a greenfield proof of concept, not a
production-ready system.

Current state:

- product notes exist
- no desktop runtime has been selected
- no renderer, media pipeline, preview path, or export path exists yet
- no package manager or application source is committed

Known gaps:

- no FFmpeg integration boundary
- no session model for tracks and gain control points
- no timeline or waveform representation
- no local verification harness
