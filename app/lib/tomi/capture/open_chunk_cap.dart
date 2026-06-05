/// Decode-independent wall-clock hard cap for the OPEN capture chunk.
///
/// The segmenter normally splits/finalizes the open chunk from VAD frames. But
/// if the decode/VAD path stalls — e.g. the stateful Opus decoder starts erroring
/// per-frame, so `_drainDecode` logs "VAD decode failed" and feeds the VAD nothing
/// — the segmenter stops advancing while raw frames keep appending to the WAL,
/// growing it (and in-memory buffers) without bound. A ~228MB open-chunk WAL left
/// by such a stall caused a startup crash-recovery ANR (bug-049): reading +
/// transcoding that giant chunk on the main isolate froze the UI past Android's
/// 5s watchdog.
///
/// This cap is a pure decision driven only by wall-clock time + whether the chunk
/// ever had speech, so a wall-clock watchdog can bound the open chunk regardless
/// of what stalled the decode path. Pure, no I/O — fully unit-testable.
library;

enum OpenChunkCapAction {
  /// Under the cap (or nothing buffered) — do nothing.
  none,

  /// Past the cap and the chunk had speech — finalize + transcribe it.
  finalize,

  /// Past the cap with no speech for the whole window — drop it (don't transcribe
  /// ambient noise) and reset the open-chunk buffer + WAL.
  drop,
}

/// Decide what a wall-clock watchdog should do with the open chunk.
///
/// Returns [OpenChunkCapAction.none] unless the chunk has frames, a known
/// [startedAt], and has been open for at least [maxOpenMs]; then [finalize] if it
/// [hadSpeech], otherwise [drop].
OpenChunkCapAction openChunkCapDecision({
  required bool hasFrames,
  required DateTime? startedAt,
  required DateTime now,
  required bool hadSpeech,
  required int maxOpenMs,
}) {
  if (!hasFrames || startedAt == null) return OpenChunkCapAction.none;
  if (now.difference(startedAt).inMilliseconds < maxOpenMs) {
    return OpenChunkCapAction.none;
  }
  return hadSpeech ? OpenChunkCapAction.finalize : OpenChunkCapAction.drop;
}
