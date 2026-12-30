//! Transcript chunking for map-reduce analysis and grounded Q&A.

use crate::models::Transcript;

#[derive(Debug, Clone)]
pub struct Chunk {
    pub index: usize,
    pub start: Option<f64>,
    pub end: Option<f64>,
    pub text: String,
    pub timestamps_available: bool,
}

pub fn format_clock(secs: f64) -> String {
    if !secs.is_finite() || secs < 0.0 {
        return "--:--".to_string();
    }
    let total = secs.floor() as u64;
    let h = total / 3600;
    let m = (total % 3600) / 60;
    let s = total % 60;
    if h > 0 {
        format!("{:02}:{:02}:{:02}", h, m, s)
    } else {
        format!("{:02}:{:02}", m, s)
    }
}

#[inline]
pub fn parse_clock(label: &str) -> Option<f64> {
    let t = label.trim().trim_start_matches('[').trim_end_matches(']');
    if t.is_empty() {
        return None;
    }
    let parts: Vec<&str> = t.split(':').collect();
    match parts.len() {
        1 => parts[0].parse::<f64>().ok(),
        2 => {
            let m = parts[0].parse::<u64>().ok()?;
            let s = parts[1].parse::<u64>().ok()?;
            Some((m * 60 + s) as f64)
        }
        3 => {
            let h = parts[0].parse::<u64>().ok()?;
            let m = parts[1].parse::<u64>().ok()?;
            let s = parts[2].parse::<u64>().ok()?;
            Some((h * 3600 + m * 60 + s) as f64)
        }
        _ => None,
    }
}

pub fn render_transcript(t: &Transcript, max_chars: usize) -> String {
    let mut out = String::new();
    for seg in &t.segments {
        let line = if t.timestamps_available {
            let clock = seg.start.map(format_clock).unwrap_or_else(|| "--:--".into());
            let who = seg.speaker.clone().unwrap_or_else(|| "Speaker".to_string());
            format!("[{}] {}: {}\n", clock, who, seg.text)
        } else {
            let who = seg.speaker.clone().unwrap_or_else(|| "Speaker".to_string());
            format!("{}: {}\n", who, seg.text)
        };
        if max_chars != 0 && out.len() + line.len() > max_chars {
            break;
        }
        out.push_str(&line);
    }
    out
}

pub fn chunk_transcript(t: &Transcript, max_chars: usize) -> Vec<Chunk> {
    let max = if max_chars < 500 { 2000 } else { max_chars };
    let mut chunks = Vec::new();
    let mut current = String::new();
    let mut start: Option<f64> = None;
    let mut end: Option<f64> = None;
    let mut index = 0usize;
    for seg in &t.segments {
        let line = if t.timestamps_available {
            let clock = seg.start.map(format_clock).unwrap_or_else(|| "--:--".into());
            let who = seg.speaker.clone().unwrap_or_else(|| "Speaker".to_string());
            format!("[{}] {}: {}\n", clock, who, seg.text)
        } else {
            let who = seg.speaker.clone().unwrap_or_else(|| "Speaker".to_string());
            format!("{}: {}\n", who, seg.text)
        };
        if !current.is_empty() && current.len() + line.len() > max {
            chunks.push(Chunk {
                index,
                start,
                end,
                text: current.clone(),
                timestamps_available: t.timestamps_available,
            });
            current.clear();
            start = None;
            index += 1;
        }
        if start.is_none() {
            start = seg.start;
        }
        end = seg.end.or(seg.start);
        current.push_str(&line);
    }
    if !current.is_empty() {
        chunks.push(Chunk {
            index,
            start,
            end,
            text: current,
            timestamps_available: t.timestamps_available,
        });
    }
    if chunks.is_empty() {
        chunks.push(Chunk {
            index: 0,
            start: None,
            end: None,
            text: String::new(),
            timestamps_available: t.timestamps_available,
        });
    }
    chunks
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::models::Segment;

    fn transcript(secs: Vec<f64>) -> Transcript {
        Transcript {
            language: Some("en".into()),
            source: "test".into(),
            generated_at: String::new(),
            timestamps_available: true,
            segments: secs
                .into_iter()
                .map(|s| Segment {
                    start: Some(s),
                    end: Some(s + 1.0),
                    text: format!("line at {}", s),
                    speaker: Some("Alice".into()),
                })
                .collect(),
        }
    }

    #[test]
    fn clock_formats() {
        assert_eq!(format_clock(0.0), "00:00");
        assert_eq!(format_clock(75.0), "01:15");
        assert_eq!(format_clock(3675.0), "01:01:15");
        assert_eq!(format_clock(-1.0), "--:--");
        assert_eq!(parse_clock("01:15"), Some(75.0));
        assert_eq!(parse_clock("01:01:15"), Some(3675.0));
    }

    #[test]
    fn chunks_respect_max() {
        let t = transcript((0..200).map(|i| i as f64 * 2.0).collect());
        let chunks = chunk_transcript(&t, 800);
        assert!(chunks.len() > 1);
        for c in &chunks {
            assert!(c.text.len() <= 800 + 200, "chunk too large: {}", c.text.len());
        }
        assert_eq!(chunks.first().unwrap().start, Some(0.0));
    }

    #[test]
    fn no_timestamps_no_brackets() {
        let mut t = transcript(vec![0.0, 5.0]);
        t.timestamps_available = false;
        let text = render_transcript(&t, 0);
        assert!(!text.contains('['));
        assert!(text.contains("Alice: line at 0"));
    }
}
