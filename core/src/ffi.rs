//! C ABI for the Swift app. One dispatcher keeps the FFI surface small.
//!
//! Swift calls:
//!   recanalyx_call(method, payload_json) -> result_json
//!   recanalyx_free(ptr)
//!   recanalyx_version()

use crate::chat as chatmod;
use crate::chunking;
use crate::export;
use crate::ids;
use crate::json::{Json, JsonOpt};
use crate::models::*;
use crate::pipeline;
use crate::providers;
use crate::store::{atomic_write, Store};
use std::ffi::{c_char, CStr, CString};
use std::path::Path;
use std::sync::{Mutex, OnceLock};

static STORE: OnceLock<Mutex<Option<Store>>> = OnceLock::new();

fn slot() -> &'static Mutex<Option<Store>> {
    STORE.get_or_init(|| Mutex::new(None))
}

fn store() -> Result<std::sync::MutexGuard<'static, Option<Store>>, String> {
    slot().lock().map_err(|e| format!("store lock: {}", e))
}

fn as_store<'a>(guard: &'a std::sync::MutexGuard<'static, Option<Store>>) -> Result<&'a Store, String> {
    guard.as_ref().ok_or_else(|| "store not open".to_string())
}

fn ok(data: Json) -> *mut c_char {
    let payload = Json::obj()
        .with("ok", Json::Bool(true))
        .with("data", data);
    to_c(&payload.to_string())
}

fn err(msg: &str) -> *mut c_char {
    let payload = Json::obj()
        .with("ok", Json::Bool(false))
        .with("error", Json::string(msg));
    to_c(&payload.to_string())
}

fn to_c(s: &str) -> *mut c_char {
    match CString::new(s) {
        Ok(c) => c.into_raw(),
        Err(_) => CString::new("{\"ok\":false,\"error\":\"internal nul in string\"}")
            .expect("static")
            .into_raw(),
    }
}

unsafe fn from_c(ptr: *const c_char) -> String {
    if ptr.is_null() {
        return String::new();
    }
    CStr::from_ptr(ptr).to_string_lossy().into_owned()
}

#[no_mangle]
pub extern "C" fn recanalyx_version() -> *mut c_char {
    ok(
        Json::obj()
            .with("version", Json::string("1.0.0"))
            .with("rust", Json::string("1.100.1"))
            .with("brand", Json::string("RecAnalytiX")),
    )
}

#[no_mangle]
pub extern "C" fn recanalyx_free(ptr: *mut c_char) {
    if ptr.is_null() {
        return;
    }
    unsafe {
        drop(CString::from_raw(ptr));
    }
}

#[no_mangle]
pub extern "C" fn recanalyx_call(method: *const c_char, payload: *const c_char) -> *mut c_char {
    let method = unsafe { from_c(method) };
    let payload_raw = unsafe { from_c(payload) };
    let payload = match Json::parse(&payload_raw) {
        Ok(v) => v,
        Err(e) => return err(&format!("bad payload JSON: {}", e)),
    };
    match dispatch(&method, payload) {
        Ok(data) => ok(data),
        Err(e) => err(&e),
    }
}

fn dispatch(method: &str, p: Json) -> Result<Json, String> {
    match method {
        "ping" => Ok(Json::obj().with("pong", Json::Bool(true))),
        "store.open" => {
            let root = p.get("root").str_or("");
            if root.trim().is_empty() {
                return Err("root is required".into());
            }
            let opened = Store::open(Path::new(&root))?;
            let mut guard = store()?;
            *guard = Some(opened);
            Ok(Json::obj().with("opened", Json::Bool(true)))
        }
        "store.stats" => {
            let guard = store()?;
            Ok(as_store(&guard)?.stats())
        }
        "store.list" => {
            let guard = store()?;
            let items = as_store(&guard)?.list()?;
            Ok(Json::Arr(items.iter().map(|r| r.to_json()).collect()))
        }
        "store.get" => {
            let guard = store()?;
            Ok(as_store(&guard)?.get(&p.get("id").str_or(""))?.to_json())
        }
        "store.create" => {
            let guard = store()?;
            let title = p.get("title").str_or("Untitled recording");
            let recorded_at = p.get("recorded_at").str_or(&ids::now_iso());
            Ok(as_store(&guard)?
                .create(&title, &recorded_at)?
                .to_json())
        }
        "store.update" => {
            let guard = store()?;
            let id = p.get("id").str_or("");
            let patch = p.get("patch").cloned().unwrap_or_else(Json::obj);
            Ok(as_store(&guard)?.update(&id, &patch)?.to_json())
        }
        "store.delete" => {
            let guard = store()?;
            let id = p.get("id").str_or("");
            as_store(&guard)?.delete(&id)?;
            Ok(Json::obj().with("deleted", Json::Bool(true)))
        }
        "store.attach_audio" => {
            let guard = store()?;
            let id = p.get("id").str_or("");
            let src = p.get("src").str_or("");
            let duration = p.get("duration_secs").f64_or(0.0);
            Ok(as_store(&guard)?
                .attach_audio(&id, Path::new(&src), duration)?
                .to_json())
        }
        "store.save_transcript" => {
            let guard = store()?;
            let id = p.get("id").str_or("");
            let t = Transcript::from_json(p.get("transcript").ok_or("missing transcript")?)
                .ok_or("invalid transcript")?;
            as_store(&guard)?.save_transcript(&id, &t)?;
            Ok(Json::obj().with("saved", Json::Bool(true)))
        }
        "store.load_transcript" => {
            let guard = store()?;
            let id = p.get("id").str_or("");
            match as_store(&guard)?.load_transcript(&id)? {
                Some(t) => Ok(t.to_json()),
                None => Ok(Json::Null),
            }
        }
        "store.save_analysis" => {
            let guard = store()?;
            let id = p.get("id").str_or("");
            let a = Analysis::from_json(p.get("analysis").ok_or("missing analysis")?)
                .ok_or("invalid analysis")?;
            as_store(&guard)?.save_analysis(&id, &a)?;
            Ok(Json::obj().with("saved", Json::Bool(true)))
        }
        "store.load_analysis" => {
            let guard = store()?;
            let id = p.get("id").str_or("");
            match as_store(&guard)?.load_analysis(&id)? {
                Some(a) => Ok(a.to_json()),
                None => Ok(Json::Null),
            }
        }
        "store.append_chat" => {
            let guard = store()?;
            let id = p.get("id").str_or("");
            let msgs: Vec<ChatMessage> = p
                .get("messages")
                .arr_or()
                .iter()
                .filter_map(ChatMessage::from_json)
                .collect();
            as_store(&guard)?.append_chat(&id, &msgs)?;
            Ok(Json::obj().with("saved", Json::Bool(true)))
        }
        "store.load_chat" => {
            let guard = store()?;
            let id = p.get("id").str_or("");
            let msgs = as_store(&guard)?.load_chat(&id)?;
            Ok(Json::Arr(msgs.iter().map(|m| m.to_json()).collect()))
        }
        "store.clear_chat" => {
            let guard = store()?;
            let id = p.get("id").str_or("");
            as_store(&guard)?.clear_chat(&id)?;
            Ok(Json::obj().with("cleared", Json::Bool(true)))
        }
        "providers.presets" => Ok(providers::presets()),
        "providers.build_models_request" => {
            providers::build_models_request(p.get("provider").unwrap_or(&Json::obj()))
        }
        "providers.parse_models" => {
            let kind = p.get("kind").str_or("openai");
            let body = p.get("body").ok_or("missing body")?;
            providers::parse_models(&kind, body)
        }
        "pipeline.build_transcribe_request" => {
            let provider = p.get("provider").cloned().unwrap_or_else(Json::obj);
            let audio_path = p.get("audio_path").str_or("");
            let language = p.get("language").str_or("en");
            providers::build_transcribe_request(&provider, &audio_path, &language)
        }
        "pipeline.parse_transcribe" => {
            let kind = p.get("kind").str_or("openai");
            let body = p.get("body").ok_or("missing body")?;
            let t = pipeline::parse_transcription(&kind, body)?;
            Ok(t.to_json())
        }
        "pipeline.build_analysis" => {
            let guard = store()?;
            let s = as_store(&guard)?;
            let id = p.get("id").str_or("");
            let rec = s.get(&id)?;
            let t = s.load_transcript(&id)?.ok_or("no transcript yet")?;
            let chunk_chars = p.get("chunk_chars").i64_or(8000).max(500) as usize;
            let chunks = chunking::chunk_transcript(&t, chunk_chars);
            let provider = p.get("provider").cloned().unwrap_or_else(Json::obj);
            let messages = pipeline::build_analysis_messages(&rec, &t, &chunks);
            let blueprint = providers::build_chat_blueprint(&provider, &messages)?;
            Ok(Json::obj()
                .with("blueprint", blueprint)
                .with("chunk_count", Json::Int(chunks.len() as i64))
                .with(
                    "transcript_chars",
                    Json::Int(t.segments.iter().map(|s| s.text.len()).sum::<usize>() as i64),
                )
                .with("timestamps_available", Json::Bool(t.timestamps_available)))
        }
        "pipeline.parse_analysis" => {
            let guard = store()?;
            let s = as_store(&guard)?;
            let id = p.get("id").str_or("");
            let rec = s.get(&id)?;
            let t = s.load_transcript(&id)?.ok_or("no transcript yet")?;
            let model = p.get("model").str_or("unknown");
            let text = p.get("text").str_or("");
            let a = pipeline::parse_analysis(&model, &text, &rec, &t)?;
            s.save_analysis(&id, &a)?;
            Ok(a.to_json())
        }
        "pipeline.build_chat" => {
            let guard = store()?;
            let s = as_store(&guard)?;
            let id = p.get("id").str_or("");
            let rec = s.get(&id)?;
            let t = s.load_transcript(&id)?.ok_or("no transcript yet")?;
            let chunk_chars = p.get("chunk_chars").str_or("8000").parse::<usize>().unwrap_or(8000).max(500);
            let chunks = chunking::chunk_transcript(&t, chunk_chars);
            let history: Vec<ChatMessage> = p
                .get("history")
                .arr_or()
                .iter()
                .filter_map(ChatMessage::from_json)
                .collect();
            let question = p.get("question").str_or("");
            if question.trim().is_empty() {
                return Err("question is empty".into());
            }
            let messages = chatmod::build_chat_messages(&rec, &t, &chunks, &history, &question);
            let provider = p.get("provider").cloned().unwrap_or_else(Json::obj);
            providers::build_chat_blueprint(&provider, &messages)
        }
        "pipeline.parse_chat" => {
            let guard = store()?;
            let s = as_store(&guard)?;
            let id = p.get("id").str_or("");
            let t = s.load_transcript(&id)?.ok_or("no transcript yet")?;
            let kind = p.get("kind").str_or("openai");
            let model = p.get("model").str_or("unknown");
            let body = p.get("body").ok_or("missing body")?;
            let msg = chatmod::parse_chat_reply(&kind, &body, &t, &model)?;
            s.append_chat(&id, &[msg.clone()])?;
            Ok(msg.to_json())
        }
        "export.markdown" => {
            let guard = store()?;
            let s = as_store(&guard)?;
            let id = p.get("id").str_or("");
            let rec = s.get(&id)?;
            let t = s.load_transcript(&id)?;
            let a = s.load_analysis(&id)?;
            let chat = s.load_chat(&id)?;
            Ok(Json::obj().with(
                "markdown",
                Json::string(export::build_markdown(&rec, t.as_ref(), a.as_ref(), &chat).as_str()),
            ))
        }
        "export.ai_pack" => {
            let guard = store()?;
            let s = as_store(&guard)?;
            let id = p.get("id").str_or("");
            let rec = s.get(&id)?;
            let t = s.load_transcript(&id)?;
            let a = s.load_analysis(&id)?;
            let target = p.get("target").str_or("zcode");
            Ok(Json::obj().with(
                "text",
                Json::string(export::build_ai_pack(&target, &rec, t.as_ref(), a.as_ref()).as_str()),
            ))
        }
        "bench.run" => Ok(bench()),
        _ => Err(format!("unknown method: {}", method)),
    }
}

fn bench() -> Json {
    let dir = std::env::temp_dir().join(format!("recanalyx-bench-{}", ids::new_id()));
    let store = match Store::open(&dir) {
        Ok(s) => s,
        Err(e) => {
            let _ = std::fs::remove_dir_all(&dir);
            return Json::obj().with("error", Json::string(e.as_str()));
        }
    };
    let n = 200;
    let start = std::time::Instant::now();
    let mut rec_ids = Vec::new();
    for i in 0..n {
        if let Ok(rec) = store.create(&format!("Bench {}", i), &ids::now_iso()) {
            rec_ids.push(rec.id);
        }
    }
    let create_ms = start.elapsed().as_millis() as i64;
    let start = std::time::Instant::now();
    for id in &rec_ids {
        let _ = store.get(id);
    }
    let read_ms = start.elapsed().as_millis() as i64;

    let t = Transcript {
        language: Some("en".into()),
        source: "bench".into(),
        generated_at: String::new(),
        timestamps_available: true,
        segments: (0..500)
            .map(|i| Segment {
                start: Some(i as f64),
                end: Some(i as f64 + 0.8),
                text: format!("segment {} with some meeting words", i),
                speaker: Some("Alice".into()),
            })
            .collect(),
    };
    let start = std::time::Instant::now();
    let chunks = chunking::chunk_transcript(&t, 4000);
    let chunk_ms = start.elapsed().as_millis() as i64;

    let start = std::time::Instant::now();
    for id in rec_ids.iter().take(50) {
        let _ = store.save_transcript(id, &t);
    }
    let save_ms = start.elapsed().as_millis() as i64;

    let start = std::time::Instant::now();
    let payload = Json::obj().with("hello", Json::string("world")).to_string();
    for i in 0..100 {
        let p = dir.join(format!("aw{}.json", i));
        let _ = atomic_write(&p, payload.as_bytes());
    }
    let atomic_ms = start.elapsed().as_millis() as i64;

    let _ = std::fs::remove_dir_all(&dir);
    Json::obj()
        .with("creates", Json::Int(n))
        .with("create_ms", Json::Int(create_ms))
        .with("read_ms", Json::Int(read_ms))
        .with("chunk_ms", Json::Int(chunk_ms))
        .with("chunk_count", Json::Int(chunks.len() as i64))
        .with("segments", Json::Int(500))
        .with("save_50_transcripts_ms", Json::Int(save_ms))
        .with("atomic_writes_100_ms", Json::Int(atomic_ms))
        .with("zero_deps", Json::Bool(true))
}

// Re-export Path use so the import is not unused if dispatch shrinks.
#[allow(dead_code)]
fn _path_used(p: &Path) -> bool {
    p.exists()
}
