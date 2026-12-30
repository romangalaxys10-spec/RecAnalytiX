//! Processing pipeline: transcription parsing, analysis prompts, citation checks.

use crate::chunking::{self, format_clock, Chunk};
use crate::json::{Json, JsonOpt};
use crate::models::*;
use crate::providers;
use crate::ids;

pub const DEFAULT_INSTRUCTIONS: &str = "Produce a factual meeting brief. Cite [mm:ss] timestamps that exist in the transcript. Do not invent participants, decisions, or action items.";

#[derive(Debug, Clone)]
pub struct Job {
    pub kind: String, // transcribe | outline | decisions | actions | analysis | all
    pub label: String,
}

pub fn plan_jobs(has_audio: bool, has_transcript: bool, requested: &str) -> Vec<Job> {
    let mut jobs = Vec::new();
    let req = requested.trim();
    if req.is_empty() || req == "all" {
        if has_audio && !has_transcript {
            jobs.push(Job { kind: "transcribe".into(), label: "Transcribe audio".into() });
        }
        jobs.push(Job { kind: "analysis".into(), label: "Outline, decisions, actions, analysis".into() });
        return jobs;
    }
    for part in req.split(',') {
        let part = part.trim();
        match part {
            "transcribe" if has_audio => jobs.push(Job { kind: "transcribe".into(), label: "Transcribe audio".into() }),
            "analysis" => jobs.push(Job { kind: "analysis".into(), label: "Outline, decisions, actions, analysis".into() }),
            "outline" => jobs.push(Job { kind: "analysis".into(), label: "Outline".into() }),
            _ => {}
        }
    }
    jobs
}

/// Parse OpenAI verbose_json / compatible transcription responses.
/// Never invents timestamps: if the provider did not return them, they stay off.
pub fn parse_transcription(kind: &str, body: &Json) -> Result<Transcript, String> {
    match kind {
        "multipart" | KIND_OPENAI_COMPAT => {
            let text = body.get("text").str_or("");
            if text.is_empty() && body.get("segments").arr_or().is_empty() {
                return Err("empty transcription".into());
            }
            let raw_segments: &[Json] = match body.get("segments") {
                Some(Json::Arr(items)) => items.as_slice(),
                _ => &[],
            };
            let timestamps = !raw_segments.is_empty();
            let segments = if timestamps {
                raw_segments
                    .iter()
                    .filter_map(|s| {
                        let text = s.get("text").str_or("");
                        if text.trim().is_empty() {
                            return None;
                        }
                        Some(Segment {
                            start: s.get("start").and_then(|x| x.as_f64()),
                            end: s.get("end").and_then(|x| x.as_f64()),
                            text,
                            speaker: s.get("speaker").and_then(|x| x.as_str()).map(|x| x.to_string()),
                        })
                    })
                    .collect()
            } else {
                vec![Segment {
                    start: None,
                    end: None,
                    text,
                    speaker: None,
                    }]
            };
            Ok(Transcript {
                language: body.get("language").and_then(|x| x.as_str()).map(|x| x.to_string()),
                source: "openai-compatible".into(),
                generated_at: ids::now_iso(),
                timestamps_available: timestamps,
                segments,
            })
        }
        "gemini_audio" => {
            let text = providers::extract_chat_text("gemini", body)?;
            let (segments, timestamps) = parse_inline_timestamps(&text);
            Ok(Transcript {
                language: Some("en".into()),
                source: "gemini-audio".into(),
                generated_at: ids::now_iso(),
                timestamps_available: timestamps,
                segments,
            }
            )
        }
        "mock" => {
            let default_text = "Mock transcript: Alice opened the meeting. Bob agreed on the plan. They decided to ship Friday. Alice will send the summary. [00:01] Alice: Hello. [00:05] Bob: Agreed. We decided to ship Friday. Alice owns the summary.";
            let text = body.get("text").str_or(default_text);
            let (segments, timestamps) = parse_inline_timestamps(&text);
            Ok(Transcript {
                language: Some("en".into()),
                source: "mock".into(),
                generated_at: ids::now_iso(),
                timestamps_available: timestamps,
                segments,
            })
        }
        _ => Err(format!("unsupported transcription kind: {}", kind)),
    }
}

pub const KIND_OPENAI_COMPAT: &str = "openai";

/// Parse [mm:ss] or [hh:mm:ss] prefixes. Times only from the text itself.
pub fn parse_inline_timestamps(text: &str) -> (Vec<Segment>, bool) {
    let mut segments = Vec::new();
    let mut timestamps = false;
    for line in text.lines() {
        let line = line.trim();
        if line.is_empty() {
            continue;
        }
        let mut rest = line;
        let mut start = None;
        let mut speaker = None;
        if line.starts_with('[') {
            if let Some(close) = line.find(']') {
                if let Some(t) = chunking::parse_clock(&line[1..close]) {
                    start = Some(t);
                    timestamps = true;
                    rest = line[close + 1..].trim_start();
                }
            }
        }
        // Speaker: text
        if let Some(colon) = rest.find(": ") {
            let maybe = &rest[..colon];
            if !maybe.contains('[') && maybe.len() < 64 {
                speaker = Some(maybe.to_string());
                rest = &rest[colon + 2..];
            }
        }
        segments.push(Segment {
            start,
            end: None,
            text: rest.to_string(),
            speaker,
        });
    }
    (segments, timestamps)
}

fn json_from_llm(text: &str) -> Result<Json, String> {
    let t = text.trim();
    let t = t.strip_prefix("```json").unwrap_or(t);
    let t = t.strip_prefix("```").unwrap_or(t);
    let t = t.strip_suffix("```").unwrap_or(t);
    let t = t.trim();
    if let Ok(v) = Json::parse(t) {
        return Ok(v);
    }
    // first { to last }
    let start = t.find('{').ok_or("no JSON object in model output")?;
    let end = t.rfind('}').ok_or("no JSON object in model output")?;
    if end < start {
        return Err("malformed JSON in model output".into());
    }
    Json::parse(&t[start..=end]).map_err(|e| e.to_string())
}

pub struct PromptContext<'a> {
    pub recording: &'a Recording,
    pub transcript: &'a Transcript,
    pub chunks: &'a [Chunk],
}

pub fn system_prompt(rec: &Recording) -> String {
    let mut s = String::from(
        "You are RecAnalytiX's meeting analyst. You only use the transcript provided. \
You never invent participants, decisions, action items, or timestamps. \
If timestamps are unavailable, say so and do not fabricate [mm:ss] markers. \
Cite existing transcript times as [mm:ss]. \
Known participants: ",
    );
    if rec.participants.is_empty() {
        s.push_str("none provided by the user. Use speaker labels from the transcript only. Do not guess real names.");
    } else {
        s.push_str(&rec.participants.join(", "));
        s.push_str(". Prefer these names when the transcript uses them or a clear speaker label matches. Do not add extra people.");
    }
    if !rec.instructions.trim().is_empty() {
        s.push_str("\n\nUser instructions (follow these):\n");
        s.push_str(rec.instructions.trim());
    } else {
        s.push_str("\n\n");
        s.push_str(DEFAULT_INSTRUCTIONS);
    }
    s
}

pub fn user_prompt_for_analysis(_rec: &Recording, t: &Transcript, chunks: &[Chunk]) -> String {
    let mut s = String::from(
        "Analyze this meeting transcript. Return ONLY a JSON object with this shape:\n\
{\n\
  \"outline\": [{\"title\": str, \"time\": number|null, \"summary\": str, \"children\": []}],\n\
  \"decisions\": [{\"text\": str, \"citations\": [{\"start\": number|null, \"end\": number|null, \"label\": \"mm:ss\"}]}],\n\
  \"actions\": [{\"text\": str, \"owner\": str, \"due\": str, \"citations\": []}],\n\
  \"analysis\": str,\n\
  \"topics\": [str],\n\
  \"participants_inferred\": [str]\n\
}\n\
Rules:\n\
- participants_inferred may only contain names already in the transcript or the known list. Empty array if unsure.\n\
- time/citations: only times that appear in the transcript. null if none.\n\
- If the meeting is long, keep outline top-level under 12 items.\n\
- analysis: 2-4 paragraphs, factual, English.\n\nTranscript:\n",
    );
    if chunks.len() > 1 {
        s.push_str(&format!(
            "(split into {} chunks; this pass uses the full joined transcript if it fits)\n",
            chunks.len()
        ));
    }
    let rendered = chunking::render_transcript(t, 120_000);
    s.push_str(&rendered);
    if rendered.is_empty() {
        s.push_str("(empty transcript)");
    }
    s
}

pub fn user_prompt_for_chunk_reduce(_rec: &Recording, chunk: &Chunk) -> String {
    format!(
        "Summarize this excerpt of meeting transcript. Return ONLY JSON:\n\
{{\"outline\": [...], \"decisions\": [...], \"actions\": [...], \"analysis\": str, \"topics\": [], \"participants_inferred\": []}}\n\nExcerpt:\n{}",
        chunk.text
    )
}

pub fn verify_citation_time(t: &Transcript, start: Option<f64>) -> bool {
    let Some(time) = start else { return false };
    if !t.timestamps_available {
        return false;
    }
    t.segments.iter().any(|s| {
        let st = s.start.unwrap_or(f64::INFINITY);
        let en = s.end.unwrap_or(st + 30.0);
        time >= st - 1.5 && time <= en + 1.5
    })
}

pub fn coerce_citations(v: Option<&Json>, t: &Transcript) -> Vec<Citation> {
    let mut out = Vec::new();
    for item in v.arr_or() {
        let start = item.get("start").and_then(|x| x.as_f64());
        let end = item.get("end").and_then(|x| x.as_f64());
        let mut label = item.get("label").str_or("");
        if label.is_empty() {
            label = start.map(format_clock).unwrap_or_default();
        }
        let verified = verify_citation_time(t, start);
        // Do not keep a numeric time the transcript cannot support.
        let (keep_start, keep_end, keep_label) = if t.timestamps_available && !verified {
            (None, None, String::new())
        } else if !t.timestamps_available {
            (None, None, String::new())
        } else {
            (start, end, label)
        };
        if !keep_label.is_empty() || keep_start.is_some() {
            out.push(Citation {
                start: keep_start,
                end: keep_end,
                label: keep_label,
                verified,
            });
        }
    }
    out
}

pub fn parse_analysis(kind_or_model: &str, text: &str, rec: &Recording, t: &Transcript) -> Result<Analysis, String> {
    let v = json_from_llm(text)?;
    let known: Vec<String> = rec
        .participants
        .iter()
        .chain(t.segments.iter().filter_map(|s| s.speaker.as_ref()))
        .cloned()
        .collect();
    let mut warnings = Vec::new();
    let participants: Vec<String> = v
        .get("participants_inferred")
        .arr_or()
        .iter()
        .filter_map(|p| p.as_str().map(|s| s.to_string()))
        .filter(|p| {
            let ok = known.iter().any(|k| k.eq_ignore_ascii_case(p)) || rec.participants.iter().any(|k| k.eq_ignore_ascii_case(p));
            if !ok {
                warnings.push(format!("dropped invented participant: {}", p));
            }
            ok
        })
        .collect();
    let actions = v
        .get("actions")
        .arr_or()
        .iter()
        .filter_map(|a| {
            let text = a.get("text").str_or("");
            if text.trim().is_empty() {
                return None;
            }
            Some(ActionItem {
                text,
                owner: {
                    let owner = a.get("owner").str_or("Unassigned");
                    if owner.eq_ignore_ascii_case("unassigned") || owner.is_empty() {
                        "Unassigned".to_string()
                    } else if known.iter().any(|k| k.eq_ignore_ascii_case(&owner)) || rec.participants.iter().any(|k| k.eq_ignore_ascii_case(&owner)) {
                        owner
                    } else {
                        warnings.push(format!("action owner not in known people, kept as Unassigned: {}", owner));
                        "Unassigned".to_string()
                    }
                },
                due: a.get("due").str_or(""),
                citations: coerce_citations(a.get("citations"), t),
            })
        })
        .collect();
    let decisions = v
        .get("decisions")
        .arr_or()
        .iter()
        .filter_map(|d| {
            let text = d.get("text").str_or("");
            if text.trim().is_empty() {
                return None;
            }
            Some(Decision {
                text,
                citations: coerce_citations(d.get("citations"), t),
            })
        })
        .collect();
    let outline = v
        .get("outline")
        .arr_or()
        .iter()
        .filter_map(|n| {
            Some(OutlineNode {
                title: n.get("title").str_or(""),
                time: n.get("time").and_then(|x| x.as_f64()).filter(|x| verify_citation_time(t, Some(*x))),
                summary: n.get("summary").str_or(""),
                children: n
                    .get("children")
                    .arr_or()
                    .iter()
                    .filter_map(|c| {
                        Some(OutlineNode {
                            title: c.get("title").str_or(""),
                            time: c.get("time").and_then(|x| x.as_f64()).filter(|x| verify_citation_time(t, Some(*x))),
                            summary: c.get("summary").str_or(""),
                            children: Vec::new(),
                        })
                    })
                    .collect(),
            })
        })
        .collect();
    Ok(Analysis {
        outline,
        decisions,
        actions,
        analysis: v.get("analysis").str_or(""),
        participants_inferred: participants,
        topics: v.get("topics").arr_or().iter().filter_map(|x| x.as_str().map(|s| s.to_string())).collect(),
        generated_at: ids::now_iso(),
        source: kind_or_model.to_string(),
        model: kind_or_model.to_string(),
        warnings,
    })
}

pub fn build_analysis_messages(rec: &Recording, t: &Transcript, chunks: &[Chunk]) -> Json {
    let sys = system_prompt(rec);
    let user = if chunks.len() <= 1 {
        user_prompt_for_analysis(rec, t, chunks)
    } else {
        // Map over first chunks; Swift loops. For a single request, join with markers.
        let mut joined = String::from("Transcript in numbered excerpts:\n");
        for c in chunks {
            joined.push_str(&format!("\n--- excerpt {} ---\n{}\n", c.index + 1, c.text));
        }
        format!(
            "{}\n\nAnalyze the combined excerpts. Return ONLY the JSON object specified.",
            system_prompt(rec)
        ) + &joined
    };
    Json::Arr(vec![
        Json::obj()
            .with("role", Json::string("system"))
            .with("content", Json::string(sys.as_str())),
        Json::obj()
            .with("role", Json::string("user"))
            .with("content", Json::string(user.as_str())),
    ])
}

pub fn mock_analysis_json() -> &'static str {
    r#"{
  "outline": [
    {"title": "Opening", "time": 1, "summary": "Alice opened the meeting.", "children": []},
    {"title": "Ship date", "time": 5, "summary": "Decided to ship Friday.", "children": []}
  ],
  "decisions": [
    {"text": "Ship on Friday", "citations": [{"start": 5, "end": 8, "label": "00:05"}]}
  ],
  "actions": [
    {"text": "Send the summary", "owner": "Alice", "due": "", "citations": [{"start": 12, "end": 14, "label": "00:12"}]}
  ],
  "analysis": "Short internal sync. Alice and Bob aligned on a Friday ship date. Alice owns the written summary. No blockers named.",
  "topics": ["shipping", "summary"],
  "participants_inferred": ["Alice", "Bob"]
}"#
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::models::{Recording, Segment, Transcript};

    fn rec() -> Recording {
        let mut r = Recording::new("Test".into(), ids::now_iso());
        r.participants = vec!["Alice".into(), "Bob".into()];
        r
    }

    fn tr() -> Transcript {
        Transcript {
            language: Some("en".into()),
            source: "test".into(),
            generated_at: String::new(),
            timestamps_available: true,
            segments: vec![
                Segment { start: Some(1.0), end: Some(3.0), text: "Hello".into(), speaker: Some("Alice".into()) },
                Segment { start: Some(5.0), end: Some(8.0), text: "Ship Friday".into(), speaker: Some("Bob".into()) },
                Segment { start: Some(12.0), end: Some(14.0), text: "I will send the summary".into(), speaker: Some("Alice".into()) },
            ],
        }
    }

    #[test]
    fn citations_verified_against_transcript() {
        let t = tr();
        assert!(verify_citation_time(&t, Some(5.0)));
        assert!(verify_citation_time(&t, Some(6.5)));
        assert!(!verify_citation_time(&t, Some(999.0)));
        assert!(!verify_citation_time(&t, None));
    }

    #[test]
    fn invented_participant_dropped() {
        let text = r#"{"outline":[],"decisions":[],"actions":[],"analysis":"x","topics":[],"participants_inferred":["Alice","Zaphod"]}"#;
        let a = parse_analysis("test", text, &rec(), &tr()).unwrap();
        assert_eq!(a.participants_inferred, vec!["Alice".to_string()]);
        assert!(a.warnings.iter().any(|w| w.contains("Zaphod")));
    }

    #[test]
    fn fenced_json_parses() {
        let text = "```json\n{\"outline\":[],\"decisions\":[],\"actions\":[],\"analysis\":\"ok\",\"topics\":[],\"participants_inferred\":[]}\n```";
        let a = parse_analysis("test-model", text, &rec(), &tr()).unwrap();
        assert_eq!(a.analysis, "ok");
    }

    #[test]
    fn action_owner_unknown_becomes_unassigned() {
        let text = r#"{"outline":[],"decisions":[],"actions":[{"text":"do thing","owner":"Zaphod","due":"","citations":[]}],"analysis":"","topics":[],"participants_inferred":[]}"#;
        let a = parse_analysis("test", text, &rec(), &tr()).unwrap();
        assert_eq!(a.actions[0].owner, "Unassigned");
    }

    #[test]
    fn outline_time_unverified_dropped() {
        let text = r#"{"outline":[{"title":"bad","time":999,"summary":"s","children":[]}],"decisions":[],"actions":[],"analysis":"","topics":[],"participants_inferred":[]}"#;
        let a = parse_analysis("test", text, &rec(), &tr()).unwrap();
        assert!(a.outline[0].time.is_none());
    }
}
