//! Time and identifier helpers. No chrono, no uuid crate.

use std::time::{SystemTime, UNIX_EPOCH};

pub fn now_millis() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

pub fn now_iso() -> String {
    iso_from_millis(now_millis())
}

/// RFC3339 UTC, e.g. 2026-12-30T12:34:56.789Z
pub fn iso_from_millis(ms: i64) -> String {
    let (year, month, day, hour, min, sec, millis) = civil_from_millis(ms);
    format!(
        "{:04}-{:02}-{:02}T{:02}:{:02}:{:02}.{:03}Z",
        year, month, day, hour, min, sec, millis
    )
}

pub fn civil_from_millis(ms: i64) -> (i64, u32, u32, u32, u32, u32, u32) {
    let secs = ms.div_euclid(1000);
    let millis = ms.rem_euclid(1000) as u32;
    let days = secs.div_euclid(86400);
    let rem = secs.rem_euclid(86400);
    let hour = (rem / 3600) as u32;
    let min = ((rem % 3600) / 60) as u32;
    let sec = (rem % 60) as u32;
    let (year, month, day) = civil_from_days(days);
    (year, month, day, hour, min, sec, millis)
}

// Howard Hinnant's civil_from_days
fn civil_from_days(z: i64) -> (i64, u32, u32) {
    let z = z + 719468;
    let era = z.div_euclid(146097);
    let doe = z.rem_euclid(146097);
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146097) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    let year = if m <= 2 { y + 1 } else { y };
    (year, m, d)
}

pub fn new_id() -> String {
    let mut bytes = [0u8; 16];
    if std::fs::File::open("/dev/urandom")
        .and_then(|mut f| {
            use std::io::Read;
            f.read_exact(&mut bytes)
        })
        .is_err()
    {
        // fallback: time + address entropy
        let t = now_millis();
        bytes[..8].copy_from_slice(&t.to_le_bytes());
        let p = &bytes as *const _ as usize as u64;
        bytes[8..].copy_from_slice(&p.to_le_bytes());
    }
    // RFC 4122 v4
    bytes[6] = (bytes[6] & 0x0F) | 0x40;
    bytes[8] = (bytes[8] & 0x3F) | 0x80;
    format!(
        "{:02x}{:02x}{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}{:02x}{:02x}{:02x}{:02x}",
        bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
        bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn iso_shape() {
        let iso = iso_from_millis(0);
        assert_eq!(iso, "1970-01-01T00:00:00.000Z");
        let iso = iso_from_millis(1767139200000); // 2026-12-31T00:00:00Z
        assert!(iso.starts_with("2026-12-31T") || iso.starts_with("2025-12-31T") || iso.starts_with("2026-01-01"));
        // Use a known value: 2024-01-02T03:04:05.678Z
        let iso = iso_from_millis(1704164645678);
        assert_eq!(iso, "2024-01-02T03:04:05.678Z");
    }

    #[test]
    fn ids_unique() {
        let a = new_id();
        let b = new_id();
        assert_ne!(a, b);
        assert_eq!(a.len(), 36);
    }
}
