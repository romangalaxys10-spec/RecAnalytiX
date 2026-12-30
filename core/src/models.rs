//! Domain models for RecAnalytiX. Serialized with core/src/json.rs.

use crate::ids;
use crate::json::{Json, JsonOpt};

pub const STATUS_RECORDING: &str = "recording";
pub const STATUS_READY: &str = "ready";
pub const STATUS_PROCESSING: &str = "processing";
pub const STATUS_ERROR: &str = "error";

#[derive(Debug, Clone)]
pub struct Segment {
    pub start: Option<f64>,
    pub end: Option<f64>,
    pub text: String,
    pub speaker: Option<String>,
}

#[derive(Debug, Clone)]
pub struct Citation {
    pub start: Option<f64>,
    pub end: Option<f64>,
    pub label: String,
    pub verified: bool,
}

#[derive(Debug, Clone)]
pub struct ActionItem {
    pub text: String,
    pub owner: String,
    pub due: String,
    pub citations: Vec<Citation>,
}

#[derive(Debug, Clone)]
pub struct Decision {
    pub text: String,
    pub citations: Vec<Citation>,
}

#[derive(Debug, Clone)]
pub struct OutlineNode {
    pub title: String,
    pub time: Option<f64>,
    pub children: Vec<OutlineNode>,
    pub summary: String,
}

#[derive(Debug, Clone)]
pub struct Transcript {
    pub language: Option<String>,
    pub source: String,
    pub generated_at: String,
    pub timestamps_available: bool,
    pub segments: Vec<Segment>,
}

#[derive(Debug, Clone)]
pub struct Analysis {
    pub outline: Vec<OutlineNode>,
    pub decisions: Vec<Decision>,
    pub actions: Vec<ActionItem>,
    pub analysis: String,
    pub participants_inferred: Vec<String>,
    pub topics: Vec<String>,
    pub generated_at: String,
    pub source: String,
    pub model: String,
    pub warnings: Vec<String>,
}

#[derive(Debug, Clone)]
pub struct ChatMessage {
    pub id: String,
    pub role: String,
    pub text: String,
    pub created_at: String,
    pub citations: Vec<Citation>,
    pub model: String,
}

#[derive(Debug, Clone)]
pub struct Recording {
    pub id: String,
    pub title: String,
    pub created_at: String,
    pub recorded_at: String,
    pub duration_secs: f64,
    pub participants: Vec<String>,
    pub about: String,
    pub instructions: String,
    pub status: String,
    pub audio_file: Option<String>,
    pub audio_size: u64,
    pub has_transcript: bool,
    pub has_analysis: bool,
    pub chat_count: usize,
    pub consent_notified: bool,
    pub mic_only: bool,
}

impl Recording {
    pub fn new(title: String, recorded_at: String) -> Self {
        Self {
            id: ids::new_id(),
            created_at: ids::now_iso(),
            title,
            recorded_at,
            duration_secs: 0.0,
            participants: Vec::new(),
            about: String::new(),
            instructions: String::new(),
            status: STATUS_READY.to_string(),
            audio_file: None,
            audio_size: 0,
            has_transcript: false,
            has_analysis: false,
            chat_count: 0,
            consent_notified: false,
            mic_only: true,
        }
    }

    pub fn to_json(&self) -> Json {
        Json::obj()
            .with("id", Json::string(self.id.as_str()))
            .with("title", Json::string(self.title.as_str()))
            .with("created_at", Json::string(self.created_at.as_str()))
            .with("recorded_at", Json::string(self.recorded_at.as_str()))
            .with("duration_secs", Json::from_f64(self.duration_secs))
            .with(
                "participants",
                Json::Arr(self.participants.iter().map(|p| Json::string(p.as_str())).collect()),
            )
            .with("about", Json::string(self.about.as_str()))
            .with("instructions", Json::string(self.instructions.as_str()))
            .with("status", Json::string(self.status.as_str()))
            .with(
                "audio_file",
                match &self.audio_file {
                    Some(f) => Json::string(f.as_str()),
                    None => Json::Null,
                },
            )
            .with("audio_size", Json::Int(self.audio_size as i64))
            .with("has_transcript", Json::Bool(self.has_transcript))
            .with("has_analysis", Json::Bool(self.has_analysis))
            .with("chat_count", Json::Int(self.chat_count as i64))
            .with("consent_notified", Json::Bool(self.consent_notified))
            .with("mic_only", Json::Bool(self.mic_only))
    }

    pub fn from_json(v: &Json) -> Option<Recording> {
        let id = v.get("id")?.as_str()?.to_string();
        Some(Recording {
            id,
            title: v.get("title").str_or("Untitled"),
            created_at: v.get("created_at").str_or(""),
            recorded_at: v.get("recorded_at").str_or(""),
            duration_secs: v.get("duration_secs").f64_or(0.0),
            participants: v
                .get("participants")
                .arr_or()
                .iter()
                .filter_map(|p| p.as_str().map(|s| s.to_string()))
                .collect(),
            about: v.get("about").str_or(""),
            instructions: v.get("instructions").str_or(""),
            status: v.get("status").str_or(STATUS_READY),
            audio_file: v
                .get("audio_file")
                .and_then(|x| x.as_str())
                .map(|s| s.to_string()),
            audio_size: v.get("audio_size").i64_or(0).max(0) as u64,
            has_transcript: v.get("has_transcript").bool_or(false),
            has_analysis: v.get("has_analysis").bool_or(false),
            chat_count: v.get("chat_count").i64_or(0).max(0) as usize,
            consent_notified: v.get("consent_notified").bool_or(false),
            mic_only: v.get("mic_only").bool_or(true),
        })
    }
}

impl Transcript {
    pub fn to_json(&self) -> Json {
        Json::obj()
            .with(
                "language",
                match &self.language {
                    Some(l) => Json::string(l.as_str()),
                    None => Json::Null,
                },
            )
            .with("source", Json::string(self.source.as_str()))
            .with("generated_at", Json::string(self.generated_at.as_str()))
            .with("timestamps_available", Json::Bool(self.timestamps_available))
            .with(
                "segments",
                Json::Arr(
                    self.segments
                        .iter()
                        .map(|s| {
                            Json::obj()
                                .with(
                                    "start",
                                    match s.start {
                                        Some(t) => Json::from_f64(t),
                                        None => Json::Null,
                                    },
                                )
                                .with(
                                    "end",
                                    match s.end {
                                        Some(t) => Json::from_f64(t),
                                        None => Json::Null,
                                    },
                                )
                                .with("text", Json::string(s.text.as_str()))
                                .with(
                                    "speaker",
                                    match &s.speaker {
                                        Some(sp) => Json::string(sp.as_str()),
                                        None => Json::Null,
                                    },
                                )
                        })
                        .collect(),
                ),
            )
    }

    pub fn from_json(v: &Json) -> Option<Transcript> {
        Some(Transcript {
            language: v.get("language").and_then(|x| x.as_str()).map(|s| s.to_string()),
            source: v.get("source").str_or("unknown"),
            generated_at: v.get("generated_at").str_or(""),
            timestamps_available: v.get("timestamps_available").bool_or(false),
            segments: v
                .get("segments")
                .arr_or()
                .iter()
                .filter_map(|s| {
                    Some(Segment {
                        start: s.get("start").and_then(|x| x.as_f64()),
                        end: s.get("end").and_then(|x| x.as_f64()),
                        text: s.get("text").str_or(""),
                        speaker: s
                            .get("speaker")
                            .and_then(|x| x.as_str())
                            .map(|sp| sp.to_string()),
                    })
                })
                .collect(),
        })
    }
}

impl Analysis {
    pub fn to_json(&self) -> Json {
        Json::obj()
            .with("outline", Json::Arr(self.outline.iter().map(outline_to_json).collect()))
            .with("decisions", Json::Arr(self.decisions.iter().map(decision_to_json).collect()))
            .with("actions", Json::Arr(self.actions.iter().map(action_to_json).collect()))
            .with("analysis", Json::string(self.analysis.as_str()))
            .with(
                "participants_inferred",
                Json::Arr(self.participants_inferred.iter().map(|p| Json::string(p.as_str())).collect()),
            )
            .with("topics", Json::Arr(self.topics.iter().map(|t| Json::string(t.as_str())).collect()))
            .with("generated_at", Json::string(self.generated_at.as_str()))
            .with("source", Json::string(self.source.as_str()))
            .with("model", Json::string(self.model.as_str()))
            .with("warnings", Json::Arr(self.warnings.iter().map(|w| Json::string(w.as_str())).collect()))
    }

    pub fn from_json(v: &Json) -> Option<Analysis> {
        Some(Analysis {
            outline: v
                .get("outline")
                .arr_or()
                .iter()
                .filter_map(outline_from_json)
                .collect(),
            decisions: v
                .get("decisions")
                .arr_or()
                .iter()
                .filter_map(|d| {
                    Some(Decision {
                        text: d.get("text").str_or(""),
                        citations: parse_citations(d.get("citations")),
                    })
                })
                .collect(),
            actions: v
                .get("actions")
                .arr_or()
                .iter()
                .filter_map(|a| {
                    Some(ActionItem {
                        text: a.get("text").str_or(""),
                        owner: a.get("owner").str_or("Unassigned"),
                        due: a.get("due").str_or(""),
                        citations: parse_citations(a.get("citations")),
                    })
                })
                .collect(),
            analysis: v.get("analysis").str_or(""),
            participants_inferred: v
                .get("participants_inferred")
                .arr_or()
                .iter()
                .filter_map(|p| p.as_str().map(|s| s.to_string()))
                .collect(),
            topics: v
                .get("topics")
                .arr_or()
                .iter()
                .filter_map(|t| t.as_str().map(|s| s.to_string()))
                .collect(),
            generated_at: v.get("generated_at").str_or(""),
            source: v.get("source").str_or("unknown"),
            model: v.get("model").str_or(""),
            warnings: v
                .get("warnings")
                .arr_or()
                .iter()
                .filter_map(|w| w.as_str().map(|s| s.to_string()))
                .collect(),
        })
    }
}

fn outline_to_json(node: &OutlineNode) -> Json {
    Json::obj()
        .with("title", Json::string(node.title.as_str()))
        .with(
            "time",
            match node.time {
                Some(t) => Json::from_f64(t),
                None => Json::Null,
            },
        )
        .with("summary", Json::string(node.summary.as_str()))
        .with("children", Json::Arr(node.children.iter().map(outline_to_json).collect()))
}

fn outline_from_json(v: &Json) -> Option<OutlineNode> {
    Some(OutlineNode {
        title: v.get("title").str_or(""),
        time: v.get("time").and_then(|x| x.as_f64()),
        summary: v.get("summary").str_or(""),
        children: v
            .get("children")
            .arr_or()
            .iter()
            .filter_map(outline_from_json)
            .collect(),
    })
}

fn decision_to_json(d: &Decision) -> Json {
    Json::obj()
        .with("text", Json::string(d.text.as_str()))
        .with("citations", Json::Arr(d.citations.iter().map(citation_to_json).collect()))
}

fn action_to_json(a: &ActionItem) -> Json {
    Json::obj()
        .with("text", Json::string(a.text.as_str()))
        .with("owner", Json::string(a.owner.as_str()))
        .with("due", Json::string(a.due.as_str()))
        .with("citations", Json::Arr(a.citations.iter().map(citation_to_json).collect()))
}

fn citation_to_json(c: &Citation) -> Json {
    Json::obj()
        .with(
            "start",
            match c.start {
                Some(t) => Json::from_f64(t),
                None => Json::Null,
            },
        )
        .with(
            "end",
            match c.end {
                Some(t) => Json::from_f64(t),
                None => Json::Null,
            },
        )
        .with("label", Json::string(c.label.as_str()))
        .with("verified", Json::Bool(c.verified))
}

fn parse_citations(v: Option<&Json>) -> Vec<Citation> {
    match v {
        Some(Json::Arr(items)) => items
            .iter()
            .filter_map(|c| {
                Some(Citation {
                    start: c.get("start").and_then(|x| x.as_f64()),
                    end: c.get("end").and_then(|x| x.as_f64()),
                    label: c.get("label").str_or(""),
                    verified: c.get("verified").bool_or(false),
                })
            })
            .collect(),
        _ => Vec::new(),
    }
}

impl ChatMessage {
    pub fn new(role: &str, text: String, model: String) -> Self {
        Self {
            id: ids::new_id(),
            role: role.to_string(),
            text,
            created_at: ids::now_iso(),
            citations: Vec::new(),
            model,
        }
    }

    pub fn to_json(&self) -> Json {
        Json::obj()
            .with("id", Json::string(self.id.as_str()))
            .with("role", Json::string(self.role.as_str()))
            .with("text", Json::string(self.text.as_str()))
            .with("created_at", Json::string(self.created_at.as_str()))
            .with("citations", Json::Arr(self.citations.iter().map(citation_to_json).collect()))
            .with("model", Json::string(self.model.as_str()))
    }

    pub fn from_json(v: &Json) -> Option<ChatMessage> {
        Some(ChatMessage {
            id: {
                let existing = v.get("id").str_or("");
                if existing.is_empty() { ids::new_id() } else { existing }
            },
            role: v.get("role").str_or("user"),
            text: v.get("text").str_or(""),
            created_at: v.get("created_at").str_or(""),
            citations: parse_citations(v.get("citations")),
            model: v.get("model").str_or(""),
        })
    }
}
