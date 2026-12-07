// Holds the SDK's struct layouts against the numbers coreaudio/sys.rs asserts
// for its hand-written copies, and its constants against the headers. Never
// built into anything: scripts/macos/check_native.sh compiles it for the Mac,
// and a mismatch fails there.
//
//   scripts/macos/check_native.sh rust/src/coreaudio/layout_check.c

#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stddef.h>

_Static_assert(sizeof(AudioObjectPropertyAddress) == 12, "AudioObjectPropertyAddress");
_Static_assert(sizeof(AudioStreamBasicDescription) == 40, "AudioStreamBasicDescription");
_Static_assert(sizeof(AudioComponentDescription) == 20, "AudioComponentDescription");
_Static_assert(sizeof(AudioBuffer) == 16, "AudioBuffer");
_Static_assert(sizeof(AudioBufferList) == 24, "AudioBufferList");
_Static_assert(offsetof(AudioBufferList, mBuffers) == 8, "AudioBufferList.mBuffers");
_Static_assert(sizeof(AURenderCallbackStruct) == 16, "AURenderCallbackStruct");
_Static_assert(sizeof(AudioValueTranslation) == 32, "AudioValueTranslation");
_Static_assert(offsetof(AudioValueTranslation, mOutputData) == 16,
               "AudioValueTranslation.mOutputData");

// The constants sys.rs writes as four-character codes or numbers.
_Static_assert(kAudioObjectSystemObject == 1, "");
_Static_assert(kAudioObjectUnknown == 0, "");
_Static_assert(kAudioObjectPropertyScopeGlobal == 'glob', "");
_Static_assert(kAudioObjectPropertyScopeInput == 'inpt', "");
_Static_assert(kAudioObjectPropertyScopeOutput == 'outp', "");
_Static_assert(kAudioObjectPropertyElementMain == 0, "");
_Static_assert(kAudioHardwarePropertyDevices == 'dev#', "");
_Static_assert(kAudioHardwarePropertyDefaultInputDevice == 'dIn ', "");
_Static_assert(kAudioHardwarePropertyDefaultOutputDevice == 'dOut', "");
_Static_assert(kAudioHardwarePropertyRunLoop == 'rnlp', "");
_Static_assert(kAudioObjectPropertyName == 'lnam', "");
_Static_assert(kAudioDevicePropertyDeviceUID == 'uid ', "");
_Static_assert(kAudioDevicePropertyDeviceIsAlive == 'livn', "");
_Static_assert(kAudioDevicePropertyTransportType == 'tran', "");
_Static_assert(kAudioDevicePropertyStreams == 'stm#', "");
_Static_assert(kAudioDevicePropertyStreamConfiguration == 'slay', "");
_Static_assert(kAudioDevicePropertyNominalSampleRate == 'nsrt', "");
_Static_assert(kAudioDevicePropertyDataSource == 'ssrc', "");
_Static_assert(kAudioDevicePropertyDataSourceNameForIDCFString == 'lscn', "");
_Static_assert(kAudioStreamPropertyDirection == 'sdir', "");
_Static_assert(kAudioStreamPropertyTerminalType == 'term', "");
_Static_assert(kAudioDeviceTransportTypeUnknown == 0, "");
_Static_assert(kAudioDeviceTransportTypeAggregate == 'grup', "");
_Static_assert(kAudioDeviceTransportTypeVirtual == 'virt', "");
_Static_assert(kAudioStreamTerminalTypeUnknown == 0, "");
_Static_assert(kAudioUnitType_Output == 'auou', "");
_Static_assert(kAudioUnitSubType_HALOutput == 'ahal', "");
_Static_assert(kAudioUnitSubType_DefaultOutput == 'def ', "");
_Static_assert(kAudioUnitManufacturer_Apple == 'appl', "");
_Static_assert(kAudioUnitProperty_StreamFormat == 8, "");
_Static_assert(kAudioUnitProperty_MaximumFramesPerSlice == 14, "");
_Static_assert(kAudioUnitProperty_SetRenderCallback == 23, "");
_Static_assert(kAudioOutputUnitProperty_CurrentDevice == 2000, "");
_Static_assert(kAudioOutputUnitProperty_EnableIO == 2003, "");
_Static_assert(kAudioOutputUnitProperty_SetInputCallback == 2005, "");
_Static_assert(kAudioUnitScope_Global == 0, "");
_Static_assert(kAudioUnitScope_Input == 1, "");
_Static_assert(kAudioUnitScope_Output == 2, "");
_Static_assert(kAudioFormatLinearPCM == 'lpcm', "");
_Static_assert(kAudioFormatFlagIsSignedInteger == 4, "");
_Static_assert(kAudioFormatFlagIsPacked == 8, "");
_Static_assert(kAudioUnitRenderAction_OutputIsSilence == 16, "");
_Static_assert(kCFStringEncodingUTF8 == 0x08000100, "");
