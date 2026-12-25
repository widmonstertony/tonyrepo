//! Pure-Rust Steam CDN chunk & manifest decompressor for iOS/iPadOS.
//! Ported directly from WallpaperMachine/Renderer/Bridge/src/steam_content.rs.
//! Supports Steam's three containers: VSZa (zstd), VZa (raw LZMA VZip), and PK\x03\x04 (zip).

use std::io::Read;
use std::ptr;
use std::slice;

const ZSTD_HEADER: &[u8] = b"VSZa";
const ZSTD_FOOTER: &[u8] = b"zsv";
const VZIP_HEADER: &[u8] = b"VZa";
const VZIP_FOOTER: &[u8] = b"zv";
const ZIP_HEADER: &[u8] = b"PK\x03\x04";
const ZIP_END_OF_DIRECTORY: &[u8] = b"PK\x05\x06";
const ZIP_DIRECTORY_ENTRY: &[u8] = b"PK\x01\x02";
const MAX_UNPACKED: usize = 512 * 1024 * 1024;

pub fn decompress_steam_content(data: &[u8]) -> Result<Vec<u8>, String> {
    if data.starts_with(ZSTD_HEADER) {
        unpack_zstd(data)
    } else if data.starts_with(VZIP_HEADER) {
        unpack_vzip(data)
    } else if data.starts_with(ZIP_HEADER) {
        unpack_zip(data)
    } else {
        let head: Vec<String> = data.iter().take(4).map(|b| format!("{b:02x}")).collect();
        Err(format!("unknown Steam content container (starts {})", head.join(" ")))
    }
}

fn u16_at(data: &[u8], offset: usize) -> Result<u16, String> {
    data.get(offset..offset + 2)
        .map(|b| u16::from_le_bytes([b[0], b[1]]))
        .ok_or_else(|| "Steam content is truncated".to_string())
}

fn u32_at(data: &[u8], offset: usize) -> Result<u32, String> {
    data.get(offset..offset + 4)
        .map(|b| u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
        .ok_or_else(|| "Steam content is truncated".to_string())
}

fn checked_size(declared: u32) -> Result<usize, String> {
    let size = usize::try_from(declared).map_err(|_| "declared size does not fit".to_string())?;
    if size > MAX_UNPACKED {
        return Err(format!("declared size {size} exceeds maximum"));
    }
    Ok(size)
}

fn verify(output: Vec<u8>, size: usize, crc: u32, format: &str) -> Result<Vec<u8>, String> {
    if output.len() != size {
        return Err(format!("{format}: unpacked {} bytes, expected {size}", output.len()));
    }
    let mut hasher = flate2::Crc::new();
    hasher.update(&output);
    if hasher.sum() != crc {
        return Err(format!("{format}: CRC mismatch"));
    }
    Ok(output)
}

fn unpack_zstd(data: &[u8]) -> Result<Vec<u8>, String> {
    const FOOTER_LEN: usize = 15;
    if data.len() < ZSTD_HEADER.len() + 4 + FOOTER_LEN || !data.ends_with(ZSTD_FOOTER) {
        return Err("zstd: missing footer".to_string());
    }
    let footer = data.len() - FOOTER_LEN;
    let crc = u32_at(data, footer)?;
    let size = checked_size(u32_at(data, footer + 4)?)?;
    let mut frame = &data[ZSTD_HEADER.len() + 4..footer];
    let mut decoder = ruzstd::decoding::StreamingDecoder::new(&mut frame)
        .map_err(|e| format!("zstd: {e}"))?;
    let mut output = Vec::with_capacity(size);
    decoder
        .by_ref()
        .take(MAX_UNPACKED as u64 + 1)
        .read_to_end(&mut output)
        .map_err(|e| format!("zstd: {e}"))?;
    verify(output, size, crc, "zstd")
}

fn unpack_vzip(data: &[u8]) -> Result<Vec<u8>, String> {
    const PROPERTIES_AT: usize = 7;
    const FOOTER_LEN: usize = 10;
    if data.len() < PROPERTIES_AT + 5 + FOOTER_LEN || !data.ends_with(VZIP_FOOTER) {
        return Err("VZip: missing footer".to_string());
    }
    let footer = data.len() - FOOTER_LEN;
    let crc = u32_at(data, footer)?;
    let declared = u32_at(data, footer + 4)?;
    let size = checked_size(declared)?;
    let mut stream = Vec::with_capacity(footer - PROPERTIES_AT + 8);
    stream.extend_from_slice(&data[PROPERTIES_AT..PROPERTIES_AT + 5]);
    stream.extend_from_slice(&u64::from(declared).to_le_bytes());
    stream.extend_from_slice(&data[PROPERTIES_AT + 5..footer]);
    let mut output = Vec::with_capacity(size);
    lzma_rs::lzma_decompress(&mut stream.as_slice(), &mut output)
        .map_err(|e| format!("VZip: {e}"))?;
    verify(output, size, crc, "VZip")
}

fn unpack_zip(data: &[u8]) -> Result<Vec<u8>, String> {
    const END_LEN: usize = 22;
    let end = data
        .len()
        .checked_sub(END_LEN)
        .and_then(|last| (0..=last).rev().find(|&at| data[at..].starts_with(ZIP_END_OF_DIRECTORY)))
        .ok_or_else(|| "zip: no end of central directory".to_string())?;
    let directory = usize::try_from(u32_at(data, end + 16)?).map_err(|_| "zip: bad offset".to_string())?;
    if !data.get(directory..).is_some_and(|rest| rest.starts_with(ZIP_DIRECTORY_ENTRY)) {
        return Err("zip: no central directory entry".to_string());
    }
    let method = u16_at(data, directory + 10)?;
    let crc = u32_at(data, directory + 16)?;
    let compressed = usize::try_from(u32_at(data, directory + 20)?).map_err(|_| "zip: bad size".to_string())?;
    let size = checked_size(u32_at(data, directory + 24)?)?;
    let local = usize::try_from(u32_at(data, directory + 42)?).map_err(|_| "zip: bad offset".to_string())?;
    if !data.get(local..).is_some_and(|rest| rest.starts_with(ZIP_HEADER)) {
        return Err("zip: no local header".to_string());
    }
    let start = local + 30 + usize::from(u16_at(data, local + 26)?) + usize::from(u16_at(data, local + 28)?);
    let body = data
        .get(start..start + compressed)
        .ok_or_else(|| "zip: entry is truncated".to_string())?;
    let output = match method {
        0 => body.to_vec(),
        8 => {
            let mut output = Vec::with_capacity(size);
            flate2::read::DeflateDecoder::new(body)
                .take(MAX_UNPACKED as u64 + 1)
                .read_to_end(&mut output)
                .map_err(|e| format!("zip: {e}"))?;
            output
        }
        other => return Err(format!("zip: unsupported method {other}")),
    };
    verify(output, size, crc, "zip")
}

#[no_mangle]
pub unsafe extern "C" fn wm_decompress_steam_content(
    in_ptr: *const u8,
    in_len: usize,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
    err_buf: *mut u8,
    err_buf_len: usize,
) -> i32 {
    if out_ptr.is_null() || out_len.is_null() {
        return -1;
    }
    *out_ptr = ptr::null_mut();
    *out_len = 0;

    let input = if in_ptr.is_null() || in_len == 0 {
        &[][..]
    } else {
        slice::from_raw_parts(in_ptr, in_len)
    };

    match decompress_steam_content(input) {
        Ok(mut vec) => {
            vec.shrink_to_fit();
            let len = vec.len();
            let ptr = vec.as_mut_ptr();
            std::mem::forget(vec);
            *out_ptr = ptr;
            *out_len = len;
            0
        }
        Err(msg) => {
            if !err_buf.is_null() && err_buf_len > 0 {
                let bytes = msg.as_bytes();
                let copy_len = bytes.len().min(err_buf_len - 1);
                ptr::copy_nonoverlapping(bytes.as_ptr(), err_buf, copy_len);
                *err_buf.add(copy_len) = 0;
            }
            1
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn wm_steam_free(ptr: *mut u8, len: usize) {
    if !ptr.is_null() {
        let _ = Vec::from_raw_parts(ptr, len, len);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    fn sample() -> Vec<u8> {
        (0..70_000u32).flat_map(|i| (i % 251).to_le_bytes()).collect()
    }
    fn crc(data: &[u8]) -> u32 {
        let mut h = flate2::Crc::new();
        h.update(data);
        h.sum()
    }
    fn footer(data: &[u8]) -> Vec<u8> {
        let mut f = crc(data).to_le_bytes().to_vec();
        f.extend_from_slice(&u32::try_from(data.len()).unwrap().to_le_bytes());
        f
    }
    fn zstd(data: &[u8]) -> Vec<u8> {
        let frame = ruzstd::encoding::compress_to_vec(data, ruzstd::encoding::CompressionLevel::Fastest);
        let mut packed = b"VSZa\0\0\0\0".to_vec();
        packed.extend_from_slice(&frame);
        packed.extend_from_slice(&footer(data));
        packed.extend_from_slice(b"\0\0\0\0zsv");
        packed
    }
    fn vzip(data: &[u8]) -> Vec<u8> {
        let mut lzma = Vec::new();
        lzma_rs::lzma_compress(&mut &data[..], &mut lzma).unwrap();
        let mut packed = b"VZa\0\0\0\0".to_vec();
        packed.extend_from_slice(&lzma[..5]);
        packed.extend_from_slice(&lzma[13..]);
        packed.extend_from_slice(&footer(data));
        packed.extend_from_slice(b"zv");
        packed
    }
    fn zip(data: &[u8], deflate: bool) -> Vec<u8> {
        let body = if deflate {
            let mut enc = flate2::write::DeflateEncoder::new(Vec::new(), flate2::Compression::fast());
            enc.write_all(data).unwrap();
            enc.finish().unwrap()
        } else {
            data.to_vec()
        };
        let method: u16 = if deflate { 8 } else { 0 };
        let compressed = u32::try_from(body.len()).unwrap();
        let size = u32::try_from(data.len()).unwrap();
        let name = b"z";
        let mut a = b"PK\x03\x04".to_vec();
        a.extend_from_slice(&[20, 0, 8, 0]);
        a.extend_from_slice(&method.to_le_bytes());
        a.extend_from_slice(&[0; 16]);
        a.extend_from_slice(&u16::try_from(name.len()).unwrap().to_le_bytes());
        a.extend_from_slice(&[0, 0]);
        a.extend_from_slice(name);
        a.extend_from_slice(&body);
        let dir = u32::try_from(a.len()).unwrap();
        a.extend_from_slice(b"PK\x01\x02");
        a.extend_from_slice(&[20, 0, 20, 0, 8, 0]);
        a.extend_from_slice(&method.to_le_bytes());
        a.extend_from_slice(&[0; 4]);
        a.extend_from_slice(&crc(data).to_le_bytes());
        a.extend_from_slice(&compressed.to_le_bytes());
        a.extend_from_slice(&size.to_le_bytes());
        a.extend_from_slice(&u16::try_from(name.len()).unwrap().to_le_bytes());
        a.extend_from_slice(&[0; 12]);
        a.extend_from_slice(&0u32.to_le_bytes());
        a.extend_from_slice(name);
        let dir_len = u32::try_from(a.len()).unwrap() - dir;
        a.extend_from_slice(b"PK\x05\x06");
        a.extend_from_slice(&[0, 0, 0, 0, 1, 0, 1, 0]);
        a.extend_from_slice(&dir_len.to_le_bytes());
        a.extend_from_slice(&dir.to_le_bytes());
        a.extend_from_slice(&[0, 0]);
        a
    }

    #[test]
    fn unpacks_every_container() {
        let data = sample();
        for (name, packed) in [
            ("zstd", zstd(&data)),
            ("vzip", vzip(&data)),
            ("zip stored", zip(&data, false)),
            ("zip deflated", zip(&data, true)),
        ] {
            assert_eq!(decompress_steam_content(&packed).unwrap(), data, "{name}");
        }
    }

    #[test]
    fn rejects_bad_crc_and_truncation() {
        let data = sample();
        for mut packed in [zstd(&data), vzip(&data)] {
            let crc_at = packed.len() - if packed.ends_with(b"zsv") { 15 } else { 10 };
            packed[crc_at] ^= 0xFF;
            assert!(decompress_steam_content(&packed).is_err());
        }
        assert!(decompress_steam_content(b"nope").is_err());
        assert!(decompress_steam_content(&[]).is_err());
    }
}
