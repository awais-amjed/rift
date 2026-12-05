//! The CoreAudio, AudioToolbox and CoreFoundation declarations this module
//! uses, written out by hand: about twenty functions, which keeps bindgen out
//! of the cross-build. Every constant is as in the macOS 27.2 SDK's headers
//! (`CoreAudio/AudioHardware*.h`, `CoreAudioTypes/CoreAudioBaseTypes.h`,
//! `AudioToolbox/AudioUnitProperties.h`, `AudioToolbox/AUComponent.h`). The
//! structs' sizes and the constants are held against the SDK's by
//! `layout_check.c`, which runs only when named
//! (`scripts/macos/check_native.sh rust/src/coreaudio/layout_check.c`: run it
//! after changing this file), and the sizes against the same numbers here at
//! compile time. Neither checks field order or the functions' prototypes.

#![allow(non_upper_case_globals, non_snake_case, non_camel_case_types)]

use std::ffi::c_void;

pub(crate) type OSStatus = i32;
pub(crate) type AudioObjectID = u32;
pub(crate) type AudioUnit = *mut c_void;
pub(crate) type AudioComponent = *mut c_void;
pub(crate) type CFStringRef = *const c_void;

/// A four-character code, as the headers write `'dev#'`.
const fn code(name: &[u8; 4]) -> u32 {
    u32::from_be_bytes(*name)
}

// ── AudioHardware ──────────────────────────────────────────

pub(crate) const kAudioObjectSystemObject: AudioObjectID = 1;
pub(crate) const kAudioObjectUnknown: AudioObjectID = 0;

pub(crate) const kAudioObjectPropertyScopeGlobal: u32 = code(b"glob");
pub(crate) const kAudioObjectPropertyScopeInput: u32 = code(b"inpt");
pub(crate) const kAudioObjectPropertyScopeOutput: u32 = code(b"outp");
pub(crate) const kAudioObjectPropertyElementMain: u32 = 0;

pub(crate) const kAudioHardwarePropertyDevices: u32 = code(b"dev#");
pub(crate) const kAudioHardwarePropertyDefaultInputDevice: u32 = code(b"dIn ");
pub(crate) const kAudioHardwarePropertyDefaultOutputDevice: u32 = code(b"dOut");
/// Deprecated in the headers but still how a process tells the HAL to send
/// its notifications on a thread of its own rather than the main run loop,
/// which WebRTC's Mac audio module sets the same way.
pub(crate) const kAudioHardwarePropertyRunLoop: u32 = code(b"rnlp");

pub(crate) const kAudioObjectPropertyName: u32 = code(b"lnam");
pub(crate) const kAudioDevicePropertyDeviceUID: u32 = code(b"uid ");
pub(crate) const kAudioDevicePropertyDeviceIsAlive: u32 = code(b"livn");
pub(crate) const kAudioDevicePropertyTransportType: u32 = code(b"tran");
pub(crate) const kAudioDevicePropertyStreams: u32 = code(b"stm#");
pub(crate) const kAudioDevicePropertyStreamConfiguration: u32 = code(b"slay");
pub(crate) const kAudioDevicePropertyNominalSampleRate: u32 = code(b"nsrt");
pub(crate) const kAudioDevicePropertyDataSource: u32 = code(b"ssrc");
pub(crate) const kAudioDevicePropertyDataSourceNameForIDCFString: u32 = code(b"lscn");
pub(crate) const kAudioStreamPropertyDirection: u32 = code(b"sdir");
pub(crate) const kAudioStreamPropertyTerminalType: u32 = code(b"term");

#[repr(C)]
#[derive(Clone, Copy)]
pub(crate) struct AudioObjectPropertyAddress {
    pub mSelector: u32,
    pub mScope: u32,
    pub mElement: u32,
}

#[repr(C)]
pub(crate) struct AudioValueTranslation {
    pub mInputData: *mut c_void,
    pub mInputDataSize: u32,
    pub mOutputData: *mut c_void,
    pub mOutputDataSize: u32,
}

pub(crate) type AudioObjectPropertyListenerProc = unsafe extern "C" fn(
    inObjectID: AudioObjectID,
    inNumberAddresses: u32,
    inAddresses: *const AudioObjectPropertyAddress,
    inClientData: *mut c_void,
) -> OSStatus;

#[link(name = "CoreAudio", kind = "framework")]
extern "C" {
    pub(crate) fn AudioObjectGetPropertyDataSize(
        inObjectID: AudioObjectID,
        inAddress: *const AudioObjectPropertyAddress,
        inQualifierDataSize: u32,
        inQualifierData: *const c_void,
        outDataSize: *mut u32,
    ) -> OSStatus;
    pub(crate) fn AudioObjectGetPropertyData(
        inObjectID: AudioObjectID,
        inAddress: *const AudioObjectPropertyAddress,
        inQualifierDataSize: u32,
        inQualifierData: *const c_void,
        ioDataSize: *mut u32,
        outData: *mut c_void,
    ) -> OSStatus;
    pub(crate) fn AudioObjectSetPropertyData(
        inObjectID: AudioObjectID,
        inAddress: *const AudioObjectPropertyAddress,
        inQualifierDataSize: u32,
        inQualifierData: *const c_void,
        inDataSize: u32,
        inData: *const c_void,
    ) -> OSStatus;
    pub(crate) fn AudioObjectAddPropertyListener(
        inObjectID: AudioObjectID,
        inAddress: *const AudioObjectPropertyAddress,
        inListener: AudioObjectPropertyListenerProc,
        inClientData: *mut c_void,
    ) -> OSStatus;
}

// ── Audio units ────────────────────────────────────────────

pub(crate) const kAudioUnitType_Output: u32 = code(b"auou");
pub(crate) const kAudioUnitSubType_HALOutput: u32 = code(b"ahal");
pub(crate) const kAudioUnitSubType_DefaultOutput: u32 = code(b"def ");
pub(crate) const kAudioUnitManufacturer_Apple: u32 = code(b"appl");

pub(crate) const kAudioUnitProperty_StreamFormat: u32 = 8;
pub(crate) const kAudioUnitProperty_MaximumFramesPerSlice: u32 = 14;
pub(crate) const kAudioUnitProperty_SetRenderCallback: u32 = 23;
pub(crate) const kAudioOutputUnitProperty_CurrentDevice: u32 = 2000;
pub(crate) const kAudioOutputUnitProperty_EnableIO: u32 = 2003;
pub(crate) const kAudioOutputUnitProperty_SetInputCallback: u32 = 2005;

pub(crate) const kAudioUnitScope_Global: u32 = 0;
pub(crate) const kAudioUnitScope_Input: u32 = 1;
pub(crate) const kAudioUnitScope_Output: u32 = 2;

pub(crate) const kAudioFormatLinearPCM: u32 = code(b"lpcm");
pub(crate) const kAudioFormatFlagIsSignedInteger: u32 = 1 << 2;
pub(crate) const kAudioFormatFlagIsPacked: u32 = 1 << 3;

pub(crate) const kAudioUnitRenderAction_OutputIsSilence: u32 = 1 << 4;

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub(crate) struct AudioStreamBasicDescription {
    pub mSampleRate: f64,
    pub mFormatID: u32,
    pub mFormatFlags: u32,
    pub mBytesPerPacket: u32,
    pub mFramesPerPacket: u32,
    pub mBytesPerFrame: u32,
    pub mChannelsPerFrame: u32,
    pub mBitsPerChannel: u32,
    pub mReserved: u32,
}

#[repr(C)]
pub(crate) struct AudioComponentDescription {
    pub componentType: u32,
    pub componentSubType: u32,
    pub componentManufacturer: u32,
    pub componentFlags: u32,
    pub componentFlagsMask: u32,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub(crate) struct AudioBuffer {
    pub mNumberChannels: u32,
    pub mDataByteSize: u32,
    pub mData: *mut c_void,
}

/// One buffer's list. CoreAudio's has a flexible array; with interleaved
/// samples there is one buffer, and a longer list is walked by pointer.
#[repr(C)]
pub(crate) struct AudioBufferList {
    pub mNumberBuffers: u32,
    pub mBuffers: [AudioBuffer; 1],
}

/// `AudioTimeStamp`, which is only ever passed through.
pub(crate) type AudioTimeStamp = c_void;

pub(crate) type AURenderCallback = unsafe extern "C" fn(
    inRefCon: *mut c_void,
    ioActionFlags: *mut u32,
    inTimeStamp: *const AudioTimeStamp,
    inBusNumber: u32,
    inNumberFrames: u32,
    ioData: *mut AudioBufferList,
) -> OSStatus;

#[repr(C)]
pub(crate) struct AURenderCallbackStruct {
    pub inputProc: AURenderCallback,
    pub inputProcRefCon: *mut c_void,
}

#[link(name = "AudioToolbox", kind = "framework")]
extern "C" {
    pub(crate) fn AudioComponentFindNext(
        inComponent: AudioComponent,
        inDesc: *const AudioComponentDescription,
    ) -> AudioComponent;
    pub(crate) fn AudioComponentInstanceNew(
        inComponent: AudioComponent,
        outInstance: *mut AudioUnit,
    ) -> OSStatus;
    pub(crate) fn AudioComponentInstanceDispose(inInstance: AudioUnit) -> OSStatus;
    pub(crate) fn AudioUnitInitialize(inUnit: AudioUnit) -> OSStatus;
    pub(crate) fn AudioUnitUninitialize(inUnit: AudioUnit) -> OSStatus;
    pub(crate) fn AudioUnitSetProperty(
        inUnit: AudioUnit,
        inID: u32,
        inScope: u32,
        inElement: u32,
        inData: *const c_void,
        inDataSize: u32,
    ) -> OSStatus;
    pub(crate) fn AudioUnitGetProperty(
        inUnit: AudioUnit,
        inID: u32,
        inScope: u32,
        inElement: u32,
        outData: *mut c_void,
        ioDataSize: *mut u32,
    ) -> OSStatus;
    pub(crate) fn AudioUnitRender(
        inUnit: AudioUnit,
        ioActionFlags: *mut u32,
        inTimeStamp: *const AudioTimeStamp,
        inOutputBusNumber: u32,
        inNumberFrames: u32,
        ioData: *mut AudioBufferList,
    ) -> OSStatus;
    pub(crate) fn AudioOutputUnitStart(ci: AudioUnit) -> OSStatus;
    pub(crate) fn AudioOutputUnitStop(ci: AudioUnit) -> OSStatus;
}

// ── CoreFoundation ─────────────────────────────────────────

pub(crate) const kCFStringEncodingUTF8: u32 = 0x0800_0100;

#[link(name = "CoreFoundation", kind = "framework")]
extern "C" {
    pub(crate) fn CFStringGetLength(theString: CFStringRef) -> isize;
    pub(crate) fn CFStringGetMaximumSizeForEncoding(length: isize, encoding: u32) -> isize;
    pub(crate) fn CFStringGetCString(
        theString: CFStringRef,
        buffer: *mut std::ffi::c_char,
        bufferSize: isize,
        encoding: u32,
    ) -> u8;
    pub(crate) fn CFRelease(cf: *const c_void);
}

// ── Layouts, as the SDK has them (`layout_check.c` asserts the same) ──

const _: () = {
    assert!(std::mem::size_of::<AudioObjectPropertyAddress>() == 12);
    assert!(std::mem::size_of::<AudioStreamBasicDescription>() == 40);
    assert!(std::mem::size_of::<AudioComponentDescription>() == 20);
    assert!(std::mem::size_of::<AudioBuffer>() == 16);
    assert!(std::mem::size_of::<AudioBufferList>() == 24);
    assert!(std::mem::offset_of!(AudioBufferList, mBuffers) == 8);
    assert!(std::mem::size_of::<AURenderCallbackStruct>() == 16);
    assert!(std::mem::size_of::<AudioValueTranslation>() == 32);
    assert!(std::mem::offset_of!(AudioValueTranslation, mOutputData) == 16);
};
