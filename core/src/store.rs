//! Local store: Application Support/RecAnalytiX/recordings/<id>/
//! Atomic JSON writes. Crash recovery on open.

use crate::ids;
use crate::json::Json;
use crate::models::*;
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};

pub struct Store {
    root: PathBuf,
}

impl Store {
    pub fn open(root: &Path) -> Result<Store, String> {
        if root.as_os_str().is_empty() {
            return Err("empty store root".into());
        }
        fs::create_dir_all(root.join("recordings")).map_err(|e| e.to_string())?;
        let store = Store { root: root.to_path_buf() };
        let recovered = store.recover()?;
        if recovered > 0 {
            // keep a small marker for diagnostics; never log secrets
            let _ = atomic_write(
                &root.join("last_recovery.json"),
                Json::obj()
                    .with("at", Json::string(ids::now_iso().as_str()))
                    .with("recovered", Json::Int(recovered as i64))
                    .pretty()
                    .as_bytes(),
            );
        }
        Ok(store)
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    pub fn recover(&self) -> Result<usize, String> {
        let mut recovered = 0;
        for id in self.list_ids()? {
            let path = self.recording_path(&id);
            let raw = match fs::read_to_string(&path) {
                Ok(r) => r,
                Err(_) => continue,
            };
            let v = match Json::parse(&raw) {
                Ok(v) => v,
                Err(_) => continue,
            };
            let mut rec = match Recording::from_json(&v) {
                Some(r) => r,
                None => continue,
            };
            if rec.status == STATUS_RECORDING {
                let audio = self.audio_file(&id);
                if audio.exists() && fs::metadata(&audio).map(|m| m.len() > 1024).unwrap_or(false) {
                    rec.status = STATUS_READY.to_string();
                    rec.audio_file = Some("audio.m4a".to_string());
                    rec.audio_size = fs::metadata(&audio).map(|m| m.len()).unwrap_or(0);
                } else {
                    rec.status = STATUS_ERROR.to_string();
                    rec.about = if rec.about.is_empty() {
                        String::from("Recovered after a crash before audio was finalized.")
                    } else {
                        rec.about
                    };
                }
                let _ = atomic_write(&path, rec.to_json().pretty().as_bytes());
                recovered += 1;
            }
        }
        Ok(recovered)
    }

    pub fn list(&self) -> Result<Vec<Recording>, String> {
        let mut items = Vec::new();
        for id in self.list_ids()? {
            if let Ok(rec) = self.get(&id) {
                items.push(rec);
            }
        }
        items.sort_by(|a, b| b.recorded_at.cmp(&a.recorded_at));
        Ok(items)
    }

    pub fn list_ids(&self) -> Result<Vec<String>, String> {
        let dir = self.root.join("recordings");
        let mut ids = Vec::new();
        let entries = fs::read_dir(&dir).map_err(|e| e.to_string())?;
        for entry in entries {
            let entry = entry.map_err(|e| e.to_string())?;
            let name = entry.file_name().to_string_lossy().to_string();
            if name.starts_with('.') {
                continue;
            }
            if entry.path().is_dir() {
                if fs::metadata(entry.path().join("recording.json")).is_ok() {
                    ids.push(name);
                }
            }
        }
        Ok(ids)
    }

    pub fn get(&self, id: &str) -> Result<Recording, String> {
        let path = self.recording_path(id);
        let raw = fs::read_to_string(&path).map_err(|e| format!("read recording: {}", e))?;
        let v = Json::parse(&raw).map_err(|e| e.to_string())?;
        Recording::from_json(&v).ok_or_else(|| "invalid recording.json".to_string())
    }

    pub fn create(&self, title: &str, recorded_at: &str) -> Result<Recording, String> {
        let mut rec = Recording::new(title.to_string(), recorded_at.to_string());
        if rec.title.trim().is_empty() {
            rec.title = "Untitled recording".to_string();
        }
        let dir = self.recording_dir(&rec.id);
        fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
        atomic_write(&self.recording_path(&rec.id), rec.to_json().pretty().as_bytes())?;
        Ok(rec)
    }

    pub fn update(&self, id: &str, patch: &Json) -> Result<Recording, String> {
        let mut rec = self.get(id)?;
        if let Some(v) = patch.get("title") {
            let t = v.str_or("Untitled");
            if !t.trim().is_empty() {
                rec.title = t;
            }
        }
        if let Some(v) = patch.get("about") {
            rec.about = v.str_or("");
        }
        if let Some(v) = patch.get("instructions") {
            rec.instructions = v.str_or("");
        }
        if let Some(v) = patch.get("participants") {
            rec.participants = v
                .arr_or()
                .iter()
                .filter_map(|x| x.as_str().map(|s| s.trim().to_string()))
                .filter(|s| !s.is_empty())
                .collect();
        }
        if let Some(v) = patch.get("recorded_at") {
            rec.recorded_at = v.str_or(&rec.recorded_at);
        }
        if let Some(v) = patch.get("duration_secs") {
            if let Some(d) = v.as_f64() {
                rec.duration_secs = d.max(0.0);
            }
        }
        if let Some(v) = patch.get("status") {
            let s = v.str_or(&rec.status);
            if matches!(s.as_str(), STATUS_READY | STATUS_PROCESSING | STATUS_ERROR | STATUS_RECORDING) {
                rec.status = s;
            }
        }
        if let Some(v) = patch.get("consent_notified") {
            rec.consent_notified = v.bool_or(rec.consent_notified);
        }
        if let Some(v) = patch.get("audio_file") {
            rec.audio_file = v.as_str().map(|s| s.to_string());
        }
        if let Some(v) = patch.get("audio_size") {
            rec.audio_size = v.i64_or(rec.audio_size as i64).max(0) as u64;
        }
        let payload = rec.to_json().pretty();
        atomic_write(&self.recording_path(id), payload.as_bytes())?;
        Ok(rec)
    }

    pub fn delete(&self, id: &str) -> Result<(), String> {
        if id.contains('/') || id.contains("..") {
            return Err("invalid id".into());
        }
        let dir = self.recording_dir(id);
        if !dir.exists() {
            return Err("not found".into());
        }
        fs::remove_dir_all(&dir).map_err(|e| e.to_string())
    }

    pub fn recording_dir(&self, id: &str) -> PathBuf {
        self.root.join("recordings").join(id)
    }

    pub fn recording_path(&self, id: &str) -> PathBuf {
        self.recording_dir(id).join("recording.json")
    }

    pub fn audio_file(&self, id: &str) -> PathBuf {
        self.recording_dir(id).join("audio.m4a")
    }

    pub fn attach_audio(&self, id: &str, src: &Path, duration: f64) -> Result<Recording, String> {
        let dest = self.audio_file(id);
        if src != dest {
            fs::copy(src, &dest).map_err(|e| format!("copy audio: {}", e))?;
        }
        let size = fs::metadata(&dest).map(|m| m.len()).unwrap_or(0);
        let patch = Json::obj()
            .with("audio_file", Json::string("audio.m4a"))
            .with("audio_size", Json::Int(size as i64))
            .with("duration_secs", Json::from_f64(duration.max(0.0)))
            .with("status", Json::string(STATUS_READY));
        self.update(id, &patch)
    }

    pub fn save_transcript(&self, id: &str, t: &Transcript) -> Result<(), String> {
        let payload = t.to_json().pretty();
        atomic_write(&self.recording_dir(id).join("transcript.json"), payload.as_bytes())?;
        let patch = Json::obj().with("has_transcript", Json::Bool(true));
        self.update(id, &patch)?;
        Ok(())
    }

    pub fn load_transcript(&self, id: &str) -> Result<Option<Transcript>, String> {
        let path = self.recording_dir(id).join("transcript.json");
        if !path.exists() {
            return Ok(None);
        }
        let raw = fs::read_to_string(&path).map_err(|e| e.to_string())?;
        let v = Json::parse(&raw).map_err(|e| e.to_string())?;
        Ok(Transcript::from_json(&v))
    }

    pub fn save_analysis(&self, id: &str, a: &Analysis) -> Result<(), String> {
        let payload = a.to_json().pretty();
        atomic_write(&self.recording_dir(id).join("analysis.json"), payload.as_bytes())?;
        let patch = Json::obj().with("has_analysis", Json::Bool(true));
        self.update(id, &patch)?;
        Ok(())
    }

    pub fn load_analysis(&self, id: &str) -> Result<Option<Analysis>, String> {
        let path = self.recording_dir(id).join("analysis.json");
        if !path.exists() {
            return Ok(None);
        }
        let raw = fs::read_to_string(&path).map_err(|e| e.to_string())?;
        let v = Json::parse(&raw).map_err(|e| e.to_string())?;
        Ok(Analysis::from_json(&v))
    }

    pub fn append_chat(&self, id: &str, messages: &[ChatMessage]) -> Result<(), String> {
        let path = self.recording_dir(id).join("chat.json");
        let mut existing: Vec<ChatMessage> = Vec::new();
        if path.exists() {
            let raw = fs::read_to_string(&path).map_err(|e| e.to_string())?;
            if let Ok(v) = Json::parse(&raw) {
                existing = v
                    .arr_or()
                    .iter()
                    .filter_map(ChatMessage::from_json)
                    .collect();
            }
        }
        existing.extend_from_slice(messages);
        let arr = Json::Arr(existing.iter().map(|m| m.to_json()).collect());
        atomic_write(&path, arr.pretty().as_bytes())?;
        let patch = Json::obj().with("chat_count", Json::Int(existing.len() as i64));
        self.update(id, &patch)?;
        Ok(())
    }

    pub fn load_chat(&self, id: &str) -> Result<Vec<ChatMessage>, String> {
        let path = self.recording_dir(id).join("chat.json");
        if !path.exists() {
            return Ok(Vec::new());
        }
        let raw = fs::read_to_string(&path).map_err(|e| e.to_string())?;
        let v = Json::parse(&raw).map_err(|e| e.to_string())?;
        Ok(v.arr_or().iter().filter_map(ChatMessage::from_json).collect())
    }

    pub fn clear_chat(&self, id: &str) -> Result<(), String> {
        let path = self.recording_dir(id).join("chat.json");
        if path.exists() {
            fs::remove_file(&path).map_err(|e| e.to_string())?;
        }
        let patch = Json::obj().with("chat_count", Json::Int(0));
        self.update(id, &patch)?;
        Ok(())
    }

    pub fn stats(&self) -> Json {
        let items = self.list().unwrap_or_default();
        Json::obj()
            .with("count", Json::Int(items.len() as i64))
            .with(
                "total_duration",
                Json::from_f64(items.iter().map(|r| r.duration_secs).sum()),
            )
            .with(
                "with_transcript",
                Json::Int(items.iter().filter(|r| r.has_transcript).count() as i64),
            )
            .with("root", Json::string(self.root.to_string_lossy().as_ref()))
    }
}

pub fn atomic_write(path: &Path, data: &[u8]) -> Result<(), String> {
    let parent = path
        .parent()
        .ok_or_else(|| "no parent".to_string())?;
    fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    let tmp = parent.join(format!(
        ".{}.tmp",
        path.file_name()
            .map(|n| n.to_string_lossy().to_string())
            .unwrap_or_else(|| ids::new_id())
    ));
    {
        let mut f = fs::File::create(&tmp).map_err(|e| e.to_string())?;
        f.write_all(data).map_err(|e| e.to_string())?;
        f.sync_all().map_err(|e| e.to_string())?;
    }
    fs::rename(&tmp, path).map_err(|e| {
        let _ = fs::remove_file(&tmp);
        e.to_string()
    })?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tmp_store() -> Store {
        let dir = std::env::temp_dir().join(format!("recanalyx-test-{}", ids::new_id()));
        Store::open(&dir).unwrap()
    }

    #[test]
    fn create_update_get() {
        let store = tmp_store();
        let rec = store.create("Standup", &ids::now_iso()).unwrap();
        assert_eq!(rec.title, "Standup");
        let patch = Json::obj()
            .with("about", Json::string("daily sync"))
            .with("instructions", Json::string("Be concise"))
            .with("participants", Json::Arr(vec![Json::string("Alice"), Json::string("Bob")]));
        let updated = store.update(&rec.id, &patch).unwrap();
        assert_eq!(updated.about, "daily sync");
        assert_eq!(updated.participants.len(), 2);
        let loaded = store.get(&rec.id).unwrap();
        assert_eq!(loaded.instructions, "Be concise");
        store.delete(&rec.id).unwrap();
        assert!(store.get(&rec.id).is_err());
    }

    #[test]
    fn transcript_roundtrip() {
        let store = tmp_store();
        let rec = store.create("t", &ids::now_iso()).unwrap();
        let t = Transcript {
            language: Some("en".into()),
            source: "mock".into(),
            generated_at: ids::now_iso(),
            timestamps_available: true,
            segments: vec![Segment {
                start: Some(1.0),
                end: Some(2.5),
                text: "hello world".into(),
                speaker: Some("Alice".into()),
            }],
        };
        store.save_transcript(&rec.id, &t).unwrap();
        let loaded = store.load_transcript(&rec.id).unwrap().unwrap();
        assert!(loaded.timestamps_available);
        assert_eq!(loaded.segments[0].text, "hello world");
        assert_eq!(loaded.segments[0].start, Some(1.0));
    }

    #[test]
    fn chat_append() {
        let store = tmp_store();
        let rec = store.create("c", &ids::now_iso()).unwrap();
        let m = ChatMessage::new("user", "what was decided?".into(), "mock".into());
        store.append_chat(&rec.id, &[m]).unwrap();
        let all = store.load_chat(&rec.id).unwrap();
        assert_eq!(all.len(), 1);
        assert_eq!(all[0].role, "user");
        store.clear_chat(&rec.id).unwrap();
        assert_eq!(store.load_chat(&rec.id).unwrap().len(), 0);
    }

    #[test]
    fn attach_audio_sets_file() {
        let store = tmp_store();
        let rec = store.create("audio", &ids::now_iso()).unwrap();
        let src = std::env::temp_dir().join(format!("src-{}.m4a", ids::new_id()));
        std::fs::write(&src, b"fake-audio-bytes").unwrap();
        let updated = store.attach_audio(&rec.id, &src, 3.0).unwrap();
        assert_eq!(updated.audio_file.as_deref(), Some("audio.m4a"));
        assert!(updated.audio_size > 0);
        assert!((updated.duration_secs - 3.0).abs() < 0.001);
        assert!(store.audio_file(&rec.id).exists());
        let _ = std::fs::remove_file(&src);
    }

    #[test]
    fn recover_marks_recording_complete() {
        let store = tmp_store();
        let rec = store.create("crash", &ids::now_iso()).unwrap();
        store
            .update(
                &rec.id,
                &Json::obj().with("status", Json::string(STATUS_RECORDING)),
            )
            .unwrap();
        // no audio -> error
        store.recover().unwrap();
        assert_eq!(store.get(&rec.id).unwrap().status, STATUS_ERROR);
    }
}
