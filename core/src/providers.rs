//! Provider presets, model-list parsing, and HTTP request blueprints.
//!
//! API keys never enter Rust. Swift injects them from Keychain when the
//! request is actually sent. Rust returns URL/headers/body blueprints.

use crate::json::{Json, JsonOpt};

pub const KIND_OPENAI: &str = "openai";
pub const KIND_GEMINI: &str = "gemini";
pub const KIND_ANTHROPIC: &str = "anthropic";
pub const KIND_OLLAMA: &str = "ollama";
pub const KIND_MOCK: &str = "mock";

pub fn is_valid_kind(kind: &str) -> bool {
    matches!(
        kind,
        KIND_OPENAI | KIND_GEMINI | KIND_ANTHROPIC | KIND_OLLAMA | KIND_MOCK
    )
}

fn preset(
    id: &str,
    name: &str,
    kind: &str,
    base: &str,
    stt: &str,
    chat: &str,
    stt_ok: bool,
    chat_ok: bool,
    list: bool,
) -> Json {
    Json::obj()
        .with("id", Json::string(id))
        .with("name", Json::string(name))
        .with("kind", Json::string(kind))
        .with("base_url", Json::string(base))
        .with("default_stt_model", Json::string(stt))
        .with("default_chat_model", Json::string(chat))
        .with("stt_supported", Json::Bool(stt_ok))
        .with("chat_supported", Json::Bool(chat_ok))
        .with("model_list_supported", Json::Bool(list))
}

pub fn presets() -> Json {
    Json::Arr(vec![
        preset("openai", "OpenAI", KIND_OPENAI, "https://api.openai.com/v1", "whisper-1", "gpt-4o-mini", true, true, true),
        preset("groq", "Groq", KIND_OPENAI, "https://api.groq.com/openai/v1", "whisper-large-v3", "llama-3.3-70b-versatile", true, true, true),
        preset(
            "gemini",
            "Google Gemini",
            KIND_GEMINI,
            "https://generativelanguage.googleapis.com/v1beta",
            "models/gemini-2.0-flash",
            "models/gemini-2.0-flash",
            true,
            true,
            true,
        ),
        preset(
            "openrouter",
            "OpenRouter",
            KIND_OPENAI,
            "https://openrouter.ai/api/v1",
            "",
            "openai/gpt-4o-mini",
            false,
            true,
            true,
        ),
        preset(
            "anthropic",
            "Anthropic",
            KIND_ANTHROPIC,
            "https://api.anthropic.com/v1",
            "",
            "claude-sonnet-4-5",
            false,
            true,
            true,
        ),
        preset("ollama", "Ollama (local)", KIND_OLLAMA, "http://localhost:11434", "", "llama3.2", false, true, true),
        preset("lmstudio", "LM Studio (local)", KIND_OPENAI, "http://localhost:1234/v1", "", "local-model", false, true, true),
        preset("mock", "Mock (tests)", KIND_MOCK, "http://127.0.0.1:0", "mock-transcribe", "mock-chat", true, true, true),
    ])
}

pub fn trim_slash(s: &str) -> String {
    s.trim().trim_end_matches('/').to_string()
}

/// HTTP blueprint Swift uses to list models.
pub fn build_models_request(p: &Json) -> Result<Json, String> {
    let kind = p.get("kind").str_or(KIND_OPENAI);
    let base = trim_slash(&p.get("base_url").str_or(""));
    if base.is_empty() {
        return Err("base_url is required".into());
    }
    let (url, key_location) = match kind.as_str() {
        KIND_OPENAI | KIND_MOCK => (format!("{}/models", base), "bearer"),
        KIND_GEMINI => (format!("{}/models", base), "query"),
        KIND_ANTHROPIC => (format!("{}/models", base), "x-api-key"),
        KIND_OLLAMA => (format!("{}/api/tags", base), "none"),
        _ => return Err(format!("unsupported kind: {}", kind)),
    };
    Ok(Json::obj()
        .with("url", Json::string(url.as_str()))
        .with("method", Json::string("GET"))
        .with("key_location", Json::string(key_location))
        .with("headers", Json::obj())
        .with("body", Json::Null))
}

/// Normalize a provider model-list body.
pub fn parse_models(kind: &str, body: &Json) -> Result<Json, String> {
    let mut out: Vec<Json> = Vec::new();
    match kind {
        KIND_OPENAI | KIND_MOCK => {
            let data = body.get("data").or_else(|| body.get("models")).unwrap_or(body);
            for item in data.arr_or() {
                let id = item.get("id").or_else(|| item.get("name")).str_or("");
                if id.is_empty() {
                    continue;
                }
                let owned = item.get("owned_by").str_or("");
                let lower = id.to_lowercase();
                let audio = item
                    .get("capabilities")
                    .and_then(|c| c.get("audio").or_else(|| c.get("transcription")))
                    .and_then(|x| x.as_bool())
                    .unwrap_or_else(|| {
                        lower.contains("whisper")
                            || lower.contains("audio")
                            || lower.contains("tts")
                            || lower.contains("transcribe")
                    });
                let chat = !audio || lower.contains("gpt") || lower.contains("llama")
                    || lower.contains("qwen") || lower.contains("mistral")
                    || lower.contains("claude") || owned == "openai"
                    || (!lower.contains("whisper") && !lower.contains("tts"));
                out.push(
                    Json::obj()
                        .with("id", Json::string(id.as_str()))
                        .with("name", Json::string(id.as_str()))
                        .with("owned_by", Json::string(owned.as_str()))
                        .with("audio_capable", Json::Bool(audio))
                        .with("chat_capable", Json::Bool(chat)),
                );
            }
        }
        KIND_GEMINI => {
            for item in body.get("models").arr_or() {
                let name = item.get("name").str_or("");
                if name.is_empty() {
                    continue;
                }
                let display = item.get("displayName").str_or(&name);
                let methods: &[Json] = match item.get("supportedGenerationMethods") {
                    Some(Json::Arr(items)) => items.as_slice(),
                    _ => &[],
                };
                let can_generate = methods
                    .iter()
                    .any(|m| m.as_str() == Some("generateContent"));
                let lower = name.to_lowercase();
                let audio = can_generate && (lower.contains("gemini") || lower.contains("audio"));
                out.push(
                    Json::obj()
                        .with("id", Json::string(name.as_str()))
                        .with("name", Json::string(display.as_str()))
                        .with("owned_by", Json::string("google"))
                        .with("audio_capable", Json::Bool(audio))
                        .with("chat_capable", Json::Bool(can_generate)),
                );
            }
        }
        KIND_OLLAMA => {
            for item in body.get("models").arr_or() {
                let name = item.get("name").str_or("");
                if name.is_empty() {
                    continue;
                }
                let lower = name.to_lowercase();
                let family = item
                    .get("details")
                    .and_then(|d| d.get("family"))
                    .str_or("local");
                out.push(
                    Json::obj()
                        .with("id", Json::string(name.as_str()))
                        .with("name", Json::string(name.as_str()))
                        .with("owned_by", Json::string(family.as_str()))
                        .with("audio_capable", Json::Bool(lower.contains("whisper") || lower.contains("audio")))
                        .with("chat_capable", Json::Bool(true)),
                );
            }
        }
        KIND_ANTHROPIC => {
            for item in body.get("data").arr_or() {
                let id = item.get("id").str_or("");
                if id.is_empty() {
                    continue;
                }
                let display = item.get("display_name").str_or(&id);
                out.push(
                    Json::obj()
                        .with("id", Json::string(id.as_str()))
                        .with("name", Json::string(display.as_str()))
                        .with("owned_by", Json::string("anthropic"))
                        .with("audio_capable", Json::Bool(false))
                        .with("chat_capable", Json::Bool(true)),
                );
            }
        }
        _ => return Err(format!("unsupported kind: {}", kind)),
    }
    Ok(Json::Arr(out))
}

pub fn build_transcribe_request(p: &Json, audio_path: &str, language: &str) -> Result<Json, String> {
    let kind = p.get("kind").str_or(KIND_OPENAI);
    let base = trim_slash(&p.get("base_url").str_or(""));
    let model = p.get("stt_model").str_or("");
    if base.is_empty() {
        return Err("base_url is required".into());
    }
    if model.is_empty() {
        return Err("stt_model is required".into());
    }
    match kind.as_str() {
        KIND_OPENAI | KIND_MOCK => {
            let url = format!("{}/audio/transcriptions", base);
            let mut form = Json::obj()
                .with("model", Json::string(model.as_str()))
                .with("response_format", Json::string("verbose_json"))
                .with("file", Json::string(audio_path));
            if !language.is_empty() {
                form.set("language", Json::string(language));
            }
            Ok(Json::obj()
                .with("kind", Json::string("multipart"))
                .with("url", Json::string(url.as_str()))
                .with("method", Json::string("POST"))
                .with("key_location", Json::string("bearer"))
                .with("form", form)
                .with("headers", Json::obj())
                .with("body", Json::Null)
                .with("model", Json::string(model.as_str()))
                .with("audio_path", Json::string(audio_path)))
        }
        KIND_GEMINI => {
            let url = format!("{}/models/{}:generateContent", base, model);
            let prompt = "Transcribe this audio in English. Return a plain transcript. \
If you can, prefix each speaker turn or segment with a timestamp like [mm:ss]. \
Do not invent timestamps you cannot hear.";
            Ok(Json::obj()
                .with("kind", Json::string("gemini_audio"))
                .with("url", Json::string(url.as_str()))
                .with("method", Json::string("POST"))
                .with("key_location", Json::string("query"))
                .with("audio_path", Json::string(audio_path))
                .with("model", Json::string(model.as_str()))
                .with("mime_type", Json::string("audio/mp4"))
                .with("prompt", Json::string(prompt))
                .with("headers", Json::obj())
                .with("body", Json::Null))
        }
        KIND_OLLAMA => Err(
            "Ollama speech-to-text is not a documented stable API in this build. Use an OpenAI-compatible STT provider or Gemini.".into(),
        ),
        KIND_ANTHROPIC => Err(
            "Anthropic does not document a public speech-to-text endpoint. Use a separate STT provider.".into(),
        ),
        _ => Err(format!("unsupported kind: {}", kind)),
    }
}

/// messages: OpenAI-style [{role, content}]
pub fn build_chat_blueprint(p: &Json, messages: &Json) -> Result<Json, String> {
    let kind = p.get("kind").str_or(KIND_OPENAI);
    let base = trim_slash(&p.get("base_url").str_or(""));
    let model = p.get("chat_model").str_or("");
    if base.is_empty() {
        return Err("base_url is required".into());
    }
    if model.is_empty() {
        return Err("chat_model is required".into());
    }
    match kind.as_str() {
        KIND_OPENAI | KIND_MOCK => Ok(Json::obj()
            .with("kind", Json::string("openai_chat"))
            .with("url", Json::string(format!("{}/chat/completions", base).as_str()))
            .with("method", Json::string("POST"))
            .with("key_location", Json::string("bearer"))
            .with("model", Json::string(model.as_str()))
            .with(
                "body",
                Json::obj()
                    .with("model", Json::string(model.as_str()))
                    .with("messages", messages.clone())
                    .with("temperature", Json::Num(0.2))
                    .with("stream", Json::Bool(false)),
            )),
        KIND_GEMINI => Ok(Json::obj()
            .with("kind", Json::string("gemini_chat"))
            .with(
                "url",
                Json::string(format!("{}/models/{}:generateContent", base, model).as_str()),
            )
            .with("method", Json::string("POST"))
            .with("key_location", Json::string("query"))
            .with("model", Json::string(model.as_str()))
            .with(
                "body",
                Json::obj()
                    .with("contents", messages.clone())
                    .with(
                        "generationConfig",
                        Json::obj().with("temperature", Json::Num(0.2)),
                    ),
            )),
        KIND_ANTHROPIC => Ok(Json::obj()
            .with("kind", Json::string("anthropic_chat"))
            .with("url", Json::string(format!("{}/messages", base).as_str()))
            .with("method", Json::string("POST"))
            .with("key_location", Json::string("x-api-key"))
            .with("model", Json::string(model.as_str()))
            .with(
                "body",
                Json::obj()
                    .with("model", Json::string(model.as_str()))
                    .with("max_tokens", Json::Int(4096))
                    .with("messages", messages.clone()),
            )),
        KIND_OLLAMA => Ok(Json::obj()
            .with("kind", Json::string("ollama_chat"))
            .with("url", Json::string(format!("{}/api/chat", base).as_str()))
            .with("method", Json::string("POST"))
            .with("key_location", Json::string("none"))
            .with("model", Json::string(model.as_str()))
            .with(
                "body",
                Json::obj()
                    .with("model", Json::string(model.as_str()))
                    .with("stream", Json::Bool(false))
                    .with("messages", messages.clone()),
            )),
        _ => Err(format!("unsupported kind: {}", kind)),
    }
}

pub fn extract_chat_text(kind: &str, body: &Json) -> Result<String, String> {
    match kind {
        KIND_OPENAI | KIND_MOCK => {
            let choice = crate::json::arr_of(body.get("choices"))
                .first()
                .ok_or("no choices in response")?;
            let msg = choice.get("message").ok_or("no message in choice")?;
            Ok(msg.get("content").str_or(""))
        }
        KIND_GEMINI => {
            let first = crate::json::arr_of(body.get("candidates"))
                .first()
                .ok_or("no candidates in response")?;
            let parts = first
                .get("content")
                .and_then(|c| c.get("parts"))
                .map(|v| v.as_arr())
                .unwrap_or(None)
                .unwrap_or(&[]);
            let mut text = String::new();
            for p in parts {
                if let Some(t) = p.get("text").and_then(|x| x.as_str()) {
                    text.push_str(t);
                }
            }
            if text.is_empty() {
                return Err("empty gemini response".into());
            }
            Ok(text)
        }
        KIND_ANTHROPIC => {
            let mut text = String::new();
            for c in body.get("content").arr_or() {
                if c.get("type").and_then(|x| x.as_str()) == Some("text") {
                    if let Some(t) = c.get("text").and_then(|x| x.as_str()) {
                        text.push_str(t);
                    }
                }
            }
            if text.is_empty() {
                return Err("empty anthropic response".into());
            }
            Ok(text)
        }
        KIND_OLLAMA => {
            let msg = body.get("message").ok_or("no message in response")?;
            Ok(msg.get("content").str_or(""))
        }
        _ => Err(format!("unsupported kind: {}", kind)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn models_request_shapes() {
        let p = Json::obj()
            .with("kind", Json::string("openai"))
            .with("base_url", Json::string("https://api.openai.com/v1/"));
        let r = build_models_request(&p).unwrap();
        assert_eq!(
            r.get("url").unwrap().as_str(),
            Some("https://api.openai.com/v1/models")
        );
        assert_eq!(r.get("key_location").unwrap().as_str(), Some("bearer"));
    }

    #[test]
    fn parse_openai_models() {
        let body = Json::parse(
            r#"{"data":[{"id":"whisper-1","owned_by":"openai"},{"id":"gpt-4o-mini"}]}"#,
        )
        .unwrap();
        let models = parse_models("openai", &body).unwrap();
        assert_eq!(models.arr_or().len(), 2);
        let first = &models.arr_or()[0];
        assert_eq!(first.get("id").unwrap().as_str(), Some("whisper-1"));
        assert!(first.get("audio_capable").unwrap().as_bool().unwrap());
    }

    #[test]
    fn transcribe_requires_model() {
        let p = Json::obj()
            .with("kind", Json::string("openai"))
            .with("base_url", Json::string("https://x/v1"));
        assert!(build_transcribe_request(&p, "/tmp/a.m4a", "en").is_err());
    }

    #[test]
    fn extract_openai_chat() {
        let body = Json::parse(r#"{"choices":[{"message":{"content":"hi"}}]}"#).unwrap();
        assert_eq!(extract_chat_text("openai", &body).unwrap(), "hi");
    }

    #[test]
    fn anthropic_no_stt() {
        let p = Json::obj()
            .with("kind", Json::string("anthropic"))
            .with("base_url", Json::string("https://api.anthropic.com/v1"))
            .with("stt_model", Json::string("claude"));
        assert!(build_transcribe_request(&p, "/tmp/a.m4a", "").is_err());
    }

    #[test]
    fn presets_include_mock() {
        let list = presets();
        assert!(list
            .arr_or()
            .iter()
            .any(|p| p.get("id").and_then(|x| x.as_str()) == Some("mock")));
    }
}
