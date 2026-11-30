#ifndef RIFT_CALL_CLIP_CLIP_RING_H_
#define RIFT_CALL_CLIP_CLIP_RING_H_

#include <stdint.h>

#include <algorithm>
#include <cstring>
#include <vector>

namespace rift {

// The last stretch of a sound, interleaved 16-bit frames, the oldest written
// over first. Not thread-safe: ClipStore holds it under a lock.
//
// Written from an audio thread, so a write costs about what it holds: a long
// silence is noted as a span and read back as zeros rather than cleared. The
// first block after two minutes alone in a call cleared the whole ring, 23 MB,
// inside one 10 ms callback (review 32, finding 5).
class ClipRing {
 public:
  // A silence at least this long becomes a span; a shorter one is cleared,
  // which costs no more than writing as much sound.
  static constexpr int64_t kSpanFrames = 4800;

  ClipRing(int64_t capacity_frames, int channels)
      : capacity_(capacity_frames > 0 ? capacity_frames : 1),
        channels_(channels),
        data_(static_cast<size_t>(capacity_ * channels), 0),
        // Spans never overlap and each is kSpanFrames long or covers the
        // whole ring, so no more than this many reach into it at once.
        spans_(static_cast<size_t>(capacity_ / kSpanFrames + 3)) {}

  int64_t Capacity() const { return capacity_; }
  int Channels() const { return channels_; }
  // Frames held: what was written, up to the capacity.
  int64_t Size() const { return (std::min)(written_, capacity_); }
  // Every frame ever written, silence included: how far along it is.
  int64_t Written() const { return written_; }

  void Write(const int16_t* interleaved, int64_t frames) {
    // Only the newest capacity_ of a longer write can be kept.
    if (frames > capacity_) {
      interleaved += (frames - capacity_) * channels_;
      written_ += frames - capacity_;
      frames = capacity_;
    }
    while (frames > 0) {
      const int64_t at = written_ % capacity_;
      const int64_t run = (std::min)(frames, capacity_ - at);
      std::memcpy(&data_[at * channels_], interleaved,
                  static_cast<size_t>(run * channels_) * sizeof(int16_t));
      interleaved += run * channels_;
      written_ += run;
      frames -= run;
    }
  }

  void WriteSilence(int64_t frames) {
    if (frames <= 0) return;
    if (frames >= kSpanFrames || frames >= capacity_) {
      const int64_t end = written_ + frames;
      const int64_t begin = end - (std::min)(frames, capacity_);
      written_ = end;
      DropOldSpans();
      if (span_count_ < spans_.size()) {
        spans_[(span_head_ + span_count_) % spans_.size()] = {begin, end};
        ++span_count_;
        return;
      }
      // Cannot happen (see spans_); cleared rather than lost.
      written_ = begin;
      frames = end - begin;
    }
    while (frames > 0) {
      const int64_t at = written_ % capacity_;
      const int64_t run = (std::min)(frames, capacity_ - at);
      std::fill_n(&data_[at * channels_], run * channels_, int16_t{0});
      written_ += run;
      frames -= run;
    }
  }

  // Copies the newest min(max_frames, Size()) frames to out, oldest first.
  int64_t CopyNewest(int16_t* out, int64_t max_frames) const {
    const int64_t n = (std::min)(max_frames, Size());
    int64_t from = written_ - n;
    int64_t left = n;
    while (left > 0) {
      const int64_t at = from % capacity_;
      const int64_t run = (std::min)(left, capacity_ - at);
      std::memcpy(out, &data_[at * channels_],
                  static_cast<size_t>(run * channels_) * sizeof(int16_t));
      out += run * channels_;
      from += run;
      left -= run;
    }
    // The spans' frames hold whatever was there before: zeros instead.
    const int64_t first = written_ - n;
    int16_t* start = out - n * channels_;
    for (size_t i = 0; i < span_count_; ++i) {
      const Span& span = spans_[(span_head_ + i) % spans_.size()];
      const int64_t a = (std::max)(span.begin, first);
      const int64_t b = (std::min)(span.end, written_);
      if (a >= b) continue;
      std::fill_n(start + (a - first) * channels_, (b - a) * channels_,
                  int16_t{0});
    }
    return n;
  }

  // A ring of capacity_frames holding the newest of what this one holds.
  ClipRing Resized(int64_t capacity_frames) const {
    ClipRing next(capacity_frames, channels_);
    std::vector<int16_t> kept(
        static_cast<size_t>((std::min)(Size(), next.capacity_) * channels_));
    const int64_t n = CopyNewest(kept.data(), next.capacity_);
    next.Write(kept.data(), n);
    return next;
  }

 private:
  // Frames begin..end (counted as Written() counts them) read as silence.
  struct Span {
    int64_t begin = 0;
    int64_t end = 0;
  };

  // Forgets the spans written over since: those wholly older than the ring.
  void DropOldSpans() {
    while (span_count_ > 0 &&
           spans_[span_head_].end <= written_ - capacity_) {
      span_head_ = (span_head_ + 1) % spans_.size();
      --span_count_;
    }
  }

  int64_t capacity_;
  int channels_;
  std::vector<int16_t> data_;
  int64_t written_ = 0;
  // Oldest first, a fixed ring of its own: nothing is allocated on the
  // audio thread.
  std::vector<Span> spans_;
  size_t span_head_ = 0;
  size_t span_count_ = 0;
};

}  // namespace rift

#endif  // RIFT_CALL_CLIP_CLIP_RING_H_
