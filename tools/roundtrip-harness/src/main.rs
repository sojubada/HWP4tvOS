//! HWP4tvOS 0단계 — 편집 왕복 시험 하네스
//!
//! 파일마다: 열기 → 숫자 세기 → 글자 1개 넣기 → 저장 → 다시 열기 → 숫자 대조.
//! hwpx 는 추가로 무편집 보존(roundtrip_ir_diff)도 본다.
//! 결과는 CSV 한 줄씩 stdout, 요약은 stderr.

use rhwp::document_core::DocumentCore;
use std::path::{Path, PathBuf};
use std::time::Instant;

#[derive(Default, Debug, PartialEq)]
struct Counts {
    sections: usize,
    paragraphs: usize,
    chars: usize,
}

fn count(doc: &DocumentCore) -> Counts {
    let d = doc.document();
    let mut c = Counts {
        sections: d.sections.len(),
        ..Default::default()
    };
    for s in &d.sections {
        c.paragraphs += s.paragraphs.len();
        for p in &s.paragraphs {
            c.chars += p.text.chars().count();
        }
    }
    c
}

fn open(bytes: &[u8]) -> Result<DocumentCore, String> {
    let mut doc = DocumentCore::new_empty();
    doc.load_bytes(bytes, None).map_err(|e| e.to_string())?;
    Ok(doc)
}

fn serialize(doc: &DocumentCore, hwpx: bool) -> Result<Vec<u8>, String> {
    if hwpx {
        rhwp::serializer::hwpx::serialize_hwpx(doc.document()).map_err(|e| format!("{:?}", e))
    } else {
        rhwp::serializer::cfb_writer::serialize_hwp(doc.document()).map_err(|e| format!("{:?}", e))
    }
}

/// 글자를 넣을 수 있는 첫 문단을 찾는다 (빈 문단은 건너뛴다).
fn first_editable(doc: &DocumentCore) -> Option<(usize, usize)> {
    let d = doc.document();
    for (si, s) in d.sections.iter().enumerate() {
        for (pi, p) in s.paragraphs.iter().enumerate() {
            if !p.text.is_empty() {
                return Some((si, pi));
            }
        }
    }
    None
}

fn csv_escape(s: &str) -> String {
    format!("\"{}\"", s.replace('"', "\"\"").replace('\n', " "))
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let root = args.get(1).map(PathBuf::from).unwrap_or_else(|| {
        eprintln!("사용법: rtharness <샘플폴더> [최대개수]");
        std::process::exit(2)
    });
    let limit: usize = args.get(2).and_then(|s| s.parse().ok()).unwrap_or(usize::MAX);

    let mut files: Vec<PathBuf> = Vec::new();
    collect(&root, &mut files);
    files.sort();
    files.truncate(limit);

    println!("file,ext,bytes,open,ms_open,edit,save,ms_save,reopen,sec_b,sec_a,para_b,para_a,char_b,char_a,verdict,note");

    let (mut n, mut open_ok, mut edit_ok, mut save_ok, mut reopen_ok, mut pass) = (0, 0, 0, 0, 0, 0);
    let mut preserve_ok = 0usize;
    let mut preserve_tested = 0usize;
    let mut fails: Vec<(String, String)> = Vec::new();

    for f in &files {
        n += 1;
        let ext = f
            .extension()
            .and_then(|e| e.to_str())
            .unwrap_or("")
            .to_lowercase();
        let is_hwpx = ext == "hwpx";
        let name = f.strip_prefix(&root).unwrap_or(f).display().to_string();
        let bytes = match std::fs::read(f) {
            Ok(b) => b,
            Err(e) => {
                println!("{},{},0,0,0,0,0,0,0,,,,,,,read_fail,{}", csv_escape(&name), ext, csv_escape(&e.to_string()));
                continue;
            }
        };

        let t0 = Instant::now();
        let doc = open(&bytes);
        let ms_open = t0.elapsed().as_millis();
        let mut doc = match doc {
            Ok(d) => {
                open_ok += 1;
                d
            }
            Err(e) => {
                println!("{},{},{},0,{},0,0,0,0,,,,,,,open_fail,{}", csv_escape(&name), ext, bytes.len(), ms_open, csv_escape(&e));
                fails.push((name, format!("열기 실패: {}", e)));
                continue;
            }
        };

        // 무편집 보존 — hwpx 만
        if is_hwpx {
            preserve_tested += 1;
            if let Ok(diff) = rhwp::serializer::hwpx::roundtrip::roundtrip_ir_diff(&bytes) {
                if diff.is_empty() {
                    preserve_ok += 1;
                }
            }
        }

        let before = count(&doc);
        let spot = first_editable(&doc);
        let edited = match spot {
            Some((si, pi)) => doc.insert_text_native(si, pi, 0, "가").is_ok(),
            None => false,
        };
        if edited {
            edit_ok += 1;
        }

        let t1 = Instant::now();
        let out = serialize(&doc, is_hwpx);
        let ms_save = t1.elapsed().as_millis();
        let out = match out {
            Ok(o) => {
                save_ok += 1;
                o
            }
            Err(e) => {
                println!("{},{},{},1,{},{},0,{},0,{},,{},,{},,save_fail,{}",
                    csv_escape(&name), ext, bytes.len(), ms_open, edited as u8, ms_save,
                    before.sections, before.paragraphs, before.chars, csv_escape(&e));
                fails.push((name, format!("저장 실패: {}", e)));
                continue;
            }
        };

        let doc2 = match open(&out) {
            Ok(d) => {
                reopen_ok += 1;
                d
            }
            Err(e) => {
                println!("{},{},{},1,{},{},1,{},0,{},,{},,{},,reopen_fail,{}",
                    csv_escape(&name), ext, bytes.len(), ms_open, edited as u8, ms_save,
                    before.sections, before.paragraphs, before.chars, csv_escape(&e));
                fails.push((name, format!("재열기 실패: {}", e)));
                continue;
            }
        };
        let after = count(&doc2);

        let want_chars = before.chars + if edited { 1 } else { 0 };
        let ok = after.sections == before.sections
            && after.paragraphs == before.paragraphs
            && after.chars == want_chars;
        if ok {
            pass += 1;
        } else {
            fails.push((
                name.clone(),
                format!(
                    "숫자 불일치 구역 {}→{} 문단 {}→{} 글자 {}→{}(기대 {})",
                    before.sections, after.sections, before.paragraphs, after.paragraphs,
                    before.chars, after.chars, want_chars
                ),
            ));
        }
        println!("{},{},{},1,{},{},1,{},1,{},{},{},{},{},{},{},",
            csv_escape(&name), ext, bytes.len(), ms_open, edited as u8, ms_save,
            before.sections, after.sections, before.paragraphs, after.paragraphs,
            before.chars, after.chars, if ok { "pass" } else { "MISMATCH" });
    }

    let mut sum = String::new();
    macro_rules! out { ($($a:tt)*) => { sum.push_str(&format!($($a)*)); sum.push('\n'); } }
    out!("===== 요약 =====");
    out!("대상 {}개", n);
    out!("  열기 성공   {} ({:.1}%)", open_ok, pct(open_ok, n));
    out!("  편집 성공   {} ({:.1}%)", edit_ok, pct(edit_ok, n));
    out!("  저장 성공   {} ({:.1}%)", save_ok, pct(save_ok, n));
    out!("  재열기 성공 {} ({:.1}%)", reopen_ok, pct(reopen_ok, n));
    out!("  숫자 일치   {} ({:.1}%)", pass, pct(pass, n));
    if preserve_tested > 0 {
        out!("  무편집 보존(hwpx) {}/{} ({:.1}%)", preserve_ok, preserve_tested, pct(preserve_ok, preserve_tested));
    }
    out!("\n--- 실패 앞 40건 ---");
    for (f, why) in fails.iter().take(40) {
        out!("  {} — {}", f, why);
    }
    out!("총 실패 {}건", fails.len());
    let path = std::env::var("RT_SUMMARY").unwrap_or_else(|_| "/tmp/rt_summary.txt".into());
    let _ = std::fs::write(&path, &sum);
    eprint!("{}", sum);
}

fn pct(a: usize, b: usize) -> f64 {
    if b == 0 { 0.0 } else { a as f64 * 100.0 / b as f64 }
}

fn collect(dir: &Path, out: &mut Vec<PathBuf>) {
    let Ok(rd) = std::fs::read_dir(dir) else { return };
    for e in rd.flatten() {
        let p = e.path();
        if p.is_dir() {
            collect(&p, out);
        } else if let Some(x) = p.extension().and_then(|e| e.to_str()) {
            let x = x.to_lowercase();
            if x == "hwp" || x == "hwpx" {
                out.push(p);
            }
        }
    }
}
