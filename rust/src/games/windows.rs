//! A Windows program's own icon, and where a program runs from.

use std::ffi::c_void;

use windows::core::PCWSTR;
use windows::Win32::Graphics::Gdi::{
    DeleteObject, GetDC, GetDIBits, GetObjectW, ReleaseDC, BITMAP, BITMAPINFO, BITMAPINFOHEADER,
    BI_RGB, DIB_RGB_COLORS, HBITMAP, HGDIOBJ,
};
use windows::Win32::UI::Shell::SHDefExtractIconW;
use windows::Win32::UI::WindowsAndMessaging::{DestroyIcon, GetIconInfo, HICON, ICONINFO};

/// Where the process runs from, asked with the least rights Windows has for
/// it. `sysinfo` asks with more, which a game run as administrator or behind
/// an anti-cheat refuses, and then has no path at all.
pub(super) fn image_path(pid: u32) -> Option<String> {
    use windows::core::PWSTR;
    use windows::Win32::Foundation::CloseHandle;
    use windows::Win32::System::Threading::{
        OpenProcess, QueryFullProcessImageNameW, PROCESS_NAME_WIN32,
        PROCESS_QUERY_LIMITED_INFORMATION,
    };
    // SAFETY: the handle is closed below; the buffer outlives the call and
    // `size` is its length in characters.
    unsafe {
        let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid).ok()?;
        let mut buffer = [0u16; 1024];
        let mut size = buffer.len() as u32;
        let read = QueryFullProcessImageNameW(
            process,
            PROCESS_NAME_WIN32,
            PWSTR(buffer.as_mut_ptr()),
            &mut size,
        );
        let _ = CloseHandle(process);
        read.ok()?;
        let path = String::from_utf16_lossy(&buffer[..size as usize]);
        (!path.is_empty()).then_some(path)
    }
}

/// The program's own icon at 64 pixels, as a PNG.
pub(super) fn exe_icon(exe: &str) -> Option<Vec<u8>> {
    const SIZE: u32 = 64;
    let wide: Vec<u16> = exe.encode_utf16().chain(Some(0)).collect();
    let mut icon = HICON::default();
    // SAFETY: `wide` is a terminated string that outlives the call; the icon
    // it hands back is destroyed below.
    unsafe {
        SHDefExtractIconW(PCWSTR(wide.as_ptr()), 0, 0, Some(&mut icon), None, SIZE)
            .ok()
            .ok()?;
    }
    if icon.is_invalid() {
        return None;
    }
    let pixels = icon_pixels(icon);
    // SAFETY: the icon came from SHDefExtractIconW and is not used again.
    unsafe {
        let _ = DestroyIcon(icon);
    }
    let (width, height, rgba) = pixels?;
    let image = image::RgbaImage::from_raw(width, height, rgba)?;
    let mut png = Vec::new();
    image
        .write_to(&mut std::io::Cursor::new(&mut png), image::ImageFormat::Png)
        .ok()?;
    Some(png)
}

/// An icon's colours, top row first, as RGBA. An icon with no alpha of its
/// own (an old one) takes it from its mask.
fn icon_pixels(icon: HICON) -> Option<(u32, u32, Vec<u8>)> {
    let mut info = ICONINFO::default();
    // SAFETY: `info` is written by the call; both bitmaps it hands back are
    // deleted before returning.
    unsafe {
        GetIconInfo(icon, &mut info).ok()?;
        let read = (|| {
            if info.hbmColor.is_invalid() {
                return None;
            }
            let (width, height) = bitmap_size(info.hbmColor)?;
            let mut rgba = bitmap_bgra(info.hbmColor, width, height)?;
            if rgba.chunks_exact(4).all(|pixel| pixel[3] == 0) {
                let mask = bitmap_bgra(info.hbmMask, width, height)?;
                for (pixel, mask) in rgba.chunks_exact_mut(4).zip(mask.chunks_exact(4)) {
                    pixel[3] = if mask[0] == 0 { 255 } else { 0 };
                }
            }
            for pixel in rgba.chunks_exact_mut(4) {
                pixel.swap(0, 2);
            }
            Some((width as u32, height as u32, rgba))
        })();
        let _ = DeleteObject(HGDIOBJ(info.hbmColor.0));
        let _ = DeleteObject(HGDIOBJ(info.hbmMask.0));
        read
    }
}

/// # Safety
/// `bitmap` must be a live bitmap.
unsafe fn bitmap_size(bitmap: HBITMAP) -> Option<(i32, i32)> {
    let mut described = BITMAP::default();
    let written = GetObjectW(
        HGDIOBJ(bitmap.0),
        std::mem::size_of::<BITMAP>() as i32,
        Some(&mut described as *mut BITMAP as *mut c_void),
    );
    (written > 0 && described.bmWidth > 0 && described.bmHeight > 0)
        .then_some((described.bmWidth, described.bmHeight))
}

/// A bitmap's pixels as 32-bit BGRA, top row first.
///
/// # Safety
/// `bitmap` must be a live bitmap.
unsafe fn bitmap_bgra(bitmap: HBITMAP, width: i32, height: i32) -> Option<Vec<u8>> {
    let mut header = BITMAPINFO {
        bmiHeader: BITMAPINFOHEADER {
            biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
            biWidth: width,
            // Negative: top row first.
            biHeight: -height,
            biPlanes: 1,
            biBitCount: 32,
            biCompression: BI_RGB.0,
            ..Default::default()
        },
        ..Default::default()
    };
    let mut pixels = vec![0u8; (width * height * 4) as usize];
    let screen = GetDC(None);
    let rows = GetDIBits(
        screen,
        bitmap,
        0,
        height as u32,
        Some(pixels.as_mut_ptr() as *mut c_void),
        &mut header,
        DIB_RGB_COLORS,
    );
    ReleaseDC(None, screen);
    (rows == height).then_some(pixels)
}
