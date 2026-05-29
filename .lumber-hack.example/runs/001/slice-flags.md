# Slice Flags

## Coverage Warnings

- Slice analysis raised 2 planning concern(s) before ticket generation.

## Missing Counterparts

- No missing counterparts flagged.

## Weak Or Broad Slices

- No weak or broad slices flagged.

## Overlap Or Scope Risks

- [Frontend] Slice mixes preview and export workflow ownership (slice: Wire Preview and Export Controls): Keep preview/playback ownership separate from export/render ownership so downstream tickets stay narrow and avoid overlap.

## Timing Risks

- [Frontend] Slice likely needs a larger execution budget or narrower split (slice: Wire Preview and Export Controls): This slice mixes user-visible controls or workflow UI with runtime wiring. Bias the downstream ticket size upward or split it more narrowly.