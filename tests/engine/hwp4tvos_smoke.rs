//! 엔진 실증 시험 — 앱이 보내는 것과 같은 JSON 요청으로 문서를 열고, 고치고, 저장하고, 다시 연다.
//! CI(ubuntu)에서만 돈다: 이 파일을 bindings/Native/src 에 복사하고 lib.rs 에 `#[cfg(test)] mod` 로 건다.
use crate::session::*;
use serde_json::{json, Value};
use std::path::{Path, PathBuf};

fn take(ptr: *mut std::os::raw::c_char) -> Value {
    let text = unsafe { std::ffi::CStr::from_ptr(ptr) }.to_string_lossy().into_owned();
    unsafe { crate::rhwp_string_free(ptr) };
    serde_json::from_str(&text).unwrap()
}

fn find<'a>(v: &'a Value, key: &str) -> Option<&'a Value> {
    match v {
        Value::Object(m) => m.get(key).or_else(|| m.values().find_map(|x| find(x, key))),
        _ => None,
    }
}

struct Doc(u64);
impl Drop for Doc {
    fn drop(&mut self) { take(rhwp_session_close(self.0)); }
}
impl Doc {
    fn open(bytes: &[u8]) -> Result<Doc, String> {
        let v = take(unsafe { rhwp_session_open(bytes.as_ptr(), bytes.len(), std::ptr::null(), 0) });
        if v["ok"] != true { return Err(v.to_string()); }
        Ok(Doc(find(&v, "handle").and_then(Value::as_u64).ok_or_else(|| format!("no handle {v}"))?))
    }
    fn req(&self, r: Value) -> Result<Value, String> {
        let s = r.to_string();
        let v = take(unsafe { rhwp_session_request(self.0, s.as_ptr(), s.len()) });
        if v["ok"] == true { Ok(v) } else {
            Err(format!("{} -> {}", r["op"], v.to_string().chars().take(220).collect::<String>()))
        }
    }
    fn rev(&self) -> u64 { find(&self.req(json!({"op":"info"})).unwrap(), "revision").and_then(Value::as_u64).unwrap() }
    fn pages(&self) -> u64 { find(&self.req(json!({"op":"info"})).unwrap(), "pageCount").and_then(Value::as_u64).unwrap() }
    fn edit(&self, mut r: Value) -> Result<Value, String> { r["expectedRevision"] = json!(self.rev()); self.req(r) }
    fn text(&self) -> String { self.req(json!({"op":"hwp4PlainText"})).unwrap()["text"].as_str().unwrap().to_string() }
    fn buffer(&self, v: &Value) -> Vec<u8> {
        let id = find(v, "buffer").and_then(Value::as_u64).unwrap();
        let len = find(v, "byteLength").and_then(Value::as_u64).unwrap() as usize;
        let mut out = vec![0u8; len];
        take(unsafe { rhwp_session_buffer_copy(id, out.as_mut_ptr(), len) });
        take(rhwp_session_buffer_release(id));
        out
    }
}
fn caret(p: &Value) -> Value { json!({"anchor": p, "focus": p}) }
fn is_cell(p: &Value) -> bool { !p["cellPath"].as_array().unwrap().is_empty() }

/// 앱과 같은 순서로 한 자리에서 고친다. 본문은 조합→굳히기→넣기→지우기→문단 나누기, 칸은 칸 편집.
fn edit_at(d: &Doc, begun: &mut bool, at: &Value) -> Result<(), String> {
    if is_cell(at) {
        if !*begun {
            let c = d.req(json!({"op":"hwp4BodyCandidates"}))?;
            let list = find(&c, "candidates").and_then(Value::as_array).cloned().unwrap_or_default();
            let mut last = "no body candidate".to_string();
            for x in list {
                let p = json!({"section":x["section"],"paragraph":x["paragraph"],"scalarOffset":0,"cellPath":[]});
                match d.edit(json!({"op":"beginEdit","selection":caret(&p)})) {
                    Ok(_) => { *begun = true; break }
                    Err(e) => last = e,
                }
            }
            if !*begun { return Err(last); }
        }
        let r = d.edit(json!({"op":"hwp4CellEdit","position":at,"kind":"insert","text":"한글AB","count":0,"merge":false}))?;
        d.req(json!({"op":"caret","position":r["position"]}))?;
        return Ok(());
    }
    if *begun { d.edit(json!({"op":"setSelection","selection":caret(at)}))?; }
    else { d.edit(json!({"op":"beginEdit","selection":caret(at)}))?; *begun = true; }
    let b = d.edit(json!({"op":"beginComposition"}))?;
    let id = find(&b, "compositionId").and_then(Value::as_u64).ok_or("no composition")?;
    for t in ["ㅎ", "하", "한"] {
        if let Err(e) = d.edit(json!({"op":"updateComposition","compositionId":id,"text":t})) {
            let _ = d.edit(json!({"op":"cancelComposition","compositionId":id}));
            return Err(e);
        }
    }
    d.edit(json!({"op":"commitComposition","compositionId":id}))?;
    d.edit(json!({"op":"replaceSelection","text":"글ABC"}))?;
    d.edit(json!({"op":"executeCommand","command":{"command":"deleteBackward"}}))?;
    d.edit(json!({"op":"executeCommand","command":{"command":"splitParagraph"}}))?;
    d.edit(json!({"op":"executeCommand","command":{"command":"deleteBackward"}}))?;
    Ok(())
}

fn collect(root: &Path, out: &mut Vec<PathBuf>) {
    let Ok(dir) = std::fs::read_dir(root) else { return };
    for e in dir.flatten() {
        let p = e.path();
        if p.is_dir() { collect(&p, out) }
        else if matches!(p.extension().and_then(|x| x.to_str()), Some("hwp" | "hwpx")) { out.push(p) }
    }
}

#[test]
fn open_edit_save_reopen() {
    // 앱과 같은 4MB 스택 하나짜리 스레드에서 돈다.
    std::thread::Builder::new().stack_size(4 << 20).spawn(run).unwrap().join().unwrap();
}

fn run() {
    let samples = PathBuf::from(std::env::var("HWP4_SAMPLES").unwrap());
    let out = PathBuf::from(std::env::var("HWP4_OUT").unwrap());
    let fonts: Vec<String> = std::fs::read_dir(std::env::var("HWP4_FONTS").unwrap()).unwrap().flatten()
        .map(|e| e.path().to_string_lossy().into_owned())
        .filter(|p| p.ends_with(".ttf") || p.ends_with(".otf")).collect();
    assert!(!fonts.is_empty(), "no fonts");
    let mut files = Vec::new();
    collect(&samples, &mut files);
    files.sort();
    let picked: Vec<_> = files.iter().enumerate()
        .filter(|(i, p)| i % 9 == 0 || p.to_string_lossy().contains("/basic/")).map(|(_, p)| p.clone()).collect();
    let (mut opened, mut rendered, mut edited, mut saved, mut undone) = (0, 0, 0, 0, 0);
    let (mut eligible, mut control_ok, mut control_all, mut stops_all, mut paras_all) = (0, 0, 0, 0u64, 0u64);
    let started = std::time::Instant::now();
    for path in &picked {
        if started.elapsed().as_secs() > 1500 { println!("시간 상한 — 여기까지"); break; }
        let name = path.strip_prefix(&samples).unwrap().display().to_string();
        let bytes = std::fs::read(path).unwrap();
        let d = match Doc::open(&bytes) {
            Ok(d) => d,
            Err(e) => { println!("SKIP-OPEN {name}: {}", e.chars().take(160).collect::<String>()); continue }
        };
        opened += 1;
        match d.req(json!({"op":"renderPagePdf","page":0,"scale":1.0,"fontPaths":fonts})) {
            Ok(v) => {
                rendered += 1;
                let pdf = d.buffer(&v);
                if rendered <= 24 { std::fs::write(out.join(format!("{rendered:02}.pdf")), &pdf).unwrap(); println!("PDF {rendered:02} {name} {}B", pdf.len()); }
            }
            Err(e) => println!("FAIL-RENDER {name}: {e}"),
        }
        let before = d.text();
        let stats = d.req(json!({"op":"hwp4DocStats"})).unwrap()["stats"].clone();
        // 키보드 이동: 문서 처음에서 끝까지 걸리지 않고 내려가는가.
        let mut stops = Vec::new();
        let mut at = d.req(json!({"op":"hwp4DocEdge","end":false})).unwrap()["place"]["position"].clone();
        while !at.is_null() && stops.len() < 4000 {
            stops.push(at.clone());
            at = d.req(json!({"op":"hwp4Navigate","position":at,"forward":true})).unwrap()["place"]["position"].clone();
        }
        stops_all += stops.len() as u64;
        paras_all += stats["paragraphs"].as_u64().unwrap();
        for page in 0..d.pages().min(3) {
            if d.req(json!({"op":"hwp4PageStart","page":page})).unwrap()["place"]["position"].is_null() {
                println!("NO-PAGE-START {name} p={page}");
            }
        }
        let place = d.req(json!({"op":"hwp4PageStart","page":0})).unwrap()["place"]["position"].clone();
        let place = if place.is_null() { stops.first().cloned().unwrap_or(Value::Null) } else { place };
        if place.is_null() { println!("NO-CARET {name}"); continue; }
        eligible += 1;
        let mut begun = false;
        if let Err(e) = edit_at(&d, &mut begun, &place) { println!("FAIL-EDIT {name}: {e}"); continue; }
        edited += 1;
        let after = d.text();
        if !after.contains("한글AB") { println!("FAIL-TEXT {name}"); }
        // 되돌리기로 처음 글까지.
        for _ in 0..12 { if d.text() == before { break } let _ = d.edit(json!({"op":"undo"})); }
        if d.text() == before { undone += 1 } else { println!("FAIL-UNDO {name}") }
        for _ in 0..12 { if d.edit(json!({"op":"redo"})).is_err() { break } }
        // 자리 몇 곳을 더 고쳐 본다(조판 부호 문단·칸 포함).
        for p in stops.iter().skip(1).step_by((stops.len() / 12).max(1)).take(12) {
            control_all += 1;
            match edit_at(&d, &mut begun, p) {
                Ok(()) => control_ok += 1,
                Err(e) => println!("FAIL-SPOT {name} {}: {e}", p),
            }
        }
        let (pages, text) = (d.pages(), d.text());
        let stats = d.req(json!({"op":"hwp4DocStats"})).unwrap()["stats"].clone();
        let prepared = match d.req(json!({"op":"prepareSave","format":"hwpx"})) {
            Ok(v) => v,
            Err(e) => { println!("FAIL-SAVE {name}: {e}"); continue }
        };
        let data = d.buffer(&prepared);
        drop(d);
        match Doc::open(&data) {
            Ok(r) => {
                let s2 = r.req(json!({"op":"hwp4DocStats"})).unwrap()["stats"].clone();
                let same = r.text().split_whitespace().collect::<String>() == text.split_whitespace().collect::<String>();
                if same && s2["tables"] == stats["tables"] && s2["pictures"] == stats["pictures"] { saved += 1 }
                else { println!("DIFF-SAVE {name} text={same} {stats} -> {s2}") }
                if r.pages() != pages { println!("DIFF-PAGES {name} {pages} -> {}", r.pages()) }
            }
            Err(e) => println!("FAIL-REOPEN {name}: {e}"),
        }
    }
    println!("SUMMARY picked={} opened={opened} rendered={rendered} eligible={eligible} edited={edited} undone={undone} saved={saved} spots={control_ok}/{control_all} stops={stops_all}/{paras_all} sec={}",
             picked.len(), started.elapsed().as_secs());
    assert!(opened >= 50);
    assert!(edited * 100 >= eligible * 95, "edit rate");
    assert!(saved * 100 >= edited * 90, "save rate");
    assert!(undone * 100 >= edited * 95, "undo rate");
}
