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

/// 5~7단계 창구(hwp4Op·hwp4Query)를 하나씩 불러 되는지, 되돌려지는지, 저장해도 남는지, 얼마나 걸리는지 본다.
#[test]
fn stage5to7_ops() {
    std::thread::Builder::new().stack_size(4 << 20).spawn(run_ops).unwrap().join().unwrap();
}

struct Bench { doc: Doc, failed: Vec<String>, slow: Vec<(u128, String)> }

impl Bench {
    /// 편집 하나 — 걸린 시간을 재고 실패를 모은다. 이름 뒤 '!' 는 거부돼야 맞는 일.
    fn op(&mut self, name: &str, at: Value, to: Value, args: Value) -> Value {
        let (name, refuse) = name.strip_suffix('!').map_or((name, false), |n| (n, true));
        let t = std::time::Instant::now();
        let r = self.doc.edit(json!({"op":"hwp4Op","name":name,"position":at,"end":to,"args":args.to_string()}));
        let ms = t.elapsed().as_millis();
        self.slow.push((ms, name.to_string()));
        match r {
            Ok(v) => {
                println!("OP {name} {ms}ms pages={}", self.doc.pages());
                if refuse { self.failed.push(format!("{name}: should refuse {args}")); }
                let mut out: Value = serde_json::from_str(v["result"].as_str().unwrap()).unwrap();
                if !out.is_object() { out = json!({}); }
                out["caret"] = v["position"].clone();
                out
            }
            Err(e) => {
                println!("{} {name} {ms}ms {args}: {}", if refuse { "REFUSED" } else { "FAIL-OP" }, e.chars().take(200).collect::<String>());
                if !refuse { self.failed.push(format!("{name}: {e}")); }
                json!({})
            }
        }
    }
    fn ask(&mut self, name: &str, at: Value, args: Value) -> Value {
        let t = std::time::Instant::now();
        let r = self.doc.req(json!({"op":"hwp4Query","name":name,"position":at,"end":null,"args":args.to_string()}));
        self.slow.push((t.elapsed().as_millis(), format!("?{name}")));
        match r {
            Ok(v) => serde_json::from_str(v["result"].as_str().unwrap()).unwrap(),
            Err(e) => { println!("FAIL-QUERY {name}: {e}"); self.failed.push(format!("?{name}: {e}")); Value::Null }
        }
    }
    fn check(&mut self, what: &str, ok: bool, seen: impl std::fmt::Display) {
        if !ok { println!("WRONG {what}: {seen}"); self.failed.push(format!("{what}: {seen}")); }
    }
}

fn body(p: u32, o: u32) -> Value { json!({"section":0,"paragraph":p,"scalarOffset":o,"cellPath":[]}) }
fn cell(p: u32, c: u32, i: u32, o: u32) -> Value { json!({"section":0,"paragraph":p,"scalarOffset":o,"cellPath":[{"control":c,"cell":i,"paragraph":0}]}) }

/// 1x1 이 아닌 작은 그림(24비트 BMP 40x20).
fn bmp() -> Vec<u8> {
    let (w, h) = (40u32, 20u32);
    let mut b = Vec::new();
    b.extend(b"BM"); b.extend((54 + w * h * 3).to_le_bytes()); b.extend([0; 4]); b.extend(54u32.to_le_bytes());
    b.extend(40u32.to_le_bytes()); b.extend(w.to_le_bytes()); b.extend(h.to_le_bytes()); b.extend(1u16.to_le_bytes()); b.extend(24u16.to_le_bytes());
    b.extend([0; 24]);
    for i in 0..w * h { b.extend([(i % 255) as u8, 80, 200]); }
    b
}

fn run_ops() {
    let out = PathBuf::from(std::env::var("HWP4_OUT").unwrap());
    let samples = PathBuf::from(std::env::var("HWP4_SAMPLES").unwrap());
    let fonts: Vec<String> = std::fs::read_dir(std::env::var("HWP4_FONTS").unwrap()).unwrap().flatten()
        .map(|e| e.path().to_string_lossy().into_owned()).filter(|p| p.ends_with(".ttf") || p.ends_with(".otf")).collect();
    let file = |n: &str| out.join(n).to_string_lossy().into_owned();
    let image = file("t.bmp");
    std::fs::write(&image, bmp()).unwrap();
    // 새 문서 만들기 조회로 시험 문서를 만든다. 아무 문서나 하나 열어야 부를 수 있다.
    let mut all = Vec::new();
    collect(&samples, &mut all);
    all.sort();
    let any = all.iter().find_map(|p| Doc::open(&std::fs::read(p).unwrap()).ok()).unwrap();
    let mut b = Bench { doc: any, failed: Vec::new(), slow: Vec::new() };
    let lines = "첫 문단 Hello World 입니다\n둘째 문단 회의록 2026\n셋째 문단\n이름,나이,도시\n홍길동,30,서울\n김철수,25,부산\n여섯째 문단\n일곱째 문단\n여덟째 문단";
    b.ask("blank", Value::Null, json!({"file": file("blank.hwpx"), "format":"hwpx", "text": lines}));
    b.doc = Doc::open(&std::fs::read(file("blank.hwpx")).unwrap()).unwrap();
    b.doc.edit(json!({"op":"beginEdit","selection": caret(&body(0, 0))})).unwrap();
    let start = b.doc.text();
    let z = Value::Null;

    // 쪽
    b.op("pageDef", body(0,0), z.clone(), json!({"props":{"width":84188,"height":59528,"marginLeft":5000,"binding":1}}));
    b.op("pageDef", body(0,0), z.clone(), json!({"all":true,"props":{"width":59528,"height":84188,"marginLeft":8504,"binding":0}}));
    b.op("sectionDef", body(0,0), z.clone(), json!({"props":{"hideEmptyLine":true}}));
    b.op("columns", body(0,0), z.clone(), json!({"count":2,"spacing":2268,"line":{"type":1,"width":1,"color":"#FF0000"}}));
    b.op("columns", body(0,0), z.clone(), json!({"count":2,"spacing":2268,"widths":[1,2]}));
    b.op("columns", body(0,0), z.clone(), json!({"count":1}));
    b.op("hfText", body(0,0), z.clone(), json!({"header":true,"apply":0,"text":"시험 {쪽}/{총쪽}\n둘째 줄","para":{"alignment":"right"}}));
    let v = b.ask("headerText", body(0,0), json!({"header":true,"apply":0}));
    b.check("머리말 글", v["text"].as_str().is_some_and(|t| t.starts_with("시험 {쪽}/{총쪽}") && t.contains("둘째 줄")), &v);
    b.op("hfPara", body(0,0), z.clone(), json!({"header":true,"apply":0,"props":{"borderBottom":{"type":1,"width":1,"color":"#000000"}}}));
    b.op("hfText", body(0,0), z.clone(), json!({"header":false,"apply":2,"text":"홀수 꼬리"}));
    b.op("hfDelete", body(0,0), z.clone(), json!({"header":false,"apply":2}));
    b.op("hfTemplate", body(0,0), z.clone(), json!({"header":false,"apply":0,"template":3}));
    b.op("pageNumber", body(0,0), z.clone(), json!({"position":5,"format":0,"dash":true}));
    b.op("newNumber", body(1,0), z.clone(), json!({"start":7}));
    b.op("pageHide", body(0,0), z.clone(), json!({"number":true}));
    b.op("pageBorder", body(0,0), z.clone(), json!({"props":{"borderLeft":{"type":1,"width":3,"color":"#0000FF"},"borderRight":{"type":1,"width":3,"color":"#0000FF"},"borderTop":{"type":1,"width":3,"color":"#0000FF"},"borderBottom":{"type":1,"width":3,"color":"#0000FF"},"spacingLeft":1417}}));
    b.op("pageBorder", body(0,0), z.clone(), json!({"file":image,"alpha":60}));
    b.op("pageBorder", body(0,0), z.clone(), json!({"gradient":{"type":1,"angle":90,"colors":["#FFFFFF","#CCE0FF"]}}));
    let m = b.op("masterCreate", body(0,0), z.clone(), json!({"options":{"applyTo":0},"text":"바탕쪽 글"}));
    b.op("masterText", body(0,0), z.clone(), json!({"apply":m["applyTo"].as_u64().unwrap_or(16),"text":"고친 바탕쪽"}));
    let v = b.ask("page", body(0,0), json!({}));
    b.check("쪽 조회", v["page"]["width"] == json!(59528) && v["columns"]["count"] == json!(1), &v);
    b.op("masterDelete", body(0,0), z.clone(), json!({"apply":m["applyTo"].as_u64().unwrap_or(16)}));
    let n = b.op("note", body(1,2), z.clone(), json!({"text":"각주 내용"}));
    b.op("note", body(1,4), z.clone(), json!({"end":true,"text":"미주 내용"}));
    let v = b.ask("notes", z.clone(), json!({}));
    b.check("각주 목록", v.as_array().map_or(0, Vec::len) == 2 && v.to_string().contains("각주 내용"), &v);
    b.op("noteText", z.clone(), z.clone(), json!({"obj":{"s":0,"p":n["paraIdx"],"c":n["controlIdx"]},"text":"고친 각주"}));
    b.op("noteShape", body(0,0), z.clone(), json!({"props":{"numbering":"restartPage","separatorLength":5000}}));
    b.op("noteShape", body(0,0), z.clone(), json!({"end":true,"props":{"startNumber":1}}));
    b.op("noteDelete", z.clone(), z.clone(), json!({"obj":{"s":0,"p":n["paraIdx"],"c":n["controlIdx"]}}));

    // 글자·문단·스타일
    b.op("langChar", body(0,0), body(0,16), json!({"key":"ratios","langs":[0],"value":80}));
    b.op("langChar", body(0,0), body(0,16), json!({"key":"spacings","langs":[1],"value":-10}));
    b.op("langChar", body(0,0), body(0,16), json!({"key":"fontIds","langs":[1],"name":"Arial"}));
    b.op("recase", body(0,0), body(0,16), json!({"mode":"upper"}));
    let t = b.doc.text();
    b.check("대문자", t.contains("HELLO WORLD"), t.chars().take(80).collect::<String>());
    b.op("clearFormat", body(0,0), body(0,16), json!({}));
    b.op("replace", body(1,0), z.clone(), json!({"length":2,"text":"제2"}));
    b.op("formatReplace", z.clone(), z.clone(), json!({"find":{"bold":false},"set":{"italic":true}}));
    let v = b.ask("formatRuns", z.clone(), json!({"find":{"italic":true}}));
    b.check("서식 찾기", v.as_array().map_or(0, Vec::len) > 3, &v);
    b.op("numbering", body(2,0), z.clone(), json!({"mode":2,"start":5}));
    b.op("bulletPicture", body(2,0), z.clone(), json!({"file":image}));
    let s = b.op("styleCreate", body(2,1), z.clone(), json!({"name":"시험스타일","type":0}));
    b.op("styleCreate!", body(2,1), z.clone(), json!({"name":"시험스타일"}));
    b.op("styleApply", body(6,0), z.clone(), json!({"id":s["id"]}));
    let u = b.op("styleUpdate", body(6,0), z.clone(), json!({"id":s["id"],"name":"고친스타일","next":0,"char":{"bold":true},"para":{"alignment":"center"}}));
    b.check("스타일 전파", u["count"].as_u64().unwrap_or(0) >= 1, &u);
    let v = b.ask("styles", body(6,0), json!({}));
    b.check("스타일 목록", v["current"] == s["id"] && v.to_string().contains("고친스타일"), &v["current"]);
    b.ask("styleDetail", z.clone(), json!({"id":s["id"]}));
    b.op("styleDelete", z.clone(), z.clone(), json!({"id":s["id"]}));
    b.op("styleDelete!", z.clone(), z.clone(), json!({"id":0}));

    // 입력·검토
    b.op("bookmark", body(1,1), z.clone(), json!({"name":"표시1"}));
    b.op("bookmark!", body(1,1), z.clone(), json!({"name":"표시1"}));
    let v = b.ask("bookmarks", z.clone(), json!({}));
    let bm = v[0].clone();
    b.op("bookmarkRename", z.clone(), z.clone(), json!({"obj":{"s":bm["sec"],"p":bm["para"],"c":bm["ctrlIdx"]},"name":"표시2"}));
    b.op("link", body(6,0), body(6,3), json!({"url":"https://example.com"}));
    b.op("link", body(7,0), z.clone(), json!({"url":"https://example.org","text":"누리집"}));
    b.op("link", body(8,0), body(8,2), json!({"bookmark":"표시2"}));
    let v = b.ask("links", z.clone(), json!({}));
    b.check("링크 목록", v.as_array().map_or(0, Vec::len) == 3, &v);
    let l = v[0].clone();
    b.op("link", l["at"].clone(), z.clone(), json!({"id":l["fieldId"],"url":"https://example.net"}));
    b.op("linkDelete", l["at"].clone(), z.clone(), json!({"id":l["fieldId"]}));
    b.op("memo!", body(1,0), body(1,3), json!({"author":"시험","text":"새 번호가 든 문단"}));
    b.op("memo", body(8,3), body(8,5), json!({"author":"시험","text":"메모 내용"}));
    let v = b.ask("memos", z.clone(), json!({}));
    println!("MEMOS {v}");
    let id = v[0]["id"].clone();
    b.op("memoReply", z.clone(), z.clone(), json!({"id":id,"author":"답","text":"답글"}));
    b.op("memoText", z.clone(), z.clone(), json!({"id":id,"text":"고친 메모"}));
    b.op("memoShape", z.clone(), z.clone(), json!({"props":{"fillColor":"#FFFFCC"}}));
    b.op("memoDelete", z.clone(), z.clone(), json!({"id":id}));
    b.op("ruby", body(2,0), z.clone(), json!({"props":{"mainText":"漢字","rubyText":"한자","below":false,"styleId":null}}));
    b.op("overlap", body(2,0), z.clone(), json!({"props":{"text":"12","shape":1,"innerSize":-3,"overlap":true}}));
    b.op("autoNumber", body(2,0), z.clone(), json!({"kind":"picture"}));
    b.op("form", body(7,0), z.clone(), json!({"kind":"check","name":"c1","caption":"동의"}));
    let e = b.op("form", body(7,0), z.clone(), json!({"kind":"edit","name":"e1","text":"입력"}));
    b.op("formSet", z.clone(), z.clone(), json!({"obj":{"s":0,"p":7,"c":e["controlIdx"]},"value":{"text":"바뀜"}}));

    // 표
    b.op("textToTable", body(3,0), body(5,8), json!({"separator":"comma"}));
    let objects = b.ask("objects", z.clone(), json!({}));
    let table = objects.as_array().unwrap().iter().find(|o| o["kind"] == "table").cloned().unwrap_or(Value::Null);
    println!("TABLE {table}");
    let (tp, tc) = (table["p"].as_u64().unwrap_or(3) as u32, table["c"].as_u64().unwrap_or(0) as u32);
    let at = |i: u32| cell(tp, tc, i, 0);
    b.check("글 → 표", table["label"] == json!("3줄 3칸"), &table);
    let v = b.doc.req(json!({"op":"hwp4Query","name":"cellsCopy","position":at(0),"end":at(4),"args":"{}"})).unwrap();
    println!("CELLS {}", v["result"]);
    let v = b.op("cellsPaste", at(4), z.clone(), json!({}));
    b.check("칸 붙이기", v["count"] == json!(4), &v);
    b.doc.edit(json!({"op":"undo"})).unwrap();
    b.op("cellsPaste", at(4), z.clone(), json!({"plain":true}));
    b.doc.edit(json!({"op":"undo"})).unwrap();
    b.op("charFormat", body(0,0), body(0,12), json!({"props":{"underline":true},"skipSpaces":true}));
    b.op("paraFormat", at(0), at(4), json!({"props":{"alignment":"center"}}));
    b.op("charFormat", at(0), at(4), json!({"props":{"bold":true}}));
    b.op("charFormat!", at(0), z.clone(), json!({"props":{"bold":true}}));
    b.op("cellBorder", at(0), at(4), json!({"which":"outer","type":1,"width":6,"color":"#FF0000"}));
    b.op("cellBorder", at(0), at(8), json!({"which":"inner","type":0,"width":0}));
    b.op("cellFill", at(0), at(2), json!({"color":"#DDEEFF"}));
    b.op("cellFill", at(3), z.clone(), json!({"gradient":{"type":2,"colors":["#FFFFFF","#FF8800"]}}));
    b.op("cellFill", at(4), z.clone(), json!({"file":image,"mode":"fit"}));
    b.op("cellFill", at(4), z.clone(), json!({"clearFill":true}));
    b.op("cellDiagonal", at(5), z.clone(), json!({"props":{"diagonalLine":1,"diagonalSlash":2,"diagonalWidth":1,"diagonalColor":"#000000"}}));
    b.op("cellProps", at(0), at(2), json!({"props":{"verticalAlign":1,"isHeader":true}}));
    b.op("cellProps", at(4), z.clone(), json!({"props":{"textDirection":1,"cellProtect":true}}));
    b.op("cellProps", at(4), z.clone(), json!({"props":{"textDirection":0,"cellProtect":false}}));
    b.op("cellResize", at(0), at(1), json!({"dw":1000}));
    b.op("cellResize", at(0), z.clone(), json!({"dh":600}));
    b.op("cellEqualize", at(0), at(8), json!({}));
    b.op("tableProps", at(0), z.clone(), json!({"props":{"repeatHeader":true,"pageBreak":1,"cellSpacing":100}}));
    b.op("tableFit", at(0), z.clone(), json!({}));
    b.op("tableSort", at(4), z.clone(), json!({"header":true}));
    let t = b.doc.text();
    b.check("정렬", t.find("김철수").unwrap_or(9999) < t.find("홍길동").unwrap_or(0), "김철수(25)가 먼저");
    b.op("tableMove", at(3), z.clone(), json!({"axis":"row","delta":1}));
    b.op("tableMove", at(0), z.clone(), json!({"axis":"col","delta":1}));
    b.op("tableMove", at(1), z.clone(), json!({"axis":"col","delta":-1}));
    b.op("tableMove!", at(0), z.clone(), json!({"axis":"row","delta":-1}));
    let v = b.op("blockCalc", at(4), at(7), json!({"kind":"sum"}));
    b.check("블록 합", v["value"] == json!("55"), &v);
    b.op("numberFormat", at(4), at(7), json!({"format":"decimals","places":1}));
    b.op("formula", at(8), z.clone(), json!({"formula":"=SUM(B2:B3)"}));
    b.op("tableStyle", at(0), z.clone(), json!({"head":"#1F4E79","headText":"#FFFFFF","band":"#EEF3FA","line":"#7F7F7F"}));
    b.op("cellSplit", at(8), z.clone(), json!({"rows":2,"cols":2}));
    b.op("nestedTable", at(0), z.clone(), json!({"rows":2,"cols":2}));
    b.op("tableSplit", at(4), z.clone(), json!({}));
    let v = b.ask("objects", z.clone(), json!({}));
    b.check("표 나누기", v.as_array().unwrap().iter().filter(|o| o["kind"] == "table" && o["path"] == json!([])).count() == 2, &v);
    b.op("tableJoin", at(0), z.clone(), json!({}));
    b.ask("table", at(0), json!({}));
    b.op("objCaption", z.clone(), z.clone(), json!({"obj":{"s":0,"p":tp,"c":tc},"side":"top","text":"인원 표"}));

    // 글자처럼 놓인 개체·각주가 든 문단과 글상자 안에서도 캐럿을 두고 이어서 쓸 수 있어야 한다.
    let trace = |b: &mut Bench, what: &str, p: Value, n: u32| {
        let mut xs = Vec::new();
        for i in 0..=n {
            let mut q = p.clone();
            q["scalarOffset"] = json!(i);
            match b.doc.req(json!({"op":"caret","position":q})) {
                Ok(v) => {
                    let (pg, x, y, h) = (find(&v, "page").cloned().unwrap_or(json!(0)), find(&v, "x").and_then(Value::as_f64).unwrap_or(-1.0),
                        find(&v, "y").and_then(Value::as_f64).unwrap_or(-1.0), find(&v, "height").and_then(Value::as_f64).unwrap_or(0.0));
                    let hit = b.doc.req(json!({"op":"hitTest","page":pg,"x":x + 0.6,"y":y + h / 2.0}));
                    let back = hit.as_ref().ok().and_then(|v| find(v, "scalarOffset").and_then(Value::as_i64)).unwrap_or(-1);
                    xs.push((i, x, y, back));
                }
                Err(e) => b.check(what, false, format!("offset {i}: {e}")),
            }
        }
        println!("TRACE {what} {xs:?}");
    };
    let mut d = Bench { doc: Doc::open(&std::fs::read(file("blank.hwpx")).unwrap()).unwrap(), failed: Vec::new(), slow: Vec::new() };
    d.doc.edit(json!({"op":"beginEdit","selection": caret(&body(0, 0))})).unwrap();
    d.op("note", body(0,3), z.clone(), json!({"text":"각주"}));
    trace(&mut d, "각주 문단", body(0,0), 8);
    d.op("picture", body(1,3), z.clone(), json!({"file":image,"name":"그림","pw":40,"ph":20}));
    println!("INLINE {}", d.ask("objects", z.clone(), json!({})));
    trace(&mut d, "그림 문단", body(1,0), 8);
    let v = d.op("shape", body(2,0), z.clone(), json!({"type":"textbox","width":12000,"height":6000,"x":20000,"y":20000}));
    println!("TEXTBOX {v}");
    let mut inside = body(2, 0);
    inside["cellPath"] = json!([{"control":v["controlIdx"],"cell":0,"paragraph":0}]);
    if let Some(p) = v["paraIdx"].as_u64() { inside["paragraph"] = json!(p); }
    match d.doc.edit(json!({"op":"hwp4CellEdit","position":inside,"kind":"insert","text":"글상자 글","count":0,"merge":false})) {
        Ok(_) => trace(&mut d, "글상자", inside, 5),
        Err(e) => d.check("글상자 입력", false, e),
    }
    match d.doc.edit(json!({"op":"setSelection","selection": caret(&body(0, 6))})).and_then(|_| d.doc.edit(json!({"op":"replaceSelection","text":"XY"}))) {
        Ok(_) => { let t = d.doc.text(); d.check("각주 뒤 입력", t.contains("XY"), t.chars().take(60).collect::<String>()) }
        Err(e) => d.check("각주 뒤 입력", false, e),
    }
    d.op("textToTable", body(3,0), body(5,8), json!({"separator":"comma"}));
    let v = d.ask("objects", z.clone(), json!({}));
    match v.as_array().unwrap().iter().find(|o| o["kind"] == "table") {
        Some(t) => { let at = cell(t["p"].as_u64().unwrap() as u32, t["c"].as_u64().unwrap() as u32, 0, 0); d.op("tableToText", at, z.clone(), json!({"separator":"comma"})); }
        None => d.check("표 찾기", false, &v),
    }
    let t = d.doc.text();
    d.check("표 → 글", t.contains("홍길동,30,서울"), &t);
    // 되돌리기를 끝까지 하면 처음 글과 개체 없음으로 돌아가고, 다시 하기로 도로 온다.
    let made = d.doc.text();
    for _ in 0..40 { d.doc.edit(json!({"op":"undo"})).unwrap(); }
    let (t, n) = (d.doc.text(), d.ask("objects", z.clone(), json!({})));
    d.check("모두 되돌리기", t == start && n == json!([]), format!("{t} {n}"));
    for _ in 0..40 { d.doc.edit(json!({"op":"redo"})).unwrap(); }
    let t = d.doc.text();
    d.check("모두 다시 하기", t == made, &t);
    b.failed.append(&mut d.failed);

    // 어울림 그림이 글자처럼으로 바뀌거나 지워지면 밀려 있던 이웃 문단의 줄이 제자리로 돌아온다.
    let mut w = Bench { doc: Doc::open(&std::fs::read(file("blank.hwpx")).unwrap()).unwrap(), failed: Vec::new(), slow: Vec::new() };
    w.doc.edit(json!({"op":"beginEdit","selection": caret(&body(0, 0))})).unwrap();
    let left = |w: &mut Bench, starts: &str| -> f64 {
        let list = w.ask("paragraphs", Value::Null, json!({}));
        let at = list.as_array().unwrap().iter().find(|p| p["text"].as_str().is_some_and(|t| t.starts_with(starts))).unwrap()["at"].clone();
        find(&w.doc.req(json!({"op":"caret","position":at})).unwrap(), "x").and_then(Value::as_f64).unwrap()
    };
    let home = left(&mut w, "둘째");
    for (how, inline) in [("글자처럼", false), ("지우기", false), ("글 앞으로", false), ("처음부터 글자처럼", true)] {
        let v = w.op("picture", body(0,0), z.clone(), json!({"file":image,"width":9000,"height":6000,"inline":inline}));
        let pic = json!({"s":0,"p":v["paraIdx"],"c":v["controlIdx"]});
        let pushed = left(&mut w, "둘째");
        println!("WRAP {how} home={home} pushed={pushed}");
        if inline { w.check(how, (pushed - home).abs() < 0.5, pushed); break; }
        w.check("그림 옆으로 밀림", pushed > home + 50.0, pushed);
        match how {
            "글자처럼" => { w.op("objProps", z.clone(), z.clone(), json!({"obj":pic,"props":{"treatAsChar":true}})); }
            "글 앞으로" => { w.op("objProps", z.clone(), z.clone(), json!({"obj":pic,"props":{"textWrap":"InFrontOfText"}})); }
            _ => { w.op("objDelete", z.clone(), z.clone(), json!({"obj":pic})); }
        }
        let back = left(&mut w, "둘째");
        w.check(&format!("줄 되돌아옴: {how}"), (back - home).abs() < 0.5, format!("{home} {pushed} {back}"));
        if how != "지우기" { w.op("objDelete", z.clone(), z.clone(), json!({"obj":pic})); }
    }
    b.failed.append(&mut w.failed);

    // 개체
    let last = b.doc.req(json!({"op":"hwp4DocEdge","end":true})).unwrap()["place"]["position"].clone();
    let lp = last["paragraph"].as_u64().unwrap() as u32;
    let v = b.op("picture", body(lp,0), z.clone(), json!({"file":image,"name":"그림"}));
    println!("PICTURE {v}");
    let pic = json!({"s":0,"p":v["paraIdx"],"c":v["controlIdx"]});
    b.op("objProps", z.clone(), z.clone(), json!({"obj":pic,"props":{"brightness":20,"effect":"GrayScale","width":9000,"height":4500,"transparency":30}}));
    b.op("objProps", z.clone(), z.clone(), json!({"obj":pic,"props":{"cropLeft":200,"cropRight":2800}}));
    b.op("objProps", z.clone(), z.clone(), json!({"obj":pic,"props":{"rotationAngle":90,"horzFlip":true}}));
    b.op("objProps", z.clone(), z.clone(), json!({"obj":pic,"props":{"treatAsChar":true}}));
    b.op("objMove!", z.clone(), z.clone(), json!({"obj":pic,"dx":100}));
    b.op("objProps", z.clone(), z.clone(), json!({"obj":pic,"props":{"treatAsChar":false,"textWrap":"Square"}}));
    b.op("objMove", z.clone(), z.clone(), json!({"obj":pic,"dx":300,"dy":500}));
    b.op("objCaption", z.clone(), z.clone(), json!({"obj":pic,"text":"시험 그림"}));
    b.op("objLock", z.clone(), z.clone(), json!({"obj":pic,"on":true}));
    b.op("objLock", z.clone(), z.clone(), json!({"obj":pic,"on":false}));
    b.op("pictureReplace", z.clone(), z.clone(), json!({"obj":pic,"file":image}));
    let v = b.ask("imageData", z.clone(), json!({"obj":pic,"file":file("back.bin")}));
    b.check("그림 꺼내기", v["bytes"].as_u64().unwrap_or(0) > 100, &v);
    let v = b.ask("object", z.clone(), json!({"obj":pic}));
    b.check("개체 속성", v["kind"] == "picture", &v);
    for kind in ["rectangle", "ellipse", "arc", "line", "connector-straight-arrow", "textbox"] {
        b.op("shape", body(0,0), z.clone(), json!({"type":kind,"width":8000,"height":5000,"x":2000,"y":2000}));
    }
    b.op("shape", body(0,0), z.clone(), json!({"type":"textbox","vertical":true,"width":6000,"height":9000}));
    b.op("shape", body(0,0), z.clone(), json!({"type":"polygon","points":[[500,0],[1000,1000],[0,1000]],"width":6000,"height":6000,
        "props":{"fillType":"solid","fillBgColor":"#FFCC00","borderColor":"#333333","borderWidth":57,"shadowType":1,"shadowColor":"#888888","shadowOffsetX":283,"shadowOffsetY":283}}));
    let v = b.ask("objects", z.clone(), json!({}));
    println!("OBJECTS {}", v.as_array().unwrap().iter().map(|o| format!("{}@{}:{}{}", o["kind"], o["p"], o["c"], o["path"])).collect::<Vec<_>>().join(" "));
    let shapes: Vec<Value> = v.as_array().unwrap().iter().filter(|o| o["path"] == json!([]) && ["rectangle","ellipse","polygon","line"].contains(&o["kind"].as_str().unwrap_or("")))
        .map(|o| json!({"s":o["s"],"p":o["p"],"c":o["c"]})).collect();
    b.check("도형 넣기", shapes.len() >= 4, shapes.len());
    if shapes.len() >= 2 {
        let first = shapes[0].clone();
        b.op("objTextBox", z.clone(), z.clone(), json!({"obj":first}));
        b.op("objOrder", z.clone(), z.clone(), json!({"obj":first,"to":"front"}));
        b.op("objProps", z.clone(), z.clone(), json!({"objs":[shapes[0],shapes[1]],"props":{"borderColor":"#0000FF"}}));
        let v = b.ask("object", z.clone(), json!({"obj":shapes[0]}));
        b.check("선 색", v["props"]["borderColor"] == "#0000FF", &v);
        b.op("objFill", z.clone(), z.clone(), json!({"objs":[shapes[0],shapes[1]],"gradient":{"type":1,"angle":45,"colors":["#FF0000","#0000FF"]},"alpha":20}));
        b.op("objGroup", z.clone(), z.clone(), json!({"objs":[shapes[0],shapes[1]]}));
        let v = b.ask("objects", z.clone(), json!({}));
        match v.as_array().unwrap().iter().find(|o| o["kind"] == "group") {
            Some(g) => { let g = json!({"s":g["s"],"p":g["p"],"c":g["c"]}); b.op("objUngroup", z.clone(), z.clone(), json!({"obj":g})); }
            None => b.check("묶기", false, &v),
        }
        let v = b.ask("objects", z.clone(), json!({}));
        let r = v.as_array().unwrap().iter().find(|o| o["kind"] == "ellipse").cloned().unwrap_or(Value::Null);
        b.op("objDuplicate", z.clone(), z.clone(), json!({"obj":r}));
    }
    // 자유 곡선은 곡선으로, 새 도형은 캐럿 문단 자리에, 위로도 옮겨진다.
    b.op("shape", body(lp,0), z.clone(), json!({"type":"curve","points":[[0,0],[300,900],[700,100],[1000,1000]],"width":8000,"height":5000}));
    let v = b.ask("objects", z.clone(), json!({}));
    let curve = v.as_array().unwrap().iter().find(|o| o["kind"] == "curve").cloned().unwrap_or(Value::Null);
    b.check("자유 곡선", !curve.is_null(), &v);
    if !curve.is_null() {
        let curve = json!({"s":curve["s"],"p":curve["p"],"c":curve["c"]});
        let v = b.ask("object", z.clone(), json!({"obj":curve}));
        b.check("새 개체 자리", v["props"]["vertRelTo"] == "Para", &v);
        b.op("objMove", z.clone(), z.clone(), json!({"obj":curve,"dy":-700}));
        let v = b.ask("object", z.clone(), json!({"obj":curve}));
        b.check("위로 옮기기", v["props"]["vertOffset"].as_i64().is_some_and(|n| n as i32 == -700), &v);
        b.op("objDelete", z.clone(), z.clone(), json!({"obj":curve}));
    }
    // 순서 값·번호 머리·벡터 그림 크기·고르지 않고 다는 표 캡션·쪽마다 새 각주 번호.
    let v = b.ask("objects", z.clone(), json!({}));
    b.check("순서 값", v.as_array().unwrap().iter().any(|o| o["zOrder"].as_i64().unwrap_or(0) != 0), &v);
    b.op("paraFormat", body(3,0), z.clone(), json!({"props":{"headType":"Number","paraLevel":0}}));
    let v = b.doc.req(json!({"op":"hwp4ParaPropertiesAt","position":body(3,0)})).unwrap();
    b.check("번호 모양", v["properties"]["numberingId"].as_i64().unwrap_or(0) > 0, &v);
    b.op("numbering", body(3,0), z.clone(), json!({"mode":2,"start":5}));
    std::fs::write(out.join("v.svg"), "<svg xmlns='http://www.w3.org/2000/svg' width='200' height='100'><rect width='200' height='100' fill='#c00000'/></svg>").unwrap();
    let v = b.op("picture", body(3,0), z.clone(), json!({"file":file("v.svg"),"pw":0,"ph":0}));
    let pic = json!({"s":0,"p":v["paraIdx"],"c":v["controlIdx"]});
    let v = b.ask("object", z.clone(), json!({"obj":pic}));
    b.check("벡터 그림 크기", v["props"]["width"].as_i64() == Some(15000), &v);
    b.op("objDelete", z.clone(), z.clone(), json!({"obj":pic}));
    let v = b.op("picture", body(3,0), z.clone(), json!({"file":image,"width":3000,"height":2000,"inline":true}));
    let pic = json!({"s":0,"p":v["paraIdx"],"c":v["controlIdx"]});
    let v = b.ask("object", z.clone(), json!({"obj":pic}));
    b.check("정한 크기 그림", v["props"]["width"].as_i64() == Some(3000) && v["props"]["treatAsChar"] == true, &v);
    b.op("objDelete", z.clone(), z.clone(), json!({"obj":pic}));
    let list = b.ask("paragraphs", z.clone(), json!({}));
    let plain = list.as_array().unwrap().iter().find(|p| p["text"].as_str().is_some_and(|t| t.starts_with("여덟째"))).map_or(body(8,0), |p| p["at"].clone());
    println!("DROPCAP at={plain}");
    b.op("dropCap", plain, z.clone(), json!({"lines":2}));
    let q = b.op("equation", body(lp.saturating_sub(1),0), z.clone(), json!({"script":"a over b","fontSize":1200}));
    println!("EQUATION {q}");
    let eq = json!({"s":0,"p":q["paraIdx"],"c":q["controlIdx"]});
    b.op("objProps", z.clone(), z.clone(), json!({"obj":eq,"props":{"script":"sqrt {x}","color":255}}));
    let v = b.ask("equationPdf", z.clone(), json!({"script":"sum from {i=1} to n i","fontSize":1600,"fonts":fonts,"file":file("eq.pdf")}));
    b.check("수식 미리보기", v["bytes"].as_u64().unwrap_or(0) > 300, &v);
    b.op("objDelete", z.clone(), z.clone(), json!({"obj":eq}));
    b.op("sectionSplit", body(2,0), z.clone(), json!({}));
    b.op("pageDef", json!({"section":1,"paragraph":0,"scalarOffset":0,"cellPath":[]}), z.clone(), json!({"props":{"width":84188,"height":59528}}));
    b.op("sectionMerge", json!({"section":1,"paragraph":0,"scalarOffset":0,"cellPath":[]}), z.clone(), json!({}));
    b.op("columnBreak", body(2,0), z.clone(), json!({}));
    let table_at = { let v = b.ask("objects", z.clone(), json!({})); let t = v.as_array().unwrap().iter().filter(|o| o["kind"] == "table" && o["path"] == json!([])).last().cloned().unwrap(); cell(t["p"].as_u64().unwrap() as u32, t["c"].as_u64().unwrap() as u32, 0, 0) };
    b.op("objCaption", table_at.clone(), z.clone(), json!({"whole":true,"kind":"table","side":"top","text":"성적"}));
    b.op("noteShape", body(0,0), z.clone(), json!({"props":{"numbering":"restartPage"}}));
    b.op("tableToText!", table_at.clone(), z.clone(), json!({}));
    // 칸 블록 자리 — 표가 있는 쪽 하나에서는 칸이 나와야 한다.
    let cells: usize = (0..b.doc.pages()).map(|n| b.ask("cellRects", table_at.clone(), json!({"page":n,"whole":true})).as_array().map_or(0, Vec::len)).sum();
    b.check("칸 자리", cells >= 4, cells);
    let forms: usize = (0..b.doc.pages()).map(|n| b.ask("pageObjects", z.clone(), json!({"page":n}))["controls"].as_array().map_or(0, |l| l.iter().filter(|o| o["type"] == "form").count())).sum();
    b.check("양식 개체 자리", forms >= 1, forms);
    for name in ["outline", "pageObjects", "charts", "memoShape", "paragraphs", "track"] { b.ask(name, body(0,0), json!({})); }
    for kind in ["tab", "page", "column", "section", "note", "bookmark", "field", "object"] { let v = b.ask("marks", z.clone(), json!({"kind":kind})); println!("MARK {kind} {}", v.as_array().map_or(0, Vec::len)); }
    b.doc.req(json!({"op":"hwp4View","paragraphMarks":true,"controlCodes":true,"transparentBorders":true})).unwrap();
    match b.doc.req(json!({"op":"renderPagePdf","page":0,"scale":1.0,"fontPaths":fonts})) {
        Ok(v) => std::fs::write(out.join("ops.pdf"), b.doc.buffer(&v)).unwrap(),
        Err(e) => b.check("그리기", false, e),
    }

    // 저장 — 형식마다 쓰고 다시 열어 글·개체 수가 같은가.
    for (n, format, password) in [("ops.hwpx", "hwpx", ""), ("ops.hwp", "hwp", ""), ("ops-pw.hwpx", "hwpx", "pw12"), ("ops-pw.hwp", "hwp", "pw12")] {
        let v = b.ask("export", z.clone(), json!({"file":file(n),"format":format,"password":password}));
        println!("EXPORT {n} {v}");
    }
    let v = b.ask("otherParagraphs", z.clone(), json!({"file":file("ops-pw.hwpx"),"password":"pw12"}));
    b.check("다른 파일 읽기", v["paragraphs"].as_array().map_or(0, Vec::len) > 5, &v);
    // 데이터를 고칠 수 있는 차트 — 목록에 차트로 나오고, 값을 바꾸면 다시 읽어도 바뀌어 있다.
    match all.iter().find(|p| p.to_string_lossy().ends_with("chart/세로막대형/묶은세로막대형.hwpx")).map(|p| Doc::open(&std::fs::read(p).unwrap())) {
        Some(Ok(d)) => {
            let place = d.req(json!({"op":"hwp4PageStart","page":0})).unwrap()["place"]["position"].clone();
            let begun = d.edit(json!({"op":"beginEdit","selection": caret(&place)}));
            b.check("차트 문서 편집", begun.is_ok(), format!("{begun:?}"));
            let keep = std::mem::replace(&mut b.doc, d);
            let v = b.ask("objects", z.clone(), json!({}));
            let chart = v.as_array().unwrap().iter().find(|o| o["kind"] == "chart").map(|o| json!({"s":o["s"],"p":o["p"],"c":o["c"]}));
            b.check("차트 찾기", chart.is_some(), &v);
            if let Some(chart) = chart {
                let v = b.ask("chart", z.clone(), json!({"obj":chart}));
                let mut series = v["series"].clone();
                series[0]["values"][0] = json!("18");
                let list: Vec<Value> = series.as_array().unwrap().iter().map(|s| json!({"name":s["name"],"values":s["values"].as_array().unwrap().iter().map(|x| x.as_str().map(String::from).unwrap_or(x.to_string())).collect::<Vec<_>>()})).collect();
                b.op("chartData", z.clone(), z.clone(), json!({"obj":chart,"data":{"series":list}}));
                let v = b.ask("chart", z.clone(), json!({"obj":chart}));
                b.check("차트 값", v["series"][0]["values"][0].to_string().contains("18"), &v);
            }
            b.doc = keep;
        }
        other => b.check("차트 표본", false, other.is_some()),
    }
    // 큰 문서에서의 시간 — 쪽이 가장 많은 표본.
    let mut sized: Vec<_> = all.iter().filter_map(|p| std::fs::metadata(p).ok().map(|m| (m.len(), p.clone()))).filter(|x| x.0 < 6_000_000).collect();
    sized.sort_by(|a, b| b.0.cmp(&a.0));
    let named = all.iter().filter(|p| p.ends_with("hwpspec.hwp")).cloned();
    let big = named.chain(sized.into_iter().map(|x| x.1)).take(12).find(|p| Doc::open(&std::fs::read(p).unwrap()).is_ok()).unwrap();
    if let Ok(d) = Doc::open(&std::fs::read(&big).unwrap()) {
        let place = d.req(json!({"op":"hwp4PageStart","page":0})).unwrap()["place"]["position"].clone();
        println!("BIG {} pages={}", big.display(), d.pages());
        if d.edit(json!({"op":"beginEdit","selection": caret(&place)})).is_ok() {
            let mark = b.slow.len();
            b.doc = d;
            for name in ["paragraphs", "objects", "outline", "styles", "bookmarks", "links"] { b.ask(name, if name == "links" { z.clone() } else { place.clone() }, json!({})); }
            b.op("styleApply", place.clone(), z.clone(), json!({"id":0}));
            b.op("hfText", place.clone(), z.clone(), json!({"header":true,"text":"{쪽}"}));
            b.op("pageDef", place.clone(), z.clone(), json!({"props":{"marginLeft":7000}}));
            for (ms, n) in &b.slow[mark..] { println!("BIG-TIME {n} {ms}ms"); }
        }
    }
    b.slow.sort_by(|a, b| b.0.cmp(&a.0));
    println!("SLOWEST {:?}", &b.slow[..12.min(b.slow.len())]);
    println!("SUMMARY-OPS calls={} failed={}", b.slow.len(), b.failed.len());
    for f in &b.failed { println!("  - {f}"); }
    assert!(b.failed.is_empty(), "{} failures", b.failed.len());
}
