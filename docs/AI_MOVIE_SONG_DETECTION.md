# CopyCut AI Movie Song Detection

## Status

Planning and integration specification only. This document does not mean AI song detection is implemented or working in the APK.

## Product behaviour

CopyCut should identify likely complete movie-song sequences for user review. It must not automatically mute:
- background score (BGM),
- dialogue or conversation,
- action/fight soundtracks,
- incidental singing or humming that is part of the scene.

Every proposed interval must be previewable. Muting happens only after the user selects and confirms an interval.

## Proposed on-device pipeline

1. Extract the selected video's audio to mono PCM at 16 kHz using the existing FFmpeg integration.
2. Run a supported on-device audio event model (initial baseline: quantized YAMNet classification TFLite).
3. Aggregate frame-level labels and scores over time. Relevant classes include Music, Speech and Singing, but these labels alone do not establish that a segment is a complete movie song.
4. Add a separate sequence-level heuristic/classifier that considers sustained music, vocal/music continuity, transitions and dialogue. Treat its output as candidate intervals, not truth.
5. Display candidate start/end times and confidence/reason indicators.
6. Let the user preview, edit, select and confirm intervals.
7. Apply mute filters only to confirmed intervals during export.

## Model constraints

YAMNet is a general audio-event classifier with 521 AudioSet classes. The quantized classification model expects 15,600 float32 mono samples at 16 kHz (0.975 seconds) and returns 521 class scores. It is a baseline for sound labels, not a movie-song-sequence detector. It can confuse a song, background score, singing and mixed dialogue/music.

## Acceptance tests before calling this feature working

- Movie song sequence is proposed with usable start/end boundaries.
- Dialogue-only scene is not proposed as a song.
- BGM/action scene is not automatically proposed for muting.
- Dialogue over music is flagged as uncertain and never auto-muted.
- User can preview and reject every candidate.
- Confirmed intervals are muted while audio outside them remains intact.
- Long videos complete without app crash or excessive memory use.
- APK builds and the feature is tested on a physical Android device.

## Implementation note

The current repository's DETECT SILENT SECTIONS feature uses FFmpeg silencedetect; it detects low-volume periods only. It is not AI music detection and must not be relabelled as such until the on-device model pipeline above is implemented and tested.
