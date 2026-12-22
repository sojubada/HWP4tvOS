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

/// 여러 문단을 한 번에 지울 때 예고한 개체만 없어지는가, 되돌리면 그대로인가.
/// (지운 범위 수, 개체가 든 범위 수, 거부된 수, 어긋난 수)
fn range_check(d: &Doc, name: &str) -> (u32, u32, u32, u32) {
    let (mut done, mut with_objects, mut refused, mut wrong) = (0, 0, 0, 0);
    let stats = |d: &Doc| d.req(json!({"op":"hwp4DocStats"})).unwrap()["stats"].clone();
    let count = d.req(json!({"op":"hwp4ParagraphText","position":{"section":0,"paragraph":0,"scalarOffset":0,"cellPath":[]}}))
        .ok().and_then(|v| v["info"]["paragraphCount"].as_u64()).unwrap_or(0);
    let (mut rich, mut plain, mut tried) = (0, 0, 0);
    for p in 0..count.saturating_sub(2).min(300) {
        if (rich >= 4 && plain >= 1) || tried >= 14 { break }
        // 앞 문단 끝(글이 있으면 두 글자 앞)부터 두 문단 뒤 첫머리까지, 그리고 한 문단 통째로를 번갈아 본다.
        let at = |q: u64, off: u64| json!({"section":0,"paragraph":q,"scalarOffset":off,"cellPath":[]});
        let len = |q: u64| d.req(json!({"op":"hwp4ParagraphText","position":at(q, 0)})).ok()
            .and_then(|v| v["info"]["text"].as_str().map(|s| s.chars().count() as u64)).unwrap_or(0);
        let (a, f) = if p % 2 == 0 { (at(p, len(p).saturating_sub(2)), at(p + 2, 0)) } else { (at(p, 0), at(p, len(p))) };
        let o = match d.req(json!({"op":"hwp4RangeObjects","anchor":a,"focus":f,"textLength":0})) {
            Ok(v) => v["objects"].clone(),
            Err(e) => { println!("FAIL-OBJECTS {name} p={p}: {e}"); wrong += 1; continue }
        };
        let n = |k: &str| o[k].as_u64().unwrap();
        let total = n("tables") + n("pictures") + n("shapes") + n("fields") + n("others");
        if a == f || (total == 0 && plain >= 1) || (total > 0 && rich >= 4) { continue }
        tried += 1;
        let (before, text) = (stats(d), d.text());
        if d.edit(json!({"op":"setSelection","selection":{"anchor":a,"focus":f}})).is_err()
            || d.edit(json!({"op":"replaceSelection","text":""})).is_err() {
            refused += 1;
            if stats(d) != before || d.text() != text { wrong += 1; println!("DIFF-REFUSED {name} p={p}") }
            continue
        }
        done += 1;
        if total > 0 { rich += 1; with_objects += 1 } else { plain += 1 }
        let after = stats(d);
        let gone = |k: &str| before[k].as_i64().unwrap() - after[k].as_i64().unwrap();
        if gone("tables") != n("tables") as i64 || gone("pictures") != n("pictures") as i64 || gone("controls") != total as i64 {
            wrong += 1;
            println!("DIFF-RANGE {name} p={p} predicted={o} gone tables={} pictures={} controls={}", gone("tables"), gone("pictures"), gone("controls"));
        }
        let _ = d.edit(json!({"op":"undo"}));
        if stats(d) != before || d.text() != text { wrong += 1; println!("DIFF-RANGE-UNDO {name} p={p}") }
    }
    (done, with_objects, refused, wrong)
}

/// 블록 위에 탭을 넣으면 되돌리기 한 번에 원래 글로 돌아오는가. 줄 처음·끝이 문단 안인가.
fn tab_and_line_check(d: &Doc, name: &str, stops: &[Value]) -> Option<bool> {
    for p in stops.iter().filter(|p| !is_cell(p)).take(60) {
        let info = d.req(json!({"op":"hwp4ParagraphText","position":p})).ok()?;
        let length = info["info"]["text"].as_str()?.chars().count() as u64;
        if length < 3 { continue }
        let line = d.req(json!({"op":"hwp4LineEdge","position":p})).ok()?["line"].clone();
        let (from, to) = (line["start"].as_u64()?, line["end"].as_u64()?);
        let text = d.text();
        let mut a = p.clone(); a["scalarOffset"] = json!(0);
        let mut f = p.clone(); f["scalarOffset"] = json!(2);
        if d.edit(json!({"op":"setSelection","selection":{"anchor":a,"focus":f}})).is_err()
            || d.edit(json!({"op":"replaceSelection","text":""})).is_err() { continue }
        let put = d.edit(json!({"op":"hwp4BodyInsert","position":a,"text":"\t","merge":true}));
        let _ = d.edit(json!({"op":"undo"}));
        let ok = put.is_ok() && d.text() == text && from <= to && to <= length;
        if !ok { println!("DIFF-TAB {name} put={put:?} line={line} length={length}") }
        return Some(ok)
    }
    None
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
    let (mut ranges, mut rich, mut refused, mut wrong, mut tabs, mut tab_ok) = (0, 0, 0, 0, 0, 0);
    let started = std::time::Instant::now();
    for path in &picked {
        if started.elapsed().as_secs() > 2700 { println!("시간 상한 — 여기까지"); break; }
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
        if begun {
            if let Some(ok) = tab_and_line_check(&d, &name, &stops) { tabs += 1; if ok { tab_ok += 1 } }
            let r = range_check(&d, &name);
            ranges += r.0; rich += r.1; refused += r.2; wrong += r.3;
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
    println!("SUMMARY-RANGE deleted={ranges} withObjects={rich} refused={refused} wrong={wrong} tabs={tab_ok}/{tabs}");
    assert!(opened >= 50);
    assert!(wrong == 0, "range delete");
    assert!(tab_ok == tabs, "tab undo");
    assert!(edited * 100 >= eligible * 95, "edit rate");
    assert!(saved * 100 >= edited * 90, "save rate");
    assert!(undone * 100 >= edited * 95, "undo rate");
}
