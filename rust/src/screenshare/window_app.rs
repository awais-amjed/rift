//! The app a shared window belongs to, named as a person knows it and with
//! its icon (#24). Windows only: elsewhere the app is named from what the
//! desktop says (`LinuxAppIdentity` in Dart). Never the window's title, which
//! can name what is open in it.

/// An app: its name ("Google Chrome") and its icon as a PNG.
#[cfg_attr(not(target_os = "windows"), allow(dead_code))]
pub(crate) struct App {
    pub(crate) name: String,
    pub(crate) icon_png: Option<Vec<u8>>,
}

/// An icon's colour pixels (BGRA, as Windows hands them over) as RGBA.
/// An icon drawn before alpha existed has every alpha at zero and says what
/// is see-through in a separate mask instead ([`transparent`]: one flag a
/// pixel, true where the AND mask is set), so then the mask decides.
#[cfg_attr(not(target_os = "windows"), allow(dead_code))]
pub(crate) fn bgra_to_rgba(bgra: &[u8], transparent: Option<&[bool]>) -> Vec<u8> {
    let no_alpha = bgra.chunks_exact(4).all(|px| px[3] == 0);
    bgra.chunks_exact(4)
        .enumerate()
        .flat_map(|(i, px)| {
            let alpha = if !no_alpha {
                px[3]
            } else {
                match transparent.and_then(|mask| mask.get(i)) {
                    Some(true) => 0,
                    _ => 255,
                }
            };
            [px[2], px[1], px[0], alpha]
        })
        .collect()
}

#[cfg(target_os = "windows")]
pub(crate) fn of_pid(pid: u32) -> Option<App> {
    let path = windows_impl::exe_path(pid)?;
    let name = windows_impl::description(&path).or_else(|| {
        std::path::Path::new(&path)
            .file_stem()
            .map(|stem| stem.to_string_lossy().into_owned())
    })?;
    let name = name.trim().to_string();
    if name.is_empty() {
        return None;
    }
    Some(App {
        name,
        icon_png: windows_impl::icon_png(&path),
    })
}

#[cfg(target_os = "windows")]
mod windows_impl {
    use std::ffi::c_void;
    use std::io::Cursor;

    use windows::core::{HSTRING, PCWSTR, PWSTR};
    use windows::Win32::Foundation::CloseHandle;
    use windows::Win32::Graphics::Gdi::{
        DeleteObject, GetDC, GetDIBits, GetObjectW, ReleaseDC, BITMAP, BITMAPINFO,
        BITMAPINFOHEADER, BI_RGB, DIB_RGB_COLORS, HBITMAP, HGDIOBJ,
    };
    use windows::Win32::Storage::FileSystem::{
        GetFileVersionInfoSizeW, GetFileVersionInfoW, VerQueryValueW,
        FILE_FLAGS_AND_ATTRIBUTES,
    };
    use windows::Win32::System::Threading::{
        OpenProcess, QueryFullProcessImageNameW, PROCESS_NAME_WIN32,
        PROCESS_QUERY_LIMITED_INFORMATION,
    };
    use windows::Win32::UI::Shell::{SHGetFileInfoW, SHFILEINFOW, SHGFI_ICON, SHGFI_LARGEICON};
    use windows::Win32::UI::WindowsAndMessaging::{DestroyIcon, GetIconInfo, ICONINFO};

    /// The program [pid] runs.
    pub(super) fn exe_path(pid: u32) -> Option<String> {
        unsafe {
            let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid).ok()?;
            let mut buffer = vec![0u16; 1024];
            let mut len = buffer.len() as u32;
            let read = QueryFullProcessImageNameW(
                process,
                PROCESS_NAME_WIN32,
                PWSTR(buffer.as_mut_ptr()),
                &mut len,
            );
            let _ = CloseHandle(process);
            read.ok()?;
            Some(String::from_utf16_lossy(&buffer[..len as usize]))
        }
    }

    /// The program's own description ("Google Chrome"), in the first
    /// language its version block lists.
    pub(super) fn description(path: &str) -> Option<String> {
        unsafe {
            let wide = HSTRING::from(path);
            let size = GetFileVersionInfoSizeW(&wide, None);
            if size == 0 {
                return None;
            }
            let mut block = vec![0u8; size as usize];
            GetFileVersionInfoW(&wide, None, size, block.as_mut_ptr() as *mut c_void).ok()?;

            let mut translation: *mut c_void = std::ptr::null_mut();
            let mut len = 0u32;
            let found = VerQueryValueW(
                block.as_ptr() as *const c_void,
                &HSTRING::from("\\VarFileInfo\\Translation"),
                &mut translation,
                &mut len,
            );
            let (lang, codepage) = if found.as_bool() && len >= 4 && !translation.is_null() {
                let pair = translation as *const u16;
                (*pair, *pair.add(1))
            } else {
                (0x0409, 0x04b0)
            };

            let key = format!("\\StringFileInfo\\{lang:04x}{codepage:04x}\\FileDescription");
            let mut value: *mut c_void = std::ptr::null_mut();
            let mut chars = 0u32;
            let found = VerQueryValueW(
                block.as_ptr() as *const c_void,
                &HSTRING::from(key),
                &mut value,
                &mut chars,
            );
            if !found.as_bool() || value.is_null() || chars == 0 {
                return None;
            }
            let text = std::slice::from_raw_parts(value as *const u16, chars as usize);
            let end = text.iter().position(|&c| c == 0).unwrap_or(text.len());
            let name = String::from_utf16_lossy(&text[..end]).trim().to_string();
            (!name.is_empty()).then_some(name)
        }
    }

    /// The program's large icon (32 px) as a PNG.
    pub(super) fn icon_png(path: &str) -> Option<Vec<u8>> {
        unsafe {
            let mut info = SHFILEINFOW::default();
            let wide = HSTRING::from(path);
            let got = SHGetFileInfoW(
                PCWSTR(wide.as_ptr()),
                FILE_FLAGS_AND_ATTRIBUTES(0),
                Some(&mut info),
                std::mem::size_of::<SHFILEINFOW>() as u32,
                SHGFI_ICON | SHGFI_LARGEICON,
            );
            if got == 0 || info.hIcon.is_invalid() {
                return None;
            }
            let mut icon = ICONINFO::default();
            let read = GetIconInfo(info.hIcon, &mut icon);
            let png = if read.is_ok() {
                let png = pixels_of(icon.hbmColor, icon.hbmMask);
                if !icon.hbmColor.is_invalid() {
                    let _ = DeleteObject(HGDIOBJ(icon.hbmColor.0));
                }
                if !icon.hbmMask.is_invalid() {
                    let _ = DeleteObject(HGDIOBJ(icon.hbmMask.0));
                }
                png
            } else {
                None
            };
            let _ = DestroyIcon(info.hIcon);
            png
        }
    }

    unsafe fn pixels_of(color: HBITMAP, mask: HBITMAP) -> Option<Vec<u8>> {
        if color.is_invalid() {
            return None;
        }
        let mut bitmap = BITMAP::default();
        let wrote = GetObjectW(
            HGDIOBJ(color.0),
            std::mem::size_of::<BITMAP>() as i32,
            Some(&mut bitmap as *mut BITMAP as *mut c_void),
        );
        let (width, height) = (bitmap.bmWidth, bitmap.bmHeight);
        if wrote == 0 || width <= 0 || height <= 0 || width > 256 || height > 256 {
            return None;
        }
        let bgra = read_32bpp(color, width, height)?;
        let transparent = if mask.is_invalid() {
            None
        } else {
            read_32bpp(mask, width, height).map(|m| {
                m.chunks_exact(4).map(|px| px[0] != 0).collect::<Vec<bool>>()
            })
        };
        let rgba = super::bgra_to_rgba(&bgra, transparent.as_deref());
        let image = image::RgbaImage::from_raw(width as u32, height as u32, rgba)?;
        let mut out = Cursor::new(Vec::new());
        image.write_to(&mut out, image::ImageFormat::Png).ok()?;
        Some(out.into_inner())
    }

    /// [bitmap] as top-down 32-bit pixels.
    unsafe fn read_32bpp(bitmap: HBITMAP, width: i32, height: i32) -> Option<Vec<u8>> {
        let dc = GetDC(None);
        let mut info = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER {
                biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: width,
                biHeight: -height,
                biPlanes: 1,
                biBitCount: 32,
                biCompression: BI_RGB.0,
                ..Default::default()
            },
            ..Default::default()
        };
        let mut pixels = vec![0u8; (width * height * 4) as usize];
        let lines = GetDIBits(
            dc,
            bitmap,
            0,
            height as u32,
            Some(pixels.as_mut_ptr() as *mut c_void),
            &mut info,
            DIB_RGB_COLORS,
        );
        ReleaseDC(None, dc);
        (lines == height).then_some(pixels)
    }
}

#[cfg(test)]
mod tests {
    use super::bgra_to_rgba;

    #[test]
    fn bgra_to_rgba_swaps_channels_and_keeps_alpha() {
        let out = bgra_to_rgba(&[10, 20, 30, 128, 1, 2, 3, 0], None);
        assert_eq!(out, vec![30, 20, 10, 128, 3, 2, 1, 0]);
    }

    #[test]
    fn bgra_to_rgba_uses_mask_when_alpha_empty() {
        let out = bgra_to_rgba(&[10, 20, 30, 0, 1, 2, 3, 0], Some(&[false, true]));
        assert_eq!(out, vec![30, 20, 10, 255, 3, 2, 1, 0]);
    }

    #[test]
    fn bgra_to_rgba_without_alpha_or_mask_is_opaque() {
        let out = bgra_to_rgba(&[10, 20, 30, 0], None);
        assert_eq!(out, vec![30, 20, 10, 255]);
    }
}
