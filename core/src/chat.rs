//! Recording-specific grounded Q&A. Citations validated against the transcript.

use crate::chunking::{self, Chunk};
use crate::json::Json;
use crate::models::{ChatMessage, Citation, Recording, Transcript};
use crate::pipeline::{system_prompt, verify_citation_time};
use crate::providers;

pub const MAX_HISTORY: usize = 12;

pub fn build_chat_messages(
    rec: &Recording,
    _t: &Transcript,
    chunks: &[Chunk],
    history: &[ChatMessage],
    question: &str,
) -> Json {
    let sys = system_prompt(rec);
    let mut context = String::from(
        "Answer questions about this specific recording using only the transcript below. \
If the transcript does not contain the answer, say you do not know. \
Cite [mm:ss] only when the time exists in the transcript.\n\nTranscript:\n",
    );
    if chunks.is_empty() {
        context.push_str("(empty)\n");
    } else if chunks.len() == 1 {
        context.push_str(&chunks[0].text);
    } else {
        for c in chunks {
            context.push_str(&format!("\n--- excerpt {} ---\n{}\n", c.index + 1, c.text));
        }
    }
    let mut msgs: Vec<Json> = vec![Json::obj()
        .with("role", Json::string("system"))
        .with("content", Json::string(sys.as_str()))];
    // Compact context message
    msgs.push(Json::obj()
        .with("role", Json::string("user"))
        .with("content", Json::string(format!("Context for this recording ({}):\n{}", rec.title, context).as_str())));
    // The model must treat this as a completed turn so history stays small
    msgs.push(Json::obj()
        .with("role", Json::string("assistant"))
        .with("content", Json::string("I will answer using only that transcript and the known participants.")));
    let start = history.len().saturating_sub(MAX_HISTORY);
    for m in &history[start..] {
        let role = if m.role == "user" { "user" } else { "assistant" };
        msgs.push(Json::obj()
            .with("role", Json::string(role))
            .with("content", Json::string(m.text.as_str())));
    }
    msgs.push(Json::obj()
        .with("role", Json::string("user"))
        .with("content", Json::string(question)));
    Json::Arr(msgs)
}

pub fn parse_chat_reply(
    kind: &str,
    body: &Json,
    t: &Transcript,
    model: &str,
) -> Result<ChatMessage, String> {
    let text = providers::extract_chat_text(kind, body)?;
    if text.trim().is_empty() {
        return Err("empty chat reply".into());
    }
    let mut msg = ChatMessage::new("assistant", text, model.to_string());
    msg.citations = extract_and_verify_citations(&msg.text, t);
    Ok(msg)
}

pub fn extract_and_verify_citations(text: &str, t: &Transcript) -> Vec<Citation> {
    let mut out = Vec::new();
    let bytes = text.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'[' {
            if let Some(close) = text[i..].find(']') {
                let inner = &text[i + 1..i + close];
                if let Some(time) = chunking::parse_clock(inner) {
                    let verified = verify_citation_time(t, Some(time));
                    out.push(Citation {
                        start: if verified { Some(time) } else { None },
                        end: None,
                        label: if verified {
                            chunking::format_clock(time)
                        } else {
                            String::new()
                        },
                        verified,
                    });
                    i += close + 1;
                    continue;
                }
            }
        }
        i += 1;
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::models::{Recording, Segment, Transcript};
    use crate::ids;

    fn tr() -> Transcript {
        Transcript {
            language: Some("en".into()),
            source: "test".into(),
            generated_at: String::new(),
            timestamps_available: true,
            segments: vec![
                Segment { start: Some(10.0), end: Some(12.0), text: "Budget is 40k".into(), speaker: Some("Alice".into()) },
                Segment { start: Some(60.0), end: Some(62.0), text: "Ship Friday".into(), speaker: Some("Bob".into()) },
            ],
        }
    }

    #[test]
    fn citations_from_reply() {
        let t = tr();
        let msg = ChatMessage::new(
            "assistant",
            "Budget was mentioned at [00:10] and shipping at [01:00]. Fake [99:99] ignored.".into(),
            "m".into(),
        );
        let c = extract_and_verify_citations(&msg.text, &t);
        assert_eq!(c.len(), 3);
        assert!(c[0].verified);
        assert_eq!(c[0].label, "00:10");
        assert!(c[1].verified);
        assert!(!c[2].verified);
        assert!(c[2].start.is_none());
    }

    #[test]
    fn chat_messages_include_transcript() {
        let rec = Recording::new("R".into(), ids::now_iso());
        let t = tr();
        let chunks = chunking::chunk_transcript(&t, 4000);
        let msgs = build_chat_messages(&rec, &t, &chunks, &[], "what is the budget?");
        let arr = msgs.arr_or();
        assert!(arr.len() >= 4);
        let last = arr.last().unwrap();
        assert_eq!(last.get("content").unwrap().as_str(), Some("what is the budget?"));
        let ctx = arr[1].get("content").unwrap().as_str().unwrap_or("");
        assert!(ctx.contains("Budget is 40k"));
    }

    #[test]
    fn parse_chat_reply_openai() {
        let t = tr();
        let body = Json::parse(r#"{"choices":[{"message":{"content":"Budget at [00:10]."}}]}"#).unwrap();
        let msg = parse_chat_reply("openai", &body, &t, "test").unwrap();
        assert!(msg.text.contains("Budget"));
        assert!(!msg.citations.is_empty());
        assert!(msg.citations[0].verified);
    }
}
