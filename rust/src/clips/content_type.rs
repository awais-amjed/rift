//! What kind of file a chat video or sound is, from its first bytes, as
//! AVFoundation is told it. A file read from memory through a resource
//! loader has no name to go by: AVFoundation plays it only as the type the
//! loader names, a Uniform Type Identifier. None for a file it has no reader
//! for (Ogg, WebM and Matroska, AVI), which the card then says cannot play.

/// How many bytes [`of`] looks at.
pub(crate) const HEAD: usize = 12;

/// The type of a file starting with `head` ([`HEAD`] bytes, fewer for a
/// shorter file).
pub(crate) fn of(head: &[u8]) -> Option<&'static str> {
    let at = |from: usize, bytes: &[u8]| head.get(from..from + bytes.len()) == Some(bytes);
    // ISO base media (MP4, QuickTime, 3GP): a box size, then its name.
    if at(4, b"ftyp") {
        let brand = head.get(8..12)?;
        return Some(match brand {
            b"qt  " => "com.apple.quicktime-movie",
            b"M4A " | b"M4B " => "com.apple.m4a-audio",
            b"M4V " | b"M4VH" | b"M4VP" => "com.apple.m4v-video",
            _ if brand.starts_with(b"3gp") => "public.3gpp",
            _ if brand.starts_with(b"3g2") => "public.3gpp2",
            _ => "public.mpeg-4",
        });
    }
    if [b"moov", b"mdat", b"wide", b"free", b"skip"]
        .iter()
        .any(|atom| at(4, *atom))
    {
        return Some("com.apple.quicktime-movie");
    }
    if at(0, b"RIFF") && at(8, b"WAVE") {
        return Some("com.microsoft.waveform-audio");
    }
    if at(0, b"FORM") && at(8, b"AIFF") {
        return Some("public.aiff-audio");
    }
    if at(0, b"FORM") && at(8, b"AIFC") {
        return Some("public.aifc-audio");
    }
    if at(0, b"caff") {
        return Some("com.apple.coreaudio-format");
    }
    if at(0, b"fLaC") {
        return Some("org.xiph.flac");
    }
    if at(0, b"ID3") {
        return Some("public.mp3");
    }
    // A bare MPEG audio frame: eleven bits of sync, then the version and the
    // layer, 00 for ADTS's AAC and anything else for MP3's layers.
    if let [0xff, second, ..] = *head {
        if second & 0xe0 == 0xe0 {
            return Some(if second & 0x06 == 0 {
                "public.aac-audio"
            } else {
                "public.mp3"
            });
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    fn iso(brand: &[u8; 4]) -> Vec<u8> {
        let mut head = vec![0, 0, 0, 0x20];
        head.extend_from_slice(b"ftyp");
        head.extend_from_slice(brand);
        head
    }

    #[test]
    fn mp4_and_its_kin_by_their_brand() {
        assert_eq!(of(&iso(b"isom")), Some("public.mpeg-4"));
        assert_eq!(of(&iso(b"mp42")), Some("public.mpeg-4"));
        assert_eq!(of(&iso(b"qt  ")), Some("com.apple.quicktime-movie"));
        assert_eq!(of(&iso(b"M4A ")), Some("com.apple.m4a-audio"));
        assert_eq!(of(&iso(b"M4V ")), Some("com.apple.m4v-video"));
        assert_eq!(of(&iso(b"3gp5")), Some("public.3gpp"));
        assert_eq!(of(&iso(b"3g2a")), Some("public.3gpp2"));
    }

    #[test]
    fn an_old_quicktime_file_starts_with_its_atoms() {
        assert_eq!(
            of(b"\0\0\0\x08wide\0\0\0\0"),
            Some("com.apple.quicktime-movie")
        );
        assert_eq!(
            of(b"\0\0\x01\0moov\0\0\0\0"),
            Some("com.apple.quicktime-movie")
        );
        assert_eq!(
            of(b"\0\0\x01\0mdat\0\0\0\0"),
            Some("com.apple.quicktime-movie")
        );
    }

    #[test]
    fn sound_files() {
        assert_eq!(
            of(b"RIFF\0\0\0\0WAVE"),
            Some("com.microsoft.waveform-audio")
        );
        assert_eq!(of(b"FORM\0\0\0\0AIFF"), Some("public.aiff-audio"));
        assert_eq!(of(b"FORM\0\0\0\0AIFC"), Some("public.aifc-audio"));
        assert_eq!(of(b"caff\0\x01\0\0"), Some("com.apple.coreaudio-format"));
        assert_eq!(of(b"fLaC\0\0\0\x22"), Some("org.xiph.flac"));
        assert_eq!(of(b"ID3\x04\0\0"), Some("public.mp3"));
    }

    #[test]
    fn bare_mpeg_audio_frames_are_mp3_or_aac_by_their_layer() {
        // MPEG-1 layer III, the frame sync and then 01 for the layer.
        assert_eq!(of(&[0xff, 0xfb, 0x90, 0x00]), Some("public.mp3"));
        // ADTS: the same sync with layer 00.
        assert_eq!(of(&[0xff, 0xf1, 0x50, 0x80]), Some("public.aac-audio"));
        assert_eq!(of(&[0xff, 0xf9, 0x50, 0x80]), Some("public.aac-audio"));
    }

    #[test]
    fn the_head_read_holds_every_mark_looked_at() {
        let head = iso(b"M4A ");
        assert_eq!(head.len(), HEAD);
        assert_eq!(of(&head[..HEAD]), Some("com.apple.m4a-audio"));
        assert_eq!(
            of(&head[..HEAD - 1]),
            None,
            "a brand cut short says nothing"
        );
    }

    #[test]
    fn what_avfoundation_cannot_read_has_no_type() {
        assert_eq!(of(b"OggS\0\x02\0\0"), None);
        assert_eq!(of(&[0x1a, 0x45, 0xdf, 0xa3, 0x01]), None, "WebM, Matroska");
        assert_eq!(of(b"RIFF\0\0\0\0AVI "), None);
        assert_eq!(of(b"FORM\0\0\0\0ILBM"), None);
        assert_eq!(of(b"hello world!"), None);
        assert_eq!(of(&[]), None);
        assert_eq!(of(&[0xff]), None, "too short to say");
    }
}
