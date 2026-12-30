# RecAnalytiX audio storage acceptance — 2026-12-30

Goal: small meeting-voice recordings without materially reducing intelligibility or transcription quality.

- Evaluate current stable Opus encoder; mono VBR speech preset around 16–24 kbps, higher-quality 32–48 kbps option for challenging audio. Estimated 7.2–10.8 MB/hour at the default target, before container overhead and variable bitrate effects. This is a target, not a measured result.
- Record with the existing explicit mic permission/record/stop controls, preserve the actual full timeline, and finalize valid seekable files. No automatic mic capture or destructive silence removal. Streaming encoding or bounded buffering; avoid retaining large duplicate PCM files after confirmed safe finalization. Preserve source on encode failure.
- Offer playback within app and export to AAC/M4A or other selected documented provider format on demand. Do not transcode unnecessarily or represent lossy audio as lossless. If Opus cannot be supported reliably using vetted installed libraries, document fallback and size tradeoff rather than fake compatibility.
- Test local generated speech/nonprivate audio: representative 1-minute, 10-minute and long-duration fixtures; verify file validity, duration, memory/CPU boundedness, byte size, playback/seek/export, stop/restart and encode-failure recovery. Compare intelligibility and transcription quality against higher bitrate/reference; do not upload samples automatically or call paid APIs.
- Show actual file size, format, and quality preset to user. Record measured bitrate and supported provider upload formats in release QA.

References: https://opus-codec.org/ ; https://wiki.xiph.org/Opus_Recommended_Settings ; https://opus-codec.org/examples/
