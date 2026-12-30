//! Export bundles: human markdown + AI instruction packs. Never claims a live upload.

use crate::chunking::format_clock;
use crate::models::*;
use crate::ids;

pub const TARGET_ZCODE: &str = "zcode";
pub const TARGET_GEMINI: &str = "gemini";
pub const TARGET_GPT: &str = "gpt";

pub fn build_markdown(
    rec: &Recording,
    transcript: Option<&Transcript>,
    analysis: Option<&Analysis>,
    chat: &[ChatMessage],
) -> String {
    let mut s = String::new();
    s.push_str("# RecAnalytiX export\n\n");
    s.push_str(&format!("- Title: {}\n", rec.title));
    s.push_str(&format!("- Recorded: {}\n", rec.recorded_at));
    s.push_str(&format!("- Duration: {}\n", format_clock(rec.duration_secs)));
    let participants = if rec.participants.is_empty() { "(none listed)".to_string() } else { rec.participants.join(", ") };
    s.push_str(&format!("- Participants: {}\n", participants));
    s.push_str(&format!("- Mic-only: {} (remote participants and headphone-only audio are not captured)\n", if rec.mic_only { "yes" } else { "no" }));
    s.push_str(&format!("- Exported: {}\n", ids::now_iso()));
    s.push_str(&format!("- Recording ID: {}\n\n", rec.id));
    if !rec.about.is_empty() {
        s.push_str("## About\n\n");
        s.push_str(&rec.about);
        s.push_str("\n\n");
    }
    if !rec.instructions.is_empty() {
        s.push_str("## Instructions\n\n");
        s.push_str(&rec.instructions);
        s.push_str("\n\n");
    }
    if let Some(t) = transcript {
        s.push_str("## Transcript");
        s.push_str(if t.timestamps_available { " (timestamps from provider)\n" } else { " (no timestamps available; none are invented)\n" });
        s.push_str(&format!("- Source: {}\n\n", t.source));
        use crate::chunking::render_transcript;
        s.push_str("```text\n");
        s.push_str(&render_transcript(t, 0));
        s.push_str("\n```\n\n");
    } else {
        s.push_str("## Transcript\n\nNo transcript yet.\n\n");
    }
    if let Some(a) = analysis {
        s.push_str("## Outline\n\n");
        fn walk(nodes: &[OutlineNode], depth: usize, out: &mut String) {
            for n in nodes {
                let time = n.time.map(|t| format_clock(t)).unwrap_or_default();
                if time.is_empty() {
                    out.push_str(&format!("{}- {}\n", "  ".repeat(depth), n.title));
                } else {
                    out.push_str(&format!("{}- [{}] {}\n", "  ".repeat(depth), time, n.title));
                }
                if !n.summary.is_empty() {
                    out.push_str(&format!("{}  {}\n", "  ".repeat(depth), n.summary));
                }
                walk(&n.children, depth + 1, out);
            }
        }
        walk(&a.outline, 0, &mut s);
        s.push_str("\n## Decisions\n\n");
        if a.decisions.is_empty() {
            s.push_str("None captured.\n");
        }
        for d in &a.decisions {
            let cites = d
                .citations
                .iter()
                .filter(|c| c.verified)
                .map(|c| c.label.clone())
                .collect::<Vec<_>>()
                .join(", ");
            if cites.is_empty() {
                s.push_str(&format!("- {}\n", d.text));
            } else {
                s.push_str(&format!("- {} [{}]\n", d.text, cites));
            }
        }
        s.push_str("\n## Action items\n\n");
        if a.actions.is_empty() {
            s.push_str("None captured.\n");
        }
        for a in &a.actions {
            let owner = if a.owner.is_empty() { "Unassigned" } else { a.owner.as_str() };
            let due = if a.due.is_empty() { String::new() } else { format!(" (due {})", a.due) };
            let cites = a
                .citations
                .iter()
                .filter(|c| c.verified)
                .map(|c| c.label.clone())
                .collect::<Vec<_>>()
                .join(", ");
            if cites.is_empty() {
                s.push_str(&format!("- {} — owner: {}{}\n", a.text, owner, due));
            } else {
                s.push_str(&format!("- {} — owner: {}{} [{}]\n", a.text, owner, due, cites));
            }
        }
        s.push_str("\n## Analysis\n\n");
        s.push_str(&a.analysis);
        s.push_str("\n\n");
        if !a.warnings.is_empty() {
            s.push_str("### Pipeline warnings\n\n");
            for w in &a.warnings {
                s.push_str(&format!("- {}\n", w));
            }
            s.push('\n');
        }
    }
    if !chat.is_empty() {
        s.push_str("## Q&A\n\n");
        for m in chat {
            let who = if m.role == "user" { "You" } else { "RecAnalytiX" };
            s.push_str(&format!("**{}:** {}\n\n", who, m.text));
        }
    }
    s
}

pub fn build_ai_pack(target: &str, rec: &Recording, transcript: Option<&Transcript>, analysis: Option<&Analysis>) -> String {
    let dest = match target {
        TARGET_ZCODE => "ZCode (this Mac's coding agent)",
        TARGET_GEMINI => "Google Gemini (web or API chat)",
        TARGET_GPT => "OpenAI ChatGPT",
        _ => "an AI chat",
    };
    let mut s = String::new();
    s.push_str(&format!(
        "Paste this into {} . RecAnalytiX does not upload files by itself. You copy this pack; you send it.\n\n",
        dest
    ));
    s.push_str("--- COPY BELOW ---\n\n");
    s.push_str("You are helping analyze a meeting recording made with RecAnalytiX (mic-only macOS recorder).\n");
    s.push_str("Use only the material below. Do not invent participants, decisions, or timestamps.\n");
    s.push_str("Cite [mm:ss] only for times that appear in the transcript.\n\n");
    s.push_str(&format!("Recording title: {}\n", rec.title));
    s.push_str(&format!("Recorded: {}\n", rec.recorded_at));
    s.push_str(&format!("Duration seconds: {:.1}\n", rec.duration_secs));
    s.push_str(&format!("Participants listed by the user: {}\n", rec.participants.join(", ")));
    if !rec.about.is_empty() {
        s.push_str(&format!("\nAbout:\n{}\n", rec.about));
    }
    if !rec.instructions.is_empty() {
        s.push_str(&format!("\nUser instructions for the analyst:\n{}\n", rec.instructions));
    }
    if let Some(t) = transcript {
        s.push_str("\nTranscript (source: ");
        s.push_str(&t.source);
        s.push_str(if t.timestamps_available { ", timestamps available):\n" } else { ", no timestamps):\n" });
        use crate::chunking::render_transcript;
        s.push_str(&render_transcript(t, 80_000));
    } else {
        s.push_str("\nNo transcript. Audio file must be shared separately if the target chat supports audio.\n");
    }
    if let Some(a) = analysis {
        s.push_str("\nExisting RecAnalytiX analysis (may be incomplete):\n");
        s.push_str(&a.analysis);
        s.push('\n');
    }
    s.push_str("\n--- COPY ABOVE ---\n");
    s
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::models::Recording;
    use crate::ids;

    #[test]
    fn markdown_contains_core_fields() {
        let mut rec = Recording::new("Weekly sync".into(), "2026-01-01T00:00:00.000Z".into());
        rec.participants = vec!["Alice".into()];
        rec.about = "Team meeting".into();
        let md = build_markdown(&rec, None, None, &[]);
        assert!(md.contains("RecAnalytiX export"));
        assert!(md.contains("Weekly sync"));
        assert!(md.contains("Alice"));
        assert!(md.contains("Mic-only"));
    }

    #[test]
    fn ai_pack_warns_no_upload() {
        let rec = Recording::new("T".into(), ids::now_iso());
        let pack = build_ai_pack(TARGET_GPT, &rec, None, None);
        assert!(pack.contains("does not upload files by itself"));
        assert!(pack.contains("COPY BELOW"));
    }
}
