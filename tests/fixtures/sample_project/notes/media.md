# Media Notes

TrackShift needs a clear local media boundary for:

- probing local video files
- enumerating audio tracks
- deriving track timing information
- applying gain automation from control points
- rendering a corrected output file

FFmpeg is the expected implementation candidate, but the first plan should make
the integration boundary explicit before committing to detailed UI behavior.
