// A sound decoded whole from memory, for the cue player (av_clip.h): a
// soundboard clip in any format the Mac reads, through Extended Audio File
// Services over an audio file whose reads are answered from the bytes.
#include <AudioToolbox/AudioToolbox.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "av_clip.h"

typedef struct {
  const uint8_t *bytes;
  size_t size;
} Memory;

static OSStatus ReadMemory(void *client, SInt64 position, UInt32 count,
                           void *out, UInt32 *read) {
  const Memory *memory = client;
  if (position < 0 || (uint64_t)position >= memory->size) {
    *read = 0;
    return noErr;
  }
  size_t n = memory->size - (size_t)position;
  if (n > count) n = count;
  memcpy(out, memory->bytes + position, n);
  *read = (UInt32)n;
  return noErr;
}

static SInt64 SizeOfMemory(void *client) {
  return (SInt64)((const Memory *)client)->size;
}

static int32_t Fail(char *why, size_t why_size, const char *what,
                    OSStatus status) {
  if (why != NULL && why_size > 0) {
    snprintf(why, why_size, "%s (%d)", what, (int)status);
  }
  return -1;
}

// Frames read per call.
enum { kFramesPerRead = 4096 };

int32_t rift_av_decode_sound(const uint8_t *bytes, size_t size,
                             uint32_t max_ms, int16_t **samples,
                             size_t *frames, uint16_t *channels,
                             uint32_t *rate, char *why, size_t why_size) {
  *samples = NULL;
  *frames = 0;
  Memory memory = {bytes, size};
  AudioFileID file = NULL;
  OSStatus status = AudioFileOpenWithCallbacks(&memory, ReadMemory, NULL,
                                               SizeOfMemory, NULL, 0, &file);
  if (status != noErr) {
    return Fail(why, why_size, "Not a sound this Mac reads", status);
  }
  ExtAudioFileRef sound = NULL;
  status = ExtAudioFileWrapAudioFileID(file, false, &sound);
  if (status != noErr) {
    AudioFileClose(file);
    return Fail(why, why_size, "The sound would not open", status);
  }
  AudioStreamBasicDescription stored = {0};
  UInt32 stored_size = sizeof stored;
  status = ExtAudioFileGetProperty(sound, kExtAudioFileProperty_FileDataFormat,
                                   &stored_size, &stored);
  // Everything held is sized from the rate the file states, and the file
  // comes from someone else: an absurd rate would lift the length cap
  // (sound_ogg.rs, check_shape, keeps the same range).
  if (status != noErr || stored.mChannelsPerFrame == 0 ||
      !(stored.mSampleRate >= 1000 && stored.mSampleRate <= 384000)) {
    ExtAudioFileDispose(sound);
    AudioFileClose(file);
    return Fail(why, why_size, "The sound says no format it can be played in", status);
  }
  const UInt32 count = stored.mChannelsPerFrame;
  // One or two channels: the first two of a file with more.
  const UInt32 out_channels = count > 2 ? 2 : count;
  AudioStreamBasicDescription pcm = {
      .mSampleRate = stored.mSampleRate,
      .mFormatID = kAudioFormatLinearPCM,
      .mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
      .mBytesPerPacket = 2 * out_channels,
      .mFramesPerPacket = 1,
      .mBytesPerFrame = 2 * out_channels,
      .mChannelsPerFrame = out_channels,
      .mBitsPerChannel = 16,
  };
  status = ExtAudioFileSetProperty(sound, kExtAudioFileProperty_ClientDataFormat,
                                   sizeof pcm, &pcm);
  if (status != noErr) {
    ExtAudioFileDispose(sound);
    AudioFileClose(file);
    return Fail(why, why_size, "The sound would not decode", status);
  }
  const uint64_t most = (uint64_t)max_ms * (uint64_t)stored.mSampleRate / 1000;
  size_t held = 0, room = 0;
  int16_t *out = NULL;
  while (held < most) {
    if (room - held < kFramesPerRead) {
      size_t grown = room == 0 ? 4 * kFramesPerRead : room * 2;
      if (grown > most) grown = (size_t)most;
      if (grown - held < kFramesPerRead) grown = held + kFramesPerRead;
      int16_t *bigger = realloc(out, grown * out_channels * sizeof(int16_t));
      if (bigger == NULL) {
        free(out);
        ExtAudioFileDispose(sound);
        AudioFileClose(file);
        return Fail(why, why_size, "No memory for the sound", 0);
      }
      out = bigger;
      room = grown;
    }
    UInt32 want = kFramesPerRead;
    if (most - held < want) want = (UInt32)(most - held);
    AudioBufferList list;
    list.mNumberBuffers = 1;
    list.mBuffers[0].mNumberChannels = out_channels;
    list.mBuffers[0].mDataByteSize = want * 2 * out_channels;
    list.mBuffers[0].mData = out + held * out_channels;
    UInt32 got = want;
    status = ExtAudioFileRead(sound, &got, &list);
    if (status != noErr) {
      free(out);
      ExtAudioFileDispose(sound);
      AudioFileClose(file);
      return Fail(why, why_size, "The sound would not decode", status);
    }
    if (got == 0) break;
    held += got;
  }
  ExtAudioFileDispose(sound);
  AudioFileClose(file);
  if (held == 0) {
    free(out);
    return Fail(why, why_size, "The sound is empty", 0);
  }
  *samples = out;
  *frames = held;
  *channels = (uint16_t)out_channels;
  *rate = (uint32_t)stored.mSampleRate;
  return 0;
}
