//! HWP4tvOS 5~7단계 편집·조회 창구. **이 파일은 HWP4tvOS 저장소의 rust/hwp4tvos_ops.rs 다.**
//!
//! patch-rhwp.py 가 `src/document_core/hwp4tvos_ops.rs` 로 복사하고 모듈로 건다. 상류 코어 함수
//! 가운데 pub(crate) 인 것이 많아 바인딩 크레이트가 아니라 코어 안에 둔다. 기능마다 함수를 새로 열지
//! 않고, 이름 하나와 JSON 인자 하나를 받는 창구 둘만 연다.
//!
//! - `hwp4tvos_op`: 문서를 바꾸는 일. 부르는 쪽(hwp4tvos_ext)이 되돌리기 기록·롤백으로 감싼다.
//! - `hwp4tvos_query`: 읽기. 파일로 내보내기·다른 파일 읽기도 여기다(문서는 그대로).
//!
//! 한 번의 op 안에서는 쪽 나눔을 미뤘다가 끝에서 한 번만 한다(문단·칸 수만큼 되풀이하지 않게).

use serde_json::{json, Map, Value};

use super::helpers::{
    border_fills_equal, build_tab_def_from_json,
    css_color_to_bgr, find_control_text_positions, json_has_border_keys, json_has_tab_keys,
    parse_char_shape_mods, parse_json_i16_array, parse_para_shape_mods, u8_to_border_line_type,
};
use super::hyperlink::HyperlinkTarget;
use super::native_interaction::{NativeCellPathEntry, NativeTextPosition};
use super::DocumentCore;
use crate::error::HwpError;
use crate::model::control::{AutoNumber, AutoNumberType, Control, FormObject, FormType};
use crate::model::paragraph::{ColumnBreakType, Paragraph};
use crate::model::shape::{Caption, CaptionDirection, CommonObjAttr, CurveShape, ObjectNumberingType, ShapeObject, TextBox, TextWrap};
use crate::model::style::{
    BorderFill, BorderLine, Fill, FillType, GradientFill, ImageFill, ImageFillMode, Style,
};
use crate::model::table::{Cell, CellSizeAxis, Table};
use crate::renderer::render_tree::{RenderNode, RenderNodeType};

type Pos = NativeTextPosition;
type Path = Vec<(usize, usize, usize)>;
type Out = Result<(Value, Option<Pos>), HwpError>;
type Rect = (u16, u16, u16, u16);

/// 복사한 칸 하나 — 고른 범위 안에서의 (줄, 칸)과 문단들.
type CopiedCell = (u16, u16, Vec<Paragraph>);
thread_local! {
    /// 칸 복사(TB-29). 엔진은 스레드 하나에서만 돌아 스레드 저장소로 충분하다.
    static CELL_CLIPBOARD: std::cell::RefCell<Vec<CopiedCell>> = const { std::cell::RefCell::new(Vec::new()) };
}

fn bad(message: impl Into<String>) -> HwpError {
    HwpError::InvalidField(message.into())
}

fn pos(s: usize, p: usize, o: usize) -> Pos {
    Pos { section: s as u32, paragraph: p as u32, scalar_offset: o as u32, cell_path: Vec::new() }
}

fn cell_pos(s: usize, p: usize, c: usize, cell: usize) -> Pos {
    let mut q = pos(s, p, 0);
    q.cell_path.push(NativeCellPathEntry { control: c as u32, cell: cell as u32, paragraph: 0 });
    q
}

fn path_of(at: &Pos) -> Path {
    at.cell_path.iter().map(|e| (e.control as usize, e.cell as usize, e.paragraph as usize)).collect()
}

fn parts(at: &Pos) -> (usize, usize, usize) {
    (at.section as usize, at.paragraph as usize, at.scalar_offset as usize)
}

/// 코어가 돌려준 JSON 문자열을 읽는다. `ok:false` 는 오류다(부르는 쪽이 되돌린다).
fn native(raw: String) -> Result<Value, HwpError> {
    let v: Value = serde_json::from_str(&raw).map_err(|e| bad(format!("engine json: {e}")))?;
    if v.get("ok").and_then(Value::as_bool) == Some(false) {
        let why = v.get("error").or_else(|| v.get("reason")).and_then(Value::as_str).unwrap_or("engine refused");
        return Err(bad(why));
    }
    Ok(v)
}

fn text<'a>(a: &'a Value, key: &str) -> &'a str {
    a.get(key).and_then(Value::as_str).unwrap_or("")
}
fn int(a: &Value, key: &str, or: i64) -> i64 {
    a.get(key).and_then(|v| v.as_i64().or_else(|| v.as_f64().map(|f| f as i64))).unwrap_or(or)
}
fn flag(a: &Value, key: &str) -> bool {
    a.get(key).and_then(Value::as_bool).unwrap_or(false)
}
/// 속성 묶음(JSON 개체)을 코어 함수가 읽는 문자열로.
fn props(a: &Value, key: &str) -> String {
    a.get(key).filter(|v| v.is_object()).map(Value::to_string).unwrap_or_else(|| "{}".into())
}
fn color(a: &Value, key: &str, or: u32) -> u32 {
    a.get(key).and_then(Value::as_str).and_then(css_color_to_bgr).unwrap_or(or)
}
/// 개체 색 속성을 "#RRGGBB" ↔ 숫자로.
fn map_colors(raw: &str, to_number: bool) -> String {
    let Ok(Value::Object(mut v)) = serde_json::from_str::<Value>(raw) else { return raw.to_string() };
    for key in ["borderColor", "shadowColor", "fillBgColor", "fillPatColor", "color"] {
        let Some(x) = v.get(key) else { continue };
        let fresh = if to_number { x.as_str().and_then(css_color_to_bgr).map(|n| json!(n)) }
            else { x.as_i64().map(|n| json!(format!("#{:02X}{:02X}{:02X}", n & 255, n >> 8 & 255, n >> 16 & 255))) };
        if let Some(fresh) = fresh { v.insert(key.to_string(), fresh); }
    }
    Value::Object(v).to_string()
}
fn cp_len(p: &Paragraph) -> usize {
    p.text.chars().count()
}
fn slice(p: &Paragraph, a: usize, b: usize) -> String {
    p.text.chars().skip(a).take(b.saturating_sub(a)).collect()
}

fn need<'a>(at: Option<&'a Pos>) -> Result<&'a Pos, HwpError> {
    at.ok_or_else(|| bad("position is required"))
}
fn body<'a>(at: Option<&'a Pos>) -> Result<&'a Pos, HwpError> {
    let at = need(at)?;
    if at.cell_path.is_empty() { Ok(at) } else { Err(bad("본문에서만 할 수 있습니다.")) }
}

/// 개체 공통 속성 — 표·도형·그림·수식·양식.
fn common_of(ctrl: &mut Control) -> Option<&mut CommonObjAttr> {
    match ctrl {
        Control::Table(t) => Some(&mut t.common),
        Control::Shape(s) => Some(s.common_mut()),
        Control::Picture(p) => Some(&mut p.common),
        Control::Equation(e) => Some(&mut e.common),
        Control::Form(f) => Some(&mut f.common),
        _ => None,
    }
}

fn object_kind(ctrl: &Control) -> Option<&'static str> {
    Some(match ctrl {
        Control::Table(_) => "table",
        Control::Picture(_) => "picture",
        Control::Equation(_) => "equation",
        Control::Form(_) => "form",
        Control::Shape(s) => match s.as_ref() {
            ShapeObject::Line(_) => "line",
            ShapeObject::Rectangle(r) => if r.drawing.text_box.is_some() { "textbox" } else { "rectangle" },
            ShapeObject::Ellipse(_) => "ellipse",
            ShapeObject::Arc(_) => "arc",
            ShapeObject::Polygon(_) => "polygon",
            ShapeObject::Curve(_) => "curve",
            ShapeObject::Group(_) => "group",
            ShapeObject::Picture(_) => "picture",
            ShapeObject::Chart(_) => "chart",
            ShapeObject::Ole(_) => "ole",
        },
        _ => return None,
    })
}

fn shape_caption(shape: &mut ShapeObject) -> &mut Option<Caption> {
    match shape {
        ShapeObject::Line(s) => &mut s.drawing.caption,
        ShapeObject::Rectangle(s) => &mut s.drawing.caption,
        ShapeObject::Ellipse(s) => &mut s.drawing.caption,
        ShapeObject::Arc(s) => &mut s.drawing.caption,
        ShapeObject::Polygon(s) => &mut s.drawing.caption,
        ShapeObject::Curve(s) => &mut s.drawing.caption,
        ShapeObject::Group(s) => &mut s.caption,
        ShapeObject::Picture(s) => &mut s.caption,
        ShapeObject::Chart(s) => &mut s.caption,
        ShapeObject::Ole(s) => &mut s.caption,
    }
}

/// 문단에 든 그림·표·수식 번호를 모두 훑는다(칸·글상자·캡션 안까지).
fn object_numbers(controls: &mut [Control], depth: usize, visit: &mut dyn FnMut(&mut AutoNumber)) {
    if depth > 6 { return; }
    for ctrl in controls {
        let mut lists: Vec<&mut Vec<Paragraph>> = Vec::new();
        match ctrl {
            Control::AutoNumber(n) if matches!(n.number_type, AutoNumberType::Picture | AutoNumberType::Table | AutoNumberType::Equation) => visit(n),
            Control::Table(t) => {
                lists.extend(t.cells.iter_mut().map(|c| &mut c.paragraphs));
                lists.extend(t.caption.iter_mut().map(|c| &mut c.paragraphs));
            }
            Control::Picture(x) => lists.extend(x.caption.iter_mut().map(|c| &mut c.paragraphs)),
            Control::Shape(x) => {
                if let Some(tb) = super::helpers::get_textbox_from_shape_mut(x) {
                    for p in &mut tb.paragraphs { object_numbers(&mut p.controls, depth + 1, visit); }
                }
                lists.extend(shape_caption(x).iter_mut().map(|c| &mut c.paragraphs));
            }
            _ => {}
        }
        for list in lists { for p in list.iter_mut() { object_numbers(&mut p.controls, depth + 1, visit); } }
    }
}

fn number_kind(name: &str) -> Result<(AutoNumberType, &'static str), HwpError> {
    Ok(match name {
        "page" => (AutoNumberType::Page, ""),
        "totalPage" => (AutoNumberType::TotalPage, ""),
        "picture" => (AutoNumberType::Picture, "그림 "),
        "table" => (AutoNumberType::Table, "표 "),
        "equation" => (AutoNumberType::Equation, "수식 "),
        other => return Err(bad(format!("unknown number kind {other}"))),
    })
}

/// 셈에 쓸 수 — 쉼표·통화·%·괄호 음수를 걷어낸다.
fn number_of(raw: &str) -> Option<f64> {
    let t: String = raw.trim().chars().filter(|c| !matches!(c, ',' | ' ' | '원' | '₩' | '$' | '%')).collect();
    let (t, neg) = match t.strip_prefix('(').and_then(|x| x.strip_suffix(')')) {
        Some(inner) => (inner.to_string(), true),
        None => (t, false),
    };
    if t.is_empty() { return None; }
    t.parse::<f64>().ok().filter(|v| v.is_finite()).map(|v| if neg { -v } else { v })
}

fn trim_number(v: f64) -> String {
    let s = format!("{:.6}", v);
    let s = s.trim_end_matches('0').trim_end_matches('.');
    if s.is_empty() || s == "-0" { "0".into() } else { s.into() }
}

fn grouped(digits: &str) -> String {
    let (sign, rest) = digits.strip_prefix('-').map_or(("", digits), |r| ("-", r));
    let (whole, frac) = rest.split_once('.').map_or((rest, ""), |(w, f)| (w, f));
    let n = whole.len();
    let mut out = String::from(sign);
    for (i, c) in whole.chars().enumerate() {
        if i > 0 && (n - i) % 3 == 0 { out.push(','); }
        out.push(c);
    }
    if !frac.is_empty() { out.push('.'); out.push_str(frac); }
    out
}

/// 자동 채우기 한 줄: 앞쪽 채워진 값들(seed)에서 뒤 값을 만든다.
/// 수는 등차, 끝이 숫자인 글은 숫자만 늘리고, 요일·달·간지는 돌려 쓰고, 나머지는 되풀이한다.
fn fill_series(seed: &[String], count: usize) -> Vec<String> {
    const CYCLES: [&[&str]; 7] = [
        &["월", "화", "수", "목", "금", "토", "일"],
        &["월요일", "화요일", "수요일", "목요일", "금요일", "토요일", "일요일"],
        &["1월", "2월", "3월", "4월", "5월", "6월", "7월", "8월", "9월", "10월", "11월", "12월"],
        &["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"],
        &["갑", "을", "병", "정", "무", "기", "경", "신", "임", "계"],
        &["자", "축", "인", "묘", "진", "사", "오", "미", "신", "유", "술", "해"],
        &["가", "나", "다", "라", "마", "바", "사", "아", "자", "차", "카", "타", "파", "하"],
    ];
    let Some(last) = seed.last() else { return Vec::new() };
    for cycle in CYCLES {
        if seed.iter().all(|s| cycle.contains(&s.trim())) {
            let at = |s: &str| cycle.iter().position(|c| *c == s.trim()).unwrap_or(0);
            let step = if seed.len() > 1 {
                (at(last) + cycle.len() - at(&seed[seed.len() - 2])) % cycle.len()
            } else { 1 };
            return (1..=count).map(|i| cycle[(at(last) + step.max(1) * i) % cycle.len()].to_string()).collect();
        }
    }
    let numbers: Vec<Option<f64>> = seed.iter().map(|s| number_of(s)).collect();
    if let Some(all) = numbers.iter().copied().collect::<Option<Vec<f64>>>() {
        let end = all[all.len() - 1];
        let step = if all.len() > 1 { end - all[all.len() - 2] } else { 1.0 };
        return (1..=count).map(|i| {
            let s = trim_number(end + step * i as f64);
            if last.contains(',') { grouped(&s) } else { s }
        }).collect();
    }
    let split = |s: &str| -> Option<(String, i64, usize)> {
        let digits: String = s.chars().rev().take_while(|c| c.is_ascii_digit()).collect::<Vec<_>>().into_iter().rev().collect();
        if digits.is_empty() || digits.len() > 15 { return None; }
        Some((s[..s.len() - digits.len()].to_string(), digits.parse().ok()?, digits.len()))
    };
    if let Some((head, n, width)) = split(last.trim_end()) {
        let step = if seed.len() > 1 {
            split(seed[seed.len() - 2].trim_end()).filter(|p| p.0 == head).map_or(1, |p| n - p.1)
        } else { 1 };
        return (1..=count as i64).map(|i| format!("{head}{:0width$}", n + step * i, width = width)).collect();
    }
    (0..count).map(|i| seed[i % seed.len()].clone()).collect()
}

fn recase(s: &str, mode: &str) -> String {
    match mode {
        "upper" => s.to_uppercase(),
        "lower" => s.to_lowercase(),
        "toggle" => s.chars().flat_map(|c| -> Vec<char> {
            if c.is_uppercase() { c.to_lowercase().collect() } else { c.to_uppercase().collect() }
        }).collect(),
        _ => { // 낱말 첫 글자만 크게
            let mut start = true;
            s.chars().flat_map(|c| -> Vec<char> {
                let out = if start { c.to_uppercase().collect() } else { c.to_lowercase().collect() };
                start = !c.is_alphanumeric();
                out
            }).collect()
        }
    }
}

impl DocumentCore {
    // ───────────── 창구 ─────────────

    /// 문서를 바꾼다. 돌려주는 자리(있으면)로 화면이 캐럿을 옮긴다.
    pub fn hwp4tvos_op(&mut self, name: &str, at: Option<&Pos>, to: Option<&Pos>, args: &Value) -> Out {
        let was = std::mem::replace(&mut self.batch_mode, true);
        let result = self.h4_run(name, at, to, args);
        self.batch_mode = was;
        if result.is_ok() {
            // 쪽마다 새로 세는 각주는 쪽 배정이 끝나야 번호가 나온다 — 묶음 처리 중에는 상류가 건너뛴다.
            if self.document.sections.iter().any(|s| s.section_def.footnote_shape.numbering == crate::model::footnote::FootnoteNumbering::RestartPage) {
                self.refresh_footnote_numbers(0);
            }
            self.h4_number_objects();
            self.paginate_if_needed();
            self.invalidate_page_tree_cache();
        }
        result
    }

    /// 그림·표·수식 번호를 다시 매긴다. 상류는 파일을 열 때만 매겨서, 새로 단 캡션·번호가 0 으로 보였다.
    fn h4_number_objects(&mut self) {
        let numbers = |doc: &mut crate::model::document::Document| -> Vec<Vec<u16>> {
            doc.sections.iter_mut().map(|s| {
                let mut out = Vec::new();
                for p in &mut s.paragraphs { object_numbers(&mut p.controls, 0, &mut |n| out.push(n.assigned_number)); }
                out
            }).collect()
        };
        let before = numbers(&mut self.document);
        if before.iter().all(Vec::is_empty) { return; }
        crate::parser::assign_object_numbers(&mut self.document);
        let after = numbers(&mut self.document);
        for (s, _) in before.iter().zip(&after).enumerate().filter(|(_, (a, b))| a != b) {
            for p in &mut self.document.sections[s].paragraphs {
                object_numbers(&mut p.controls, 0, &mut |n| if n.number == 0 { n.number = n.assigned_number });
            }
            self.document.sections[s].raw_stream = None;
            self.recompose_section(s);
        }
    }

    fn h4_run(&mut self, name: &str, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Out {
        match name {
            // 쪽
            "pageDef" => { for s in self.h4_sections(at, a)? { self.set_page_def_native(s, &props(a, "props"))?; } Ok((json!({}), None)) }
            "sectionDef" => {
                if flag(a, "all") { self.set_section_def_all_native(&props(a, "props"))?; }
                else { self.set_section_def_native(need(at)?.section as usize, &props(a, "props"))?; }
                Ok((json!({}), None))
            }
            "columns" => self.h4_columns(at, a),
            "columnBreak" => {
                let (s, p, o) = parts(body(at)?);
                native(self.insert_column_break_native(s, p, o)?)?;
                Ok((json!({}), Some(pos(s, p + 1, 0))))
            }
            "pageNumber" => {
                for s in self.h4_sections(at, a)? {
                    self.set_page_number_position_native(s, int(a, "position", 5) as u8, int(a, "format", 0) as u8, flag(a, "dash"))?;
                }
                Ok((json!({}), None))
            }
            "newNumber" => {
                let (s, p, o) = parts(body(at)?);
                self.insert_new_number_native(s, p, o, int(a, "start", 1).clamp(1, 65535) as u16)?;
                Ok((json!({}), None))
            }
            "pageHide" => {
                let (s, p, _) = parts(body(at)?);
                self.set_page_hide_native(s, p, flag(a, "header"), flag(a, "footer"), flag(a, "master"),
                    flag(a, "border"), flag(a, "fill"), flag(a, "number"))?;
                Ok((json!({}), None))
            }
            "pageBorder" => self.h4_page_border(at, a),
            "hfText" => self.h4_header_text(at, a),
            "hfDelete" => {
                for s in self.h4_sections(at, a)? {
                    self.delete_header_footer_native(s, flag(a, "header"), int(a, "apply", 0) as u8)?;
                }
                Ok((json!({}), None))
            }
            "hfTemplate" => {
                let (s, _, _) = parts(need(at)?);
                native(self.apply_hf_template_native(s, flag(a, "header"), int(a, "apply", 0) as u8, int(a, "template", 0) as u8)?)?;
                Ok((json!({}), None))
            }
            "hfPara" => {
                let (s, _, _) = parts(need(at)?);
                let (header, apply) = (flag(a, "header"), int(a, "apply", 0) as u8);
                for i in 0..self.h4_header_paragraphs(s, header, apply).max(1) {
                    self.apply_para_format_in_hf_native(s, header, apply, i, &props(a, "props"))?;
                }
                Ok((json!({}), None))
            }
            "masterCreate" => {
                let (s, _, _) = parts(need(at)?);
                let v = native(self.create_master_page_native(s, &props(a, "options"))?)?;
                let apply = int(&v, "applyTo", 16);
                if !text(a, "text").is_empty() { self.h4_fill_header(s, true, apply as u8, text(a, "text"), &props(a, "para"))?; }
                Ok((v, None))
            }
            "masterText" => {
                let (s, _, _) = parts(need(at)?);
                self.h4_fill_header(s, true, int(a, "apply", 16) as u8, text(a, "text"), &props(a, "para"))?;
                Ok((json!({}), None))
            }
            "masterDelete" => {
                let (s, _, _) = parts(need(at)?);
                native(self.delete_master_page_native(s, int(a, "apply", 16) as u8)?)?;
                Ok((json!({}), None))
            }
            "sectionSplit" => {
                let (s, p, o) = parts(body(at)?);
                let v = native(self.split_section_native(s, p, o)?)?;
                let q = pos(int(&v, "section", s as i64 + 1) as usize, int(&v, "para", 0) as usize, 0);
                Ok((v, Some(q)))
            }
            "sectionMerge" => {
                let (s, _, _) = parts(body(at)?);
                if s == 0 { return Err(bad("첫 구역은 앞 구역에 붙일 수 없습니다.")); }
                let v = native(self.merge_section_native(s)?)?;
                let q = pos(s - 1, int(&v, "para", 0) as usize, 0);
                Ok((v, Some(q)))
            }
            "note" => {
                let (s, p, o) = parts(body(at)?);
                let raw = if flag(a, "end") { self.insert_endnote_native(s, p, o)? } else { self.insert_footnote_native(s, p, o)? };
                let v = native(raw)?;
                let (pp, c) = (int(&v, "paraIdx", p as i64) as usize, int(&v, "controlIdx", 0) as usize);
                if !text(a, "text").is_empty() { self.h4_note_text(s, pp, c, text(a, "text"))?; }
                Ok((v, None))
            }
            "noteText" => { let (s, p, c, _) = self.h4_object(at, a)?; self.h4_note_text(s, p, c, text(a, "text"))?; Ok((json!({}), None)) }
            "noteDelete" => { let (s, p, c, _) = self.h4_object(at, a)?; native(self.delete_footnote_native(s, p, c)?)?; Ok((json!({}), None)) }
            "noteShape" => {
                for s in self.h4_sections(at, a)? {
                    let p = props(a, "props");
                    if flag(a, "end") { self.apply_endnote_shape_native(s, &p)?; } else { self.apply_footnote_shape_native(s, &p)?; }
                }
                Ok((json!({}), None))
            }
            // 글자·문단·스타일
            "clearFormat" => self.h4_clear_format(at, to),
            "charFormat" => {
                let raw = props(a, "props");
                let mut n = 0;
                let mut spans = self.h4_spans(at, to)?;
                if flag(a, "skipSpaces") {
                    // 빈칸은 빼고 낱말에만(밑줄·음영이 빈칸에 깔리지 않게).
                    let mut words = Vec::new();
                    for (q, from, end) in &spans {
                        let chars: Vec<char> = self.h4_paragraph(q)?.text.chars().collect();
                        let mut i = *from;
                        while i < *end {
                            if chars[i].is_whitespace() { i += 1; continue; }
                            let start = i;
                            while i < *end && !chars[i].is_whitespace() { i += 1; }
                            words.push((q.clone(), start, i));
                        }
                    }
                    spans = words;
                }
                for (q, from, end) in spans {
                    if end <= from { continue; }
                    let (s, p, _) = parts(&q);
                    if q.cell_path.is_empty() { self.apply_char_format_native(s, p, from, end, &raw)?; }
                    else { self.apply_char_format_in_cell_by_path(s, p, &path_of(&q), from, end, &raw)?; }
                    n += 1;
                }
                if n == 0 { return Err(bad("글을 먼저 고르세요.")); }
                Ok((json!({"count": n}), None))
            }
            "langChar" => self.h4_lang_char(at, to, a),
            "recase" => self.h4_recase(at, to, a),
            "replace" => self.h4_replace(at, a),
            "replaceMany" => self.h4_replace_many(a),
            "formatReplace" => self.h4_format_replace(a),
            "numbering" => {
                let (s, p, _) = parts(body(at)?);
                self.set_numbering_restart_native(s, p, int(a, "mode", 0) as u8, int(a, "start", 1).max(0) as u32)?;
                Ok((json!({}), None))
            }
            "bulletPicture" => {
                let (bytes, ext) = read_image(text(a, "file"))?;
                let id = self.create_bullet_native(&json!({"char": "●"}).to_string(), Some((&bytes, &ext)))?;
                let p = json!({"headType": "Bullet", "numberingId": id, "paraLevel": 0});
                self.h4_para_format(at, to, &p)?;
                Ok((json!({"numberingId": id}), None))
            }
            "paraFormat" => { let n = self.h4_para_format(at, to, a.get("props").unwrap_or(&Value::Null))?; Ok((json!({"count": n}), None)) }
            "dropCap" => self.h4_drop_cap(at, a),
            "styleApply" => self.h4_style_apply(at, to, int(a, "id", 0) as usize),
            "styleCreate" => self.h4_style_create(at, a),
            "styleUpdate" => self.h4_style_update(at, a),
            "styleDelete" => self.h4_style_delete(int(a, "id", 0) as usize),
            // 표
            "cellProps" => {
                let (s, p, c) = self.h4_table_addr(at, a)?;
                for i in self.h4_block_cells(s, p, c, at, to, a)? { self.set_cell_properties_native(s, p, c, i, &props(a, "props"))?; }
                Ok((json!({}), None))
            }
            "cellsPaste" => {
                // 칸 복사본을 캐럿 칸부터 붙인다. 표가 모자라면 넘치는 줄·칸은 버리고 몇 칸 붙였는지 알린다.
                let (s, p, c) = self.h4_table_addr(at, a)?;
                let i = need(at)?.cell_path.first().map_or(0, |e| e.cell as usize);
                let table = self.h4_table(s, p, c)?;
                let origin = table.cells.get(i).map(|x| (x.row, x.col)).ok_or_else(|| bad("칸"))?;
                let copied = CELL_CLIPBOARD.with(|v| v.borrow().clone());
                let same = !flag(a, "plain");
                if copied.is_empty() { return Err(bad("복사한 칸이 없습니다.")); }
                let mut done = 0;
                for (r, k, paragraphs) in copied {
                    let Some(target) = self.h4_table(s, p, c)?.cells.iter().position(|x| x.row == origin.0 + r && x.col == origin.1 + k) else { continue };
                    let base = self.h4_table(s, p, c)?.cells[target].paragraphs.first().cloned().unwrap_or_default();
                    let count = paragraphs.len().max(1);
                    let fresh: Vec<Paragraph> = if same { paragraphs } else {
                        // 다른 문서에서 온 칸 — 모양 번호가 그 문서 것이라 글만 옮긴다.
                        paragraphs.iter().map(|x| {
                            let mut n = base.clone();
                            n.controls.clear();
                            let len = cp_len(&n);
                            n.replace_text_inheriting_char_shapes(0, len, &x.text.replace('\u{fffc}', ""));
                            n
                        }).collect()
                    };
                    let Control::Table(t) = self.h4_control(s, p, c)? else { return Err(bad("표")) };
                    if !fresh.is_empty() { t.cells[target].paragraphs = fresh; }
                    for cp in 0..count {
                        let mut q = need(at)?.clone();
                        q.cell_path = vec![NativeCellPathEntry { control: c as u32, cell: target as u32, paragraph: cp as u32 }];
                        q.scalar_offset = 0;
                        self.h4_edit(&q, |_| ())?;
                    }
                    done += 1;
                }
                Ok((json!({"count": done}), None))
            }
            "cellBorder" => self.h4_cell_border(at, to, a),
            "cellFill" => self.h4_cell_fill(at, to, a),
            "cellDiagonal" => self.h4_cell_diagonal(at, to, a),
            "cellResize" => self.h4_cell_resize(at, to, a),
            "cellEqualize" => {
                let (s, p, c) = self.h4_table_addr(at, a)?;
                let r = self.h4_block(s, p, c, at, to, a)?;
                if text(a, "axis") != "height" { native(self.equalize_table_cell_sizes_native(s, p, c, r, CellSizeAxis::Width)?)?; }
                if text(a, "axis") != "width" { native(self.equalize_table_cell_sizes_native(s, p, c, r, CellSizeAxis::Height)?)?; }
                Ok((json!({}), None))
            }
            "tableProps" => {
                let (s, p, c) = self.h4_table_addr(at, a)?;
                self.set_table_properties_native(s, p, c, &props(a, "props"))?;
                Ok((json!({}), None))
            }
            "tableFit" => { let (s, p, c) = self.h4_table_addr(at, a)?; Ok((native(self.fit_table_to_page_native(s, p, c)?)?, None)) }
            "tableSplit" => {
                let (s, p, c) = self.h4_table_addr(at, a)?;
                let r = self.h4_block(s, p, c, at, None, a)?;
                if r.0 == 0 { return Err(bad("첫 줄에서는 표를 나눌 수 없습니다.")); }
                Ok((native(self.split_table_native(s, p, c, r.0)?)?, Some(cell_pos(s, p, c, 0))))
            }
            "tableJoin" => { let (s, p, c) = self.h4_table_addr(at, a)?; Ok((native(self.merge_table_with_next_native(s, p, c)?)?, None)) }
            "tableDelete" => {
                let (s, p, c) = self.h4_table_addr(at, a)?;
                native(self.delete_table_control_native(s, p, c)?)?;
                Ok((json!({}), Some(pos(s, p, 0))))
            }
            "cellSplit" => {
                let (s, p, c) = self.h4_table_addr(at, a)?;
                let r = self.h4_block(s, p, c, at, None, a)?;
                native(self.split_table_cell_into_native(s, p, c, r.0, r.1, int(a, "rows", 1).clamp(1, 64) as u16,
                    int(a, "cols", 2).clamp(1, 32) as u16, true, false)?)?;
                let cell = self.h4_table(s, p, c)?.cell_index_at(r.0, r.1).unwrap_or(0);
                Ok((json!({}), Some(cell_pos(s, p, c, cell))))
            }
            "formula" => {
                let (s, p, c) = self.h4_table_addr(at, a)?;
                let r = self.h4_block(s, p, c, at, None, a)?;
                Ok((native(self.evaluate_table_formula(s, p, c, r.0 as usize, r.1 as usize, text(a, "formula"), true)?)?, None))
            }
            "blockCalc" => self.h4_block_calc(at, to, a),
            "autofill" => self.h4_autofill(at, to, a),
            "numberFormat" => self.h4_number_format(at, to, a),
            "tableMove" => self.h4_table_move(at, to, a),
            "tableSort" => self.h4_table_sort(at, to, a),
            "tableTranspose" => { let (s, p, c) = self.h4_table_addr(at, a)?; native(self.transpose_table_cells_in_place_native(s, p, c)?)?; Ok((json!({}), Some(cell_pos(s, p, c, 0)))) }
            "tableToText" => self.h4_table_to_text(at, a),
            "textToTable" => self.h4_text_to_table(at, to, a),
            "nestedTable" => {
                let at = need(at)?;
                if at.cell_path.is_empty() { return Err(bad("표 칸 안에서 쓰는 기능입니다.")); }
                let (s, p, o) = parts(at);
                native(self.create_table_in_cell_by_path_native(s, p, &path_of(at), o, int(a, "rows", 2).clamp(1, 64) as u16,
                    int(a, "cols", 2).clamp(1, 32) as u16, None, None, true)?)?;
                Ok((json!({}), None))
            }
            "tableStyle" => self.h4_table_style(at, a),
            // 개체
            "picture" => self.h4_picture(at, a),
            "pictureReplace" => {
                let (s, p, c, path) = self.h4_object(at, a)?;
                let (bytes, ext) = read_image(text(a, "file"))?;
                let (w, h) = image_size(&bytes, a);
                native(self.assign_picture_image_native(s, p, &path, c, &bytes, w, h, &ext)?)?;
                Ok((json!({}), None))
            }
            "shape" => self.h4_shape(at, a),
            "objProps" => {
                for (s, p, c) in self.h4_objects(at, a)? { self.h4_object_props(s, p, c, &props(a, "props"))?; }
                Ok((json!({}), None))
            }
            "objFill" => {
                let fill = self.h4_fill(a)?.ok_or_else(|| bad("fill"))?;
                for (s, p, c) in self.h4_objects(at, a)? {
                    let Control::Shape(shape) = self.h4_control(s, p, c)? else { return Err(bad("채울 수 있는 도형이 아닙니다.")); };
                    shape.drawing_mut().ok_or_else(|| bad("채울 수 있는 도형이 아닙니다."))?.fill = fill.clone();
                    self.document.sections[s].raw_stream = None;
                    self.recompose_section(s);
                }
                Ok((json!({}), None))
            }
            "objMove" => self.h4_object_move(at, a),
            "objLock" => {
                for (s, p, c) in self.h4_objects(at, a)? {
                    let on = flag(a, "on");
                    let common = self.h4_common(s, p, c)?;
                    common.locked = on;
                    if on { common.attr |= 1 << 30 } else { common.attr &= !(1u32 << 30) }
                    self.document.sections[s].raw_stream = None;
                }
                Ok((json!({}), None))
            }
            "objOrder" => {
                let (s, p, c, _) = self.h4_object(at, a)?;
                Ok((native(self.change_shape_z_order_native(s, p, c, text(a, "to"))?)?, None))
            }
            "objGroup" => {
                let targets = self.h4_objects(at, a)?;
                let s = targets.first().map(|t| t.0).unwrap_or(0);
                if targets.len() < 2 || targets.iter().any(|t| t.0 != s) { return Err(bad("같은 구역의 개체를 둘 이상 고르세요.")); }
                Ok((native(self.group_shapes_native(s, &targets.iter().map(|t| (t.1, t.2)).collect::<Vec<_>>())?)?, None))
            }
            "objUngroup" => { let (s, p, c, _) = self.h4_object(at, a)?; Ok((native(self.ungroup_shape_native(s, p, c)?)?, None)) }
            "objDelete" => {
                let mut targets = self.h4_objects(at, a)?;
                targets.sort_unstable();
                for (s, p, c) in targets.into_iter().rev() {
                    let pushed = self.h4_pushes_text(s, p, c);
                    native(self.delete_control_native(s, p, c)?)?;
                    if pushed { self.h4_close_wrap(s, p); }
                }
                Ok((json!({}), None))
            }
            "objDuplicate" => {
                let (s, p, c, path) = self.h4_object(at, a)?;
                self.copy_control_native(s, p, &path, c)?;
                let v = native(self.paste_control_native(s, p, 0)?)?;
                Ok((v, None))
            }
            "objCaption" => self.h4_caption(at, a),
            "objTextBox" => self.h4_text_box(at, a),
            "equation" => {
                let (s, p, o) = parts(body(at)?);
                Ok((native(self.insert_equation_native(s, p, o, text(a, "script"), int(a, "fontSize", 1000).max(100) as u32, color(a, "color", 0))?)?, None))
            }
            "chartData" => { let (s, p, c, _) = self.h4_object(at, a)?; Ok((native(self.set_chart_data_native(s, p, c, &props(a, "data"))?)?, None)) }
            // 입력·검토
            "bookmark" => { let (s, p, o) = parts(body(at)?); native(self.add_bookmark_native(s, p, o, text(a, "name"))?)?; Ok((json!({}), None)) }
            "bookmarkDelete" => { let (s, p, c, _) = self.h4_object(at, a)?; native(self.delete_bookmark_native(s, p, c)?)?; Ok((json!({}), None)) }
            "bookmarkRename" => { let (s, p, c, _) = self.h4_object(at, a)?; native(self.rename_bookmark_native(s, p, c, text(a, "name"))?)?; Ok((json!({}), None)) }
            "link" => self.h4_link(at, to, a),
            "linkDelete" => {
                let at = need(at)?;
                self.remove_hyperlink_native(&link_target(at), int(a, "id", 0) as u32)?;
                Ok((json!({}), None))
            }
            "memo" => self.h4_memo(at, to, a),
            "memoReply" => memo(self.insert_memo_reply_json_native(int(a, "id", 0) as u32, &json!({"author": text(a, "author"), "text": text(a, "text")}).to_string())),
            "memoText" => memo(self.set_memo_text(int(a, "id", 0) as u32, text(a, "text"))),
            "memoDelete" => memo(self.remove_memo(int(a, "id", 0) as u32)),
            "memoShape" => {
                // 엔진은 모든 값을 한꺼번에 받는다 — 바꾸지 않은 값은 지금 것으로 채운다.
                let mut now: Value = serde_json::from_str(&self.get_memo_shape_json(0).map_err(|e| bad(e.message))?).unwrap_or(json!({}));
                if let (Some(now), Some(new)) = (now.as_object_mut(), a["props"].as_object()) { now.extend(new.clone()); }
                memo(self.set_memo_shape_json(None, &now.to_string()))
            }
            "ruby" | "overlap" => {
                let (s, p, o) = parts(body(at)?);
                let mut o = o;
                // 고른 글이 있으면 그 글을 대신한다(덧말의 본말, 겹칠 글자).
                if let Some(to) = to.filter(|t| t.cell_path.is_empty() && t.section as usize == s && t.paragraph as usize == p) {
                    let (from, end) = (o.min(to.scalar_offset as usize), o.max(to.scalar_offset as usize));
                    if end > from { self.delete_text_native(s, p, from, end - from)?; }
                    o = from;
                }
                let raw = if name == "ruby" { self.insert_ruby_native(s, p, o, &props(a, "props"))? }
                    else { self.insert_char_overlap_native(s, p, o, &props(a, "props"))? };
                Ok((native(raw)?, Some(pos(s, p, o))))
            }
            "autoNumber" => {
                let at = need(at)?;
                let (kind, _) = number_kind(text(a, "kind"))?;
                self.h4_insert_number(at, kind)?;
                let mut q = at.clone();
                q.scalar_offset += 1;
                Ok((json!({}), Some(q)))
            }
            "form" => self.h4_form(at, a),
            "formSet" => { let (s, p, c, _) = self.h4_object(at, a)?; native(self.set_form_value_native(s, p, c, &props(a, "value"))?)?; Ok((json!({}), None)) }
            "fields" => {
                let values = a.get("values").and_then(Value::as_object).ok_or_else(|| bad("values"))?;
                let mut filled = 0;
                for (k, v) in values { if native(self.set_field_value_by_name(k, v.as_str().unwrap_or(""))?).is_ok() { filled += 1; } }
                Ok((json!({"count": filled}), None))
            }
            "compat" => { self.set_hangul2024_compat(flag(a, "on")); Ok((json!({}), None)) }
            other => Err(bad(format!("unknown op {other}"))),
        }
    }

    /// 화면 표시만 바꾼다(조판 부호·문단 부호·투명 선). 문서 내용이 아니라 기록·저장과 상관없다.
    pub fn hwp4tvos_view(&mut self, paragraph_marks: bool, control_codes: bool, transparent_borders: bool) {
        self.show_paragraph_marks = paragraph_marks;
        self.show_control_codes = control_codes;
        self.show_transparent_borders = transparent_borders;
        self.invalidate_page_tree_cache();
    }

    // ───────────── 자리·공통 ─────────────

    fn h4_sections(&self, at: Option<&Pos>, a: &Value) -> Result<Vec<usize>, HwpError> {
        if flag(a, "all") { return Ok((0..self.document.sections.len()).collect()); }
        let s = need(at)?.section as usize;
        if s < self.document.sections.len() { Ok(vec![s]) } else { Err(bad("section out of range")) }
    }

    /// (구역, 본문 문단, 컨트롤, 바깥 칸 길). 인자 `obj` = {"s","p","c","path"?}.
    fn h4_object(&self, _at: Option<&Pos>, a: &Value) -> Result<(usize, usize, usize, Path), HwpError> {
        let o = a.get("obj").ok_or_else(|| bad("개체를 먼저 고르세요."))?;
        let path = o.get("path").and_then(Value::as_array).map(|list| {
            list.iter().filter_map(|e| {
                let n = |i: usize| e.get(i).and_then(Value::as_u64).map(|v| v as usize);
                Some((n(0)?, n(1)?, n(2)?))
            }).collect::<Path>()
        }).unwrap_or_default();
        Ok((int(o, "s", 0) as usize, int(o, "p", 0) as usize, int(o, "c", 0) as usize, path))
    }

    /// 본문 개체 여럿. `objs` 가 없으면 `obj` 하나.
    fn h4_objects(&self, at: Option<&Pos>, a: &Value) -> Result<Vec<(usize, usize, usize)>, HwpError> {
        let one = |v: &Value| -> Result<(usize, usize, usize), HwpError> {
            let (s, p, c, path) = self.h4_object(at, &json!({"obj": v}))?;
            if path.is_empty() { Ok((s, p, c)) } else { Err(bad("표 칸 안의 개체는 아직 바꿀 수 없습니다.")) }
        };
        match a.get("objs").and_then(Value::as_array) {
            Some(list) if !list.is_empty() => list.iter().map(one).collect(),
            _ => Ok(vec![one(a.get("obj").ok_or_else(|| bad("개체를 먼저 고르세요."))?)?]),
        }
    }

    fn h4_control(&mut self, s: usize, p: usize, c: usize) -> Result<&mut Control, HwpError> {
        self.document.sections.get_mut(s).and_then(|x| x.paragraphs.get_mut(p)).and_then(|x| x.controls.get_mut(c))
            .ok_or_else(|| bad("개체를 찾지 못했습니다."))
    }
    fn h4_control_ref(&self, s: usize, p: usize, c: usize) -> Result<&Control, HwpError> {
        self.document.sections.get(s).and_then(|x| x.paragraphs.get(p)).and_then(|x| x.controls.get(c))
            .ok_or_else(|| bad("개체를 찾지 못했습니다."))
    }
    fn h4_common(&mut self, s: usize, p: usize, c: usize) -> Result<&mut CommonObjAttr, HwpError> {
        common_of(self.h4_control(s, p, c)?).ok_or_else(|| bad("자리를 가진 개체가 아닙니다."))
    }

    fn h4_paragraph(&self, at: &Pos) -> Result<&Paragraph, HwpError> {
        self.resolve_control_para(at.section as usize, at.paragraph as usize, &path_of(at))
    }

    /// 문단 하나를 곧바로 고치고 그 문단만 다시 짠다. 본문·칸·글상자 모두 된다.
    fn h4_edit<R>(&mut self, at: &Pos, edit: impl FnOnce(&mut Paragraph) -> R) -> Result<R, HwpError> {
        let (s, p, _) = parts(at);
        let path = path_of(at);
        if path.is_empty() {
            let para = self.document.sections.get_mut(s).and_then(|x| x.paragraphs.get_mut(p)).ok_or_else(|| bad("paragraph"))?;
            let out = edit(para);
            self.document.sections[s].raw_stream = None;
            self.reflow_paragraph(s, p);
            self.recompose_section(s);
            Ok(out)
        } else {
            let out = edit(self.get_cell_paragraph_mut_by_path(s, p, &path)?);
            self.document.sections[s].raw_stream = None;
            let inner = path[path.len() - 1].2;
            self.reflow_cell_paragraph_by_path(s, p, &path, inner);
            self.recalculate_cell_paragraph_vpos_by_path(s, p, &path, inner, None);
            self.mark_cell_control_dirty(s, p, path[0].0);
            self.mark_section_dirty(s);
            Ok(out)
        }
    }

    /// 고른 범위를 문단별 (자리, 처음, 끝)으로. 본문 여러 문단 또는 같은 칸의 여러 문단.
    /// `to` 가 없으면 캐럿 문단 하나(처음=끝).
    fn h4_spans(&self, at: Option<&Pos>, to: Option<&Pos>) -> Result<Vec<(Pos, usize, usize)>, HwpError> {
        let at = need(at)?;
        let Some(to) = to else { return Ok(vec![(at.clone(), at.scalar_offset as usize, at.scalar_offset as usize)]); };
        let key = |p: &Pos| (p.section, p.paragraph, p.cell_path.last().map_or(0, |e| e.paragraph), p.scalar_offset);
        let (a, b) = if key(at) <= key(to) { (at, to) } else { (to, at) };
        let mut out = Vec::new();
        if a.cell_path.is_empty() && b.cell_path.is_empty() {
            for s in a.section as usize..=b.section as usize {
                let count = self.document.sections.get(s).map_or(0, |x| x.paragraphs.len());
                let first = if s == a.section as usize { a.paragraph as usize } else { 0 };
                let last = if s == b.section as usize { b.paragraph as usize } else { count.saturating_sub(1) };
                for p in first..=last.min(count.saturating_sub(1)) {
                    let len = cp_len(&self.document.sections[s].paragraphs[p]);
                    let from = if (s, p) == (a.section as usize, a.paragraph as usize) { a.scalar_offset as usize } else { 0 };
                    let end = if (s, p) == (b.section as usize, b.paragraph as usize) { b.scalar_offset as usize } else { len };
                    out.push((pos(s, p, from), from.min(len), end.min(len)));
                }
            }
            return Ok(out);
        }
        let same = a.section == b.section && a.paragraph == b.paragraph && a.cell_path.len() == b.cell_path.len()
            && a.cell_path.iter().zip(&b.cell_path).enumerate().all(|(i, (x, y))| {
                x.control == y.control && x.cell == y.cell && (i + 1 == a.cell_path.len() || x.paragraph == y.paragraph)
            });
        if !same {
            // 칸 블록(같은 표의 다른 칸까지) — 고른 칸의 모든 문단.
            let ([e], [f]) = (a.cell_path.as_slice(), b.cell_path.as_slice()) else { return Err(bad("한 표 안에서 고른 칸만 됩니다.")); };
            if e.control != f.control || a.section != b.section || a.paragraph != b.paragraph { return Err(bad("한 표 안에서 고른 칸만 됩니다.")); }
            let (s, p, c) = (a.section as usize, a.paragraph as usize, e.control as usize);
            for i in self.h4_block_cells(s, p, c, Some(a), Some(b), &json!({}))? {
                for (cp, para) in self.h4_table(s, p, c)?.cells[i].paragraphs.iter().enumerate() {
                    let mut q = a.clone();
                    q.cell_path[0].cell = i as u32;
                    q.cell_path[0].paragraph = cp as u32;
                    q.scalar_offset = 0;
                    out.push((q, 0, cp_len(para)));
                }
            }
            return Ok(out);
        }
        let (first, last) = (a.cell_path.last().unwrap().paragraph, b.cell_path.last().unwrap().paragraph);
        for i in first..=last {
            let mut q = a.clone();
            q.cell_path.last_mut().unwrap().paragraph = i;
            let len = cp_len(self.h4_paragraph(&q)?);
            let from = if i == first { a.scalar_offset as usize } else { 0 };
            let end = if i == last { b.scalar_offset as usize } else { len };
            q.scalar_offset = from as u32;
            out.push((q, from.min(len), end.min(len)));
        }
        Ok(out)
    }

    /// 본문에 여러 줄 넣기. 끝난 자리를 돌려준다.
    fn h4_body_text(&mut self, at: &Pos, value: &str) -> Result<Pos, HwpError> {
        let (s, mut p, mut o) = parts(at);
        for (i, line) in value.replace("\r\n", "\n").split('\n').enumerate() {
            if i > 0 { self.split_paragraph_native(s, p, o, None)?; p += 1; o = 0; }
            if !line.is_empty() { self.insert_text_native(s, p, o, line)?; o += line.chars().count(); }
        }
        Ok(pos(s, p, o))
    }

    // ───────────── 쪽 ─────────────

    fn h4_columns(&mut self, at: Option<&Pos>, a: &Value) -> Out {
        let count = int(a, "count", 1).clamp(1, 20) as u16;
        let kind = int(a, "type", 0) as u8;
        let widths: Vec<i64> = a.get("widths").and_then(Value::as_array)
            .map(|w| w.iter().filter_map(Value::as_i64).collect()).unwrap_or_default();
        let same = widths.len() != count as usize || widths.iter().any(|w| *w <= 0);
        let gap = int(a, "spacing", 2268).clamp(0, 30000) as i16;
        for s in self.h4_sections(at, a)? {
            native(self.set_column_def_native(s, count, kind, same, gap)?)?;
            let body_width = {
                let d = &self.document.sections[s].section_def.page_def;
                let area = crate::model::page::PageAreas::from_page_def(d).body_area;
                (area.right - area.left).max(1) as i64
            };
            let line = a.get("line").cloned().unwrap_or(Value::Null);
            'find: for para in self.document.sections[s].paragraphs.iter_mut() {
                for ctrl in para.controls.iter_mut() {
                    let Control::ColumnDef(cd) = ctrl else { continue };
                    cd.separator_type = int(&line, "type", 0).clamp(0, 17) as u8;
                    cd.separator_width = int(&line, "width", 0).clamp(0, 15) as u8;
                    cd.separator_color = color(&line, "color", 0);
                    if !same {
                        // 저장본은 단 너비·간격을 합계 32768 의 비례값으로 적는다.
                        let gaps = gap as i64 * (count as i64 - 1);
                        let unit = 32768.0 / body_width as f64;
                        let share = (body_width - gaps).max(1) as f64 / widths.iter().sum::<i64>() as f64;
                        cd.widths = widths.iter().map(|w| (*w as f64 * share * unit) as i16).collect();
                        cd.gaps = (0..count).map(|i| if i + 1 == count { 0 } else { (gap as f64 * unit) as i16 }).collect();
                        cd.proportional_widths = true;
                    }
                    cd.raw_attr = 0;
                    break 'find;
                }
            }
            self.document.sections[s].raw_stream = None;
            self.reflow_body_paragraphs_in_section(s);
            self.rebuild_section(s);
        }
        Ok((json!({}), None))
    }

    /// 쪽 테두리·배경. gradient/image 가 있으면 채우기를 직접 만들어 그 번호를 쓴다.
    fn h4_page_border(&mut self, at: Option<&Pos>, a: &Value) -> Out {
        let fill = self.h4_fill(a)?;
        for s in self.h4_sections(at, a)? {
            let mut p: Map<String, Value> = a.get("props").and_then(Value::as_object).cloned().unwrap_or_default();
            if let Some(fill) = &fill {
                let mut bf = self.h4_border_fill(self.document.sections[s].section_def.page_border_fill.border_fill_id);
                bf.fill = fill.clone();
                p.insert("borderFillId".into(), json!(self.h4_add_border_fill(bf)));
            }
            self.set_page_border_fill_native(s, &Value::Object(p).to_string())?;
        }
        Ok((json!({}), None))
    }

    fn h4_header_paragraphs(&self, s: usize, header: bool, apply: u8) -> usize {
        let mut n = 0;
        while self.get_hf_paragraph_ref(s, header, apply, n).is_some() { n += 1; }
        n
    }

    /// 머리말·꼬리말·바탕쪽의 글을 통째로 바꾼다. {쪽} {총쪽} {파일} 은 자동으로 바뀌는 칸이 된다.
    fn h4_fill_header(&mut self, s: usize, header: bool, apply: u8, value: &str, para: &str) -> Result<(), HwpError> {
        for i in 0..self.h4_header_paragraphs(s, header, apply) {
            let len = self.get_hf_paragraph_ref(s, header, apply, i).map_or(0, cp_len);
            if len > 0 { self.delete_text_in_header_footer_native(s, header, apply, i, 0, len)?; }
        }
        for (i, line) in value.replace("\r\n", "\n").split('\n').enumerate() {
            if i >= self.h4_header_paragraphs(s, header, apply).max(1) {
                let end = self.get_hf_paragraph_ref(s, header, apply, i - 1).map_or(0, cp_len);
                self.split_paragraph_in_header_footer_native(s, header, apply, i - 1, end, None)?;
            }
            let mut rest = line;
            while !rest.is_empty() {
                let next = ["{쪽}", "{총쪽}", "{파일}"].iter().enumerate()
                    .filter_map(|(k, t)| rest.find(t).map(|at| (at, k as u8 + 1, t.len()))).min();
                let end = self.get_hf_paragraph_ref(s, header, apply, i).map_or(0, cp_len);
                match next {
                    Some((0, kind, len)) => {
                        self.insert_field_in_hf_native(s, header, apply, i, end, kind)?;
                        rest = &rest[len..];
                    }
                    other => {
                        let cut = other.map_or(rest.len(), |n| n.0);
                        self.insert_text_in_header_footer_native(s, header, apply, i, end, &rest[..cut])?;
                        rest = &rest[cut..];
                    }
                }
            }
            if para != "{}" { self.apply_para_format_in_hf_native(s, header, apply, i, para)?; }
        }
        Ok(())
    }

    fn h4_header_text(&mut self, at: Option<&Pos>, a: &Value) -> Out {
        let (header, apply) = (flag(a, "header"), int(a, "apply", 0) as u8);
        for s in self.h4_sections(at, a)? {
            if self.h4_header_paragraphs(s, header, apply) == 0 {
                native(self.create_header_footer_native(s, header, apply)?)?;
            }
            self.h4_fill_header(s, header, apply, text(a, "text"), &props(a, "para"))?;
        }
        Ok((json!({}), None))
    }

    fn h4_note_text(&mut self, s: usize, p: usize, c: usize, value: &str) -> Result<(), HwpError> {
        let (index, len) = match self.h4_control_ref(s, p, c)? {
            Control::Footnote(f) => (0, f.paragraphs.first().map_or(0, cp_len)),
            Control::Endnote(e) => (0, e.paragraphs.first().map_or(0, cp_len)),
            _ => return Err(bad("각주나 미주가 아닙니다.")),
        };
        // 맨 앞의 번호 자리표(한 칸)와 그 뒤 빈칸은 둔다.
        let head = {
            let para = self.get_footnote_paragraph_mut(s, p, c, index)?;
            let numbered = para.controls.iter().any(|x| matches!(x, Control::AutoNumber(_)));
            if numbered { para.text.chars().take_while(|ch| ch.is_whitespace()).count().min(2) } else { 0 }
        };
        if len > head { self.get_footnote_paragraph_mut(s, p, c, index)?.delete_text_at(head, len - head); }
        self.insert_text_in_footnote_native(s, p, c, index, head, &value.replace('\n', " "))?;
        Ok(())
    }

    // ───────────── 글자·문단·스타일 ─────────────

    /// 글자 모양이 같은 토막들 (처음, 끝, 모양 번호).
    fn h4_runs(para: &Paragraph, from: usize, to: usize) -> Vec<(usize, usize, u32)> {
        let mut out: Vec<(usize, usize, u32)> = Vec::new();
        for i in from..to {
            let id = para.char_shape_id_at(i).unwrap_or(0);
            match out.last_mut() { Some(last) if last.2 == id => last.1 = i + 1, _ => out.push((i, i + 1, id)) }
        }
        out
    }

    fn h4_map_shapes(&mut self, at: &Pos, from: usize, to: usize, map: impl Fn(&mut Self, u32) -> u32) -> Result<(), HwpError> {
        let runs = Self::h4_runs(self.h4_paragraph(at)?, from, to);
        let fresh: Vec<(usize, usize, u32)> = runs.into_iter().map(|(a, b, id)| (a, b, map(self, id))).collect();
        if fresh.is_empty() { return Ok(()); }
        self.h4_edit(at, |p| for (a, b, id) in &fresh { p.apply_char_shape_range(*a, *b, *id); })
    }

    /// 직접 준 글자 모양을 걷고 그 문단 스타일의 모양으로 되돌린다.
    fn h4_clear_format(&mut self, at: Option<&Pos>, to: Option<&Pos>) -> Out {
        for (q, from, end) in self.h4_spans(at, to)? {
            let para = self.h4_paragraph(&q)?;
            let id = self.document.doc_info.styles.get(para.style_id as usize).map_or(0, |s| s.char_shape_id as u32);
            let (from, end) = if to.is_none() { (0, cp_len(para)) } else { (from, end) };
            self.h4_map_shapes(&q, from, end, |_, _| id)?;
        }
        Ok((json!({}), None))
    }

    /// 한글·영문 따로: key = fontIds | ratios | spacings | relativeSizes | charOffsets, langs = [0..6].
    fn h4_lang_char(&mut self, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Out {
        let key = text(a, "key").to_string();
        let langs: Vec<usize> = a.get("langs").and_then(Value::as_array)
            .map(|l| l.iter().filter_map(|v| v.as_u64().map(|n| n as usize)).filter(|n| *n < 7).collect()).unwrap_or_default();
        let value = int(a, "value", 0);
        for (q, from, end) in self.h4_spans(at, to)? {
            let (langs, key, name) = (langs.clone(), key.clone(), text(a, "name").to_string());
            self.h4_map_shapes(&q, from, end, move |core, id| {
                let current: Value = serde_json::from_str(&core.build_char_properties_json_by_id(id as u16)).unwrap_or(Value::Null);
                let mut all: Vec<i64> = current.get(&key).and_then(Value::as_array)
                    .map(|x| x.iter().filter_map(Value::as_i64).collect()).unwrap_or_default();
                if all.len() != 7 { return id; }
                for l in &langs {
                    all[*l] = if key == "fontIds" { core.find_or_create_font_id_for_lang(*l, &name).max(0) as i64 } else { value };
                }
                let mods = parse_char_shape_mods(&json!({ key.as_str(): all }).to_string());
                core.document.find_or_create_char_shape(id, &mods)
            })?;
        }
        self.document.doc_info.raw_stream_dirty = true;
        self.rebuild_resolved_styles();
        self.h4_reflow_spans(at, to)?;
        Ok((json!({}), None))
    }

    fn h4_reflow_spans(&mut self, at: Option<&Pos>, to: Option<&Pos>) -> Result<(), HwpError> {
        for (q, _, _) in self.h4_spans(at, to)? { self.h4_edit(&q, |_| ())?; }
        Ok(())
    }

    fn h4_recase(&mut self, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Out {
        for (q, from, end) in self.h4_spans(at, to)? {
            let old = slice(self.h4_paragraph(&q)?, from, end);
            let new = recase(&old, text(a, "mode"));
            // 글자 수가 달라지는 글자(ß 등)는 자리가 밀리므로 그대로 둔다.
            if new != old && new.chars().count() == old.chars().count() {
                self.h4_edit(&q, |p| { p.replace_text_inheriting_char_shapes(from, end - from, &new); })?;
            }
        }
        Ok((json!({}), None))
    }

    /// 한 문단 안의 글 바꾸기(한자 변환·맞춤 바꾸기). 앞 글자 모양을 잇는다.
    fn h4_replace(&mut self, at: Option<&Pos>, a: &Value) -> Out {
        let at = need(at)?;
        let (o, len, new) = (at.scalar_offset as usize, int(a, "length", 0).max(0) as usize, text(a, "text").replace('\n', " "));
        self.h4_edit(at, |p| { p.replace_text_inheriting_char_shapes(o, len, &new); })?;
        let mut q = at.clone();
        q.scalar_offset = (o + new.chars().count()) as u32;
        Ok((json!({}), Some(q)))
    }

    /// 여러 곳을 한 번에 바꾼다(정규식 모두 바꾸기). items = [{"at":위치,"length":n,"text":"…"}], 뒤에서부터.
    fn h4_replace_many(&mut self, a: &Value) -> Out {
        let items = a.get("items").and_then(Value::as_array).ok_or_else(|| bad("items"))?;
        for item in items.iter().rev() {
            let at: Pos = serde_json::from_value(item.get("at").cloned().unwrap_or(Value::Null)).map_err(|e| bad(e.to_string()))?;
            self.h4_replace(Some(&at), item)?;
        }
        Ok((json!({"count": items.len()}), None))
    }

    /// 서식 바꾸기: find 의 값을 모두 가진 글자 모양을 set 으로 고친다(문서 전체).
    fn h4_format_replace(&mut self, a: &Value) -> Out {
        let hits = self.h4_format_runs(a.get("find").unwrap_or(&Value::Null), usize::MAX)?;
        let mods = parse_char_shape_mods(&props(a, "set"));
        for (q, from, end) in &hits {
            let m = mods.clone();
            self.h4_map_shapes(q, *from, *end, move |core, id| core.document.find_or_create_char_shape(id, &m))?;
        }
        self.document.doc_info.raw_stream_dirty = true;
        self.rebuild_resolved_styles();
        for (q, _, _) in &hits { self.h4_edit(q, |_| ())?; }
        Ok((json!({"count": hits.len()}), None))
    }

    fn h4_format_runs(&self, find: &Value, limit: usize) -> Result<Vec<(Pos, usize, usize)>, HwpError> {
        let want = find.as_object().filter(|m| !m.is_empty()).ok_or_else(|| bad("찾을 서식을 고르세요."))?;
        let hit: Vec<bool> = (0..self.document.doc_info.char_shapes.len()).map(|id| {
            let have: Value = serde_json::from_str(&self.build_char_properties_json_by_id(id as u16)).unwrap_or(Value::Null);
            want.iter().all(|(k, v)| match (have.get(k), v) {
                (Some(x), Value::String(w)) => x.as_str().is_some_and(|x| x.eq_ignore_ascii_case(w)),
                (Some(x), w) if w.is_number() => x.as_f64() == w.as_f64(),
                (Some(x), w) => x == w,
                _ => false,
            })
        }).collect();
        let mut out = Vec::new();
        self.h4_each_paragraph(&mut |q, para| {
            if out.len() >= limit { return; }
            for (from, end, id) in Self::h4_runs(para, 0, cp_len(para)) {
                if hit.get(id as usize).copied().unwrap_or(false) {
                    let mut q = q.clone();
                    q.scalar_offset = from as u32;
                    // 이어진 토막은 하나로.
                    if let Some((lq, _, lend)) = out.last_mut() {
                        let l: &Pos = lq;
                        if *lend == from && l.section == q.section && l.paragraph == q.paragraph && l.cell_path == q.cell_path { *lend = end; continue; }
                    }
                    out.push((q, from, end));
                }
            }
        });
        Ok(out)
    }

    /// 본문·칸·글상자의 모든 문단을 문서 순서로.
    fn h4_each_paragraph(&self, visit: &mut dyn FnMut(&Pos, &Paragraph)) {
        fn inner(q: &Pos, para: &Paragraph, depth: usize, visit: &mut dyn FnMut(&Pos, &Paragraph)) {
            visit(q, para);
            if depth > 6 { return; }
            for (c, ctrl) in para.controls.iter().enumerate() {
                let mut go = |cell: usize, list: &[Paragraph]| {
                    for (i, p) in list.iter().enumerate() {
                        let mut r = q.clone();
                        r.scalar_offset = 0;
                        r.cell_path.push(NativeCellPathEntry { control: c as u32, cell: cell as u32, paragraph: i as u32 });
                        inner(&r, p, depth + 1, visit);
                    }
                };
                match ctrl {
                    Control::Table(t) => for (i, cell) in t.cells.iter().enumerate() { go(i, &cell.paragraphs); },
                    Control::Shape(s) => if let Some(tb) = super::helpers::get_textbox_from_shape(s) { go(0, &tb.paragraphs); },
                    _ => {}
                }
            }
        }
        for (s, section) in self.document.sections.iter().enumerate() {
            for (p, para) in section.paragraphs.iter().enumerate() { inner(&pos(s, p, 0), para, 0, visit); }
        }
    }

    fn h4_para_format(&mut self, at: Option<&Pos>, to: Option<&Pos>, p: &Value) -> Result<usize, HwpError> {
        let spans = self.h4_spans(at, to)?;
        let mut p = p.clone();
        // 번호·글머리표를 고르기만 하고 모양을 안 정했으면 문서의 첫 모양(없으면 기본 모양을 만들어)을 쓴다.
        // 모양 번호가 0 이면 머리가 아예 안 그려진다.
        if int(&p, "numberingId", 0) == 0 {
            let id = match text(&p, "headType") {
                "Number" => self.hwp4tvos_ensure_numbering_native(),
                "Bullet" if self.document.doc_info.bullets.is_empty() => self.create_bullet_native(&json!({"char": "●"}).to_string(), None)?,
                "Bullet" => 1,
                _ => 0,
            };
            if id > 0 { p["numberingId"] = json!(id); }
        }
        let raw = p.to_string();
        for (q, _, _) in &spans {
            let (s, pp, _) = parts(q);
            match path_of(q).as_slice() {
                [] => { self.apply_para_format_native(s, pp, &raw)?; }
                [(c, cell, cp)] => { self.apply_para_format_in_cell_native(s, pp, *c, *cell, *cp, &raw)?; }
                _ => return Err(bad("표 안의 표에서는 아직 안 됩니다.")),
            }
        }
        Ok(spans.len())
    }

    /// 문단 첫 글자 장식 — 첫 글자를 어울림 글상자로 뺀다.
    fn h4_drop_cap(&mut self, at: Option<&Pos>, a: &Value) -> Out {
        let (s, p, _) = parts(body(at)?);
        let para = self.h4_paragraph(&pos(s, p, 0))?;
        let first = para.text.chars().next().filter(|c| !c.is_whitespace() && !c.is_control())
            .ok_or_else(|| bad("글자로 시작하는 문단에서 쓰세요."))?;
        let lines = int(a, "lines", 2).clamp(2, 5);
        let size = {
            let v: Value = serde_json::from_str(&self.build_char_properties_json_by_id(para.char_shape_id_at(0).unwrap_or(0) as u16)).unwrap_or(Value::Null);
            int(&v, "fontSize", 1000).max(500)
        };
        let big = size * lines * 16 / 10 - size * 6 / 10;
        self.delete_text_native(s, p, 0, 1)?;
        let v = native(self.create_shape_control_native(s, p, 0, big as u32 + 200, big as u32 + 200, 0, 0, false, "Square", "textbox", false, false, &[])?)?;
        let (pp, c) = (int(&v, "paraIdx", p as i64) as usize, int(&v, "controlIdx", 0) as usize);
        self.set_shape_properties_native(s, pp, c, &json!({"borderWidth": 0, "lineType": 0, "fillType": "none", "textWrap": "Square",
            "vertRelTo": "Para", "horzRelTo": "Para", "vertOffset": 0, "horzOffset": 0,
            "tbMarginLeft": 0, "tbMarginRight": 0, "tbMarginTop": 0, "tbMarginBottom": 0}).to_string())?;
        self.insert_text_in_cell_native(s, pp, c, 0, 0, 0, &first.to_string())?;
        self.apply_char_format_in_cell_native(s, pp, c, 0, 0, 0, 1, &json!({"fontSize": big, "bold": true}).to_string())?;
        self.apply_para_format_in_cell_native(s, pp, c, 0, 0, &json!({"alignment": "center", "lineSpacing": 100, "lineSpacingType": "Percent"}).to_string())?;
        Ok((v, Some(pos(s, pp, 0))))
    }

    fn h4_style_apply(&mut self, at: Option<&Pos>, to: Option<&Pos>, id: usize) -> Out {
        let style = self.document.doc_info.styles.get(id).cloned().ok_or_else(|| bad("style"))?;
        for (q, from, end) in self.h4_spans(at, to)? {
            let (s, p, _) = parts(&q);
            if style.style_type == 1 && end > from {
                self.h4_map_shapes(&q, from, end, |_, _| style.char_shape_id as u32)?;
                continue;
            }
            match path_of(&q).as_slice() {
                [] => { self.apply_style_native(s, p, id)?; }
                [(c, cell, cp)] => { self.apply_cell_style_native(s, p, *c, *cell, *cp, id)?; }
                _ => return Err(bad("표 안의 표에서는 아직 안 됩니다.")),
            }
        }
        Ok((json!({}), None))
    }

    fn h4_style_create(&mut self, at: Option<&Pos>, a: &Value) -> Out {
        let name = text(a, "name").trim().to_string();
        if name.is_empty() { return Err(bad("스타일 이름을 적으세요.")); }
        if self.document.doc_info.styles.iter().any(|s| s.local_name == name) { return Err(bad("같은 이름의 스타일이 있습니다.")); }
        let id = self.document.doc_info.styles.len();
        if id > 254 { return Err(bad("스타일을 더 만들 수 없습니다.")); }
        let (char_shape_id, para_shape_id) = {
            let at = need(at)?;
            let para = self.h4_paragraph(at)?;
            let o = (at.scalar_offset as usize).min(cp_len(para).saturating_sub(1));
            (para.char_shape_id_at(o).unwrap_or(0) as u16, para.para_shape_id)
        };
        self.document.doc_info.styles.push(Style {
            raw_data: None, local_name: name.clone(), english_name: text(a, "englishName").into(),
            style_type: int(a, "type", 0).clamp(0, 1) as u8, next_style_id: int(a, "next", id as i64).clamp(0, 254) as u8,
            lang_id: 1042, para_shape_id, char_shape_id, lock_form: false,
        });
        self.document.doc_info.raw_stream_dirty = true;
        self.rebuild_resolved_styles();
        Ok((json!({"id": id}), None))
    }

    /// 이름·다음 스타일·모양을 고치고, 그 스타일을 쓰는 문단에 옮긴다. `fromCaret` 이면 캐럿 자리 모양으로.
    fn h4_style_update(&mut self, at: Option<&Pos>, a: &Value) -> Out {
        let id = int(a, "id", 0) as usize;
        let old = self.document.doc_info.styles.get(id).cloned().ok_or_else(|| bad("style"))?;
        let mut new = old.clone();
        new.raw_data = None;
        if !text(a, "name").trim().is_empty() { new.local_name = text(a, "name").trim().into(); }
        if a.get("next").is_some() { new.next_style_id = int(a, "next", 0).clamp(0, 254) as u8; }
        if flag(a, "fromCaret") {
            let at = need(at)?;
            let para = self.h4_paragraph(at)?;
            let o = (at.scalar_offset as usize).min(cp_len(para).saturating_sub(1));
            new.char_shape_id = para.char_shape_id_at(o).unwrap_or(0) as u16;
            new.para_shape_id = para.para_shape_id;
        }
        let chars = props(a, "char");
        if chars != "{}" {
            let mut mods = parse_char_shape_mods(&chars);
            if json_has_border_keys(&chars) { mods.border_fill_id = Some(self.create_border_fill_from_json(&chars)); }
            new.char_shape_id = self.document.find_or_create_char_shape(new.char_shape_id as u32, &mods) as u16;
        }
        let paras = props(a, "para");
        if paras != "{}" {
            let mut mods = parse_para_shape_mods(&paras);
            if json_has_tab_keys(&paras) {
                let base = self.document.doc_info.para_shapes.get(new.para_shape_id as usize).map_or(0, |p| p.tab_def_id);
                let tab = build_tab_def_from_json(&paras, base, &self.document.doc_info.tab_defs);
                mods.tab_def_id = Some(self.document.find_or_create_tab_def(tab));
            }
            if json_has_border_keys(&paras) { mods.border_fill_id = Some(self.create_border_fill_from_json(&paras)); }
            if let Some(b) = parse_json_i16_array(&paras, "borderSpacing", 4) { mods.border_spacing = Some([b[0], b[1], b[2], b[3]]); }
            new.para_shape_id = self.document.find_or_create_para_shape(new.para_shape_id, &mods);
        }
        self.document.doc_info.styles[id] = new.clone();
        self.document.doc_info.raw_stream_dirty = true;
        self.rebuild_resolved_styles();
        let mut targets = Vec::new();
        self.h4_each_paragraph(&mut |q, p| if p.style_id as usize == id { targets.push(q.clone()) });
        for q in &targets {
            self.h4_edit(q, |p| {
                if old.style_type == 0 && p.para_shape_id == old.para_shape_id { p.para_shape_id = new.para_shape_id; }
                p.replace_style_char_shape_preserving_overrides(old.char_shape_id as u32, new.char_shape_id as u32);
            })?;
        }
        Ok((json!({"count": targets.len()}), None))
    }

    /// 스타일 지우기 — 쓰던 문단은 바탕글(0)로. 뒤 번호는 하나씩 당긴다.
    fn h4_style_delete(&mut self, id: usize) -> Out {
        if id == 0 { return Err(bad("바탕글은 지울 수 없습니다.")); }
        if id >= self.document.doc_info.styles.len() { return Err(bad("style")); }
        let remap = |old: u16| -> u16 { if old as usize == id { 0 } else if old as usize > id { old - 1 } else { old } };
        for section in &mut self.document.sections {
            let fix = |list: &mut [Paragraph]| {
                crate::model::identity::walk::walk(list, |node| {
                    match node {
                        crate::model::identity::walk::Node::Paragraph(p) => p.style_id = remap(p.style_id as u16) as u8,
                        crate::model::identity::walk::Node::Control(Control::Ruby(r)) => r.style_id_ref = remap(r.style_id_ref),
                        _ => {}
                    }
                    Ok(())
                }).expect("style walk is infallible");
            };
            fix(&mut section.paragraphs);
            for master in &mut section.section_def.master_pages { fix(&mut master.paragraphs); }
            section.raw_stream = None;
        }
        self.document.doc_info.styles.remove(id);
        for s in &mut self.document.doc_info.styles {
            let next = remap(s.next_style_id as u16) as u8;
            if next != s.next_style_id { s.next_style_id = next; s.raw_data = None; }
        }
        self.document.doc_info.raw_stream_dirty = true;
        self.rebuild_resolved_styles();
        for s in 0..self.document.sections.len() { self.rebuild_section(s); }
        Ok((json!({}), None))
    }

    // ───────────── 표 ─────────────

    /// 표 주소 — `obj` 가 있으면 그것, 없으면 캐럿이 든 칸의 표.
    fn h4_table_addr(&self, at: Option<&Pos>, a: &Value) -> Result<(usize, usize, usize), HwpError> {
        let (s, p, c) = if a.get("obj").is_some() {
            self.h4_objects(at, &json!({"obj": a["obj"]}))?[0]
        } else {
            let at = need(at)?;
            match at.cell_path.as_slice() {
                [e] => (at.section as usize, at.paragraph as usize, e.control as usize),
                [] => return Err(bad("표 칸 안에서 쓰는 기능입니다.")),
                _ => return Err(bad("표 안의 표에서는 아직 안 됩니다.")),
            }
        };
        self.h4_table(s, p, c)?;
        Ok((s, p, c))
    }

    fn h4_table(&self, s: usize, p: usize, c: usize) -> Result<&Table, HwpError> {
        match self.h4_control_ref(s, p, c)? { Control::Table(t) => Ok(t), _ => Err(bad("표가 아닙니다.")) }
    }

    /// 칸 블록이 덮는 줄·칸 범위. 합친 칸이 걸치면 그 칸을 다 덮을 때까지 넓힌다. `whole` 이면 표 전체.
    fn h4_block(&self, s: usize, p: usize, c: usize, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Result<Rect, HwpError> {
        let table = self.h4_table(s, p, c)?;
        if flag(a, "whole") || a.get("obj").is_some() {
            return Ok((0, 0, table.row_count.saturating_sub(1), table.col_count.saturating_sub(1)));
        }
        let mut rect: Option<Rect> = None;
        for q in [at, to].into_iter().flatten() {
            let [e] = q.cell_path.as_slice() else { continue };
            if (q.section as usize, q.paragraph as usize, e.control as usize) != (s, p, c) { continue; }
            let Some(x) = table.cells.get(e.cell as usize) else { continue };
            rect = Some(cover(rect.unwrap_or((x.row, x.col, x.row, x.col)), x));
        }
        let mut rect = rect.ok_or_else(|| bad("표 칸 안에서 쓰는 기능입니다."))?;
        loop {
            let next = table.cells.iter().filter(|x| touches(rect, x)).fold(rect, cover);
            if next == rect { return Ok(rect); }
            rect = next;
        }
    }

    fn h4_block_cells(&self, s: usize, p: usize, c: usize, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Result<Vec<usize>, HwpError> {
        let r = self.h4_block(s, p, c, at, to, a)?;
        Ok(self.h4_table(s, p, c)?.cells.iter().enumerate().filter(|(_, x)| touches(r, x)).map(|(i, _)| i).collect())
    }

    fn h4_border_fill(&self, id: u16) -> BorderFill {
        self.document.doc_info.border_fills.get((id as usize).wrapping_sub(1)).cloned().unwrap_or_default()
    }

    fn h4_add_border_fill(&mut self, mut bf: BorderFill) -> u16 {
        bf.raw_data = None;
        if let Some(i) = self.document.doc_info.border_fills.iter().position(|x| border_fills_equal(x, &bf)) { return i as u16 + 1; }
        self.document.doc_info.border_fills.push(bf);
        self.document.doc_info.raw_stream_dirty = true;
        self.rebuild_resolved_styles();
        self.document.doc_info.border_fills.len() as u16
    }

    /// 칸들의 테두리·채우기를 고친다. 같은 모양은 번호를 나눠 쓴다.
    fn h4_restyle_cells(&mut self, s: usize, p: usize, c: usize, edit: impl Fn(&Cell, &mut BorderFill) -> bool) -> Result<(), HwpError> {
        let mut fresh = Vec::new();
        for (i, cell) in self.h4_table(s, p, c)?.cells.iter().enumerate() {
            let mut bf = self.h4_border_fill(cell.border_fill_id);
            if edit(cell, &mut bf) { fresh.push((i, bf)); }
        }
        let mut ids = Vec::with_capacity(fresh.len());
        for (i, bf) in fresh { ids.push((i, self.h4_add_border_fill(bf))); }
        let table = self.get_table_mut(s, p, c)?;
        for (i, id) in ids { table.cells[i].border_fill_id = id; }
        self.document.sections[s].raw_stream = None;
        self.mark_cell_control_dirty(s, p, c);
        self.recompose_section(s);
        Ok(())
    }

    /// which: all outer inner innerH innerV top bottom left right. 맞닿은 이웃 칸의 같은 변도 함께 바꾼다.
    fn h4_cell_border(&mut self, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Out {
        let (s, p, c) = self.h4_table_addr(at, a)?;
        let r = self.h4_block(s, p, c, at, to, a)?;
        let which = text(a, "which").to_string();
        let line = BorderLine {
            line_type: u8_to_border_line_type(int(a, "type", 1).clamp(0, 17) as u8),
            width: int(a, "width", 1).clamp(0, 15) as u8,
            color: color(a, "color", 0),
        };
        let on = |edge: &str, outer: bool| -> bool {
            match which.as_str() {
                "all" => true,
                "outer" => outer,
                "inner" => !outer,
                "innerH" => !outer && (edge == "top" || edge == "bottom"),
                "innerV" => !outer && (edge == "left" || edge == "right"),
                side => outer && side == edge,
            }
        };
        self.h4_restyle_cells(s, p, c, |x, bf| {
            let (r2, c2) = end_of(x);
            let mut hit = false;
            let mut set = |i: usize, yes: bool| if yes { bf.borders[i] = line; hit = true; };
            if touches(r, x) {
                set(0, on("left", x.col == r.1));
                set(1, on("right", c2 == r.3));
                set(2, on("top", x.row == r.0));
                set(3, on("bottom", r2 == r.2));
            } else {
                let rows = x.row <= r.2 && r2 >= r.0;
                let cols = x.col <= r.3 && c2 >= r.1;
                set(1, rows && c2 + 1 == r.1 && on("left", true));
                set(0, rows && x.col == r.3 + 1 && on("right", true));
                set(3, cols && r2 + 1 == r.0 && on("top", true));
                set(2, cols && x.row == r.2 + 1 && on("bottom", true));
            }
            hit
        })?;
        Ok((json!({}), None))
    }

    /// 채우기 — color(단색, pattern 무늬) · gradient · file(그림) · none.
    fn h4_fill(&mut self, a: &Value) -> Result<Option<Fill>, HwpError> {
        let alpha = (int(a, "alpha", 0).clamp(0, 100) * 255 / 100) as u8;
        if flag(a, "clearFill") { return Ok(Some(Fill::default())); }
        if let Some(g) = a.get("gradient").filter(|g| g.is_object()) {
            let colors: Vec<u32> = g.get("colors").and_then(Value::as_array)
                .map(|l| l.iter().filter_map(|v| v.as_str().and_then(css_color_to_bgr)).collect()).unwrap_or_default();
            if colors.len() < 2 { return Err(bad("색을 둘 이상 고르세요.")); }
            return Ok(Some(Fill {
                fill_type: FillType::Gradient,
                gradient: Some(GradientFill {
                    gradient_type: int(g, "type", 1) as i16, angle: int(g, "angle", 0) as i16, center_x: 50, center_y: 50,
                    blur: 100, step_center: 50, colors, positions: Vec::new(),
                }),
                alpha, ..Default::default()
            }));
        }
        if !text(a, "file").is_empty() {
            let (bytes, ext) = read_image(text(a, "file"))?;
            let id = self.register_embedded_bin_data(&bytes, &ext);
            return Ok(Some(Fill {
                fill_type: FillType::Image,
                image: Some(ImageFill { fill_mode: match text(a, "mode") { "tile" => ImageFillMode::TileAll, "center" => ImageFillMode::Center, _ => ImageFillMode::FitToSize },
                    bin_data_id: id, ..Default::default() }),
                alpha, ..Default::default()
            }));
        }
        if a.get("color").is_some() {
            return Ok(Some(Fill {
                fill_type: FillType::Solid,
                solid: Some(crate::model::style::SolidFill { background_color: color(a, "color", 0xFFFFFF), pattern_color: color(a, "patternColor", 0),
                    pattern_type: int(a, "pattern", -1) as i32 }),
                alpha, ..Default::default()
            }));
        }
        Ok(None)
    }

    fn h4_cell_fill(&mut self, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Out {
        let (s, p, c) = self.h4_table_addr(at, a)?;
        let r = self.h4_block(s, p, c, at, to, a)?;
        let fill = self.h4_fill(a)?.ok_or_else(|| bad("fill"))?;
        self.h4_restyle_cells(s, p, c, |x, bf| { if touches(r, x) { bf.fill = fill.clone(); true } else { false } })?;
        Ok((json!({}), None))
    }

    fn h4_cell_diagonal(&mut self, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Out {
        let (s, p, c) = self.h4_table_addr(at, a)?;
        for i in self.h4_block_cells(s, p, c, at, to, a)? {
            let id = self.h4_table(s, p, c)?.cells[i].border_fill_id;
            let mut v: Map<String, Value> = a.get("props").and_then(Value::as_object).cloned().unwrap_or_default();
            v.insert("borderFillId".into(), json!(id));
            let fresh = self.create_border_fill_from_json(&Value::Object(v).to_string());
            self.get_table_mut(s, p, c)?.cells[i].border_fill_id = fresh;
        }
        self.document.sections[s].raw_stream = None;
        self.mark_cell_control_dirty(s, p, c);
        self.recompose_section(s);
        Ok((json!({}), None))
    }

    /// 블록이 덮는 줄·칸 전체의 크기를 dw·dh(HWPUNIT) 만큼 바꾼다. 합친 칸도 덮는 만큼 늘린다.
    fn h4_cell_resize(&mut self, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Out {
        let (s, p, c) = self.h4_table_addr(at, a)?;
        let r = self.h4_block(s, p, c, at, to, a)?;
        let (dw, dh) = (int(a, "dw", 0), int(a, "dh", 0));
        const MIN: i64 = 283; // 약 1mm
        let changes: Vec<Value> = self.h4_table(s, p, c)?.cells.iter().enumerate().filter_map(|(i, x)| {
            let (r2, c2) = end_of(x);
            let cols = (x.col.max(r.1)..=c2.min(r.3)).count() as i64;
            let rows = (x.row.max(r.0)..=r2.min(r.2)).count() as i64;
            let w = if dw != 0 { (dw * cols).max(MIN - x.width as i64) } else { 0 };
            let h = if dh != 0 { (dh * rows).max(MIN - x.height as i64) } else { 0 };
            (w != 0 || h != 0).then(|| json!({"cellIdx": i, "widthDelta": w, "heightDelta": h}))
        }).collect();
        if !changes.is_empty() { native(self.resize_table_cells_native(s, p, c, &Value::Array(changes).to_string())?)?; }
        Ok((json!({}), None))
    }

    fn h4_cell_text(cell: &Cell) -> String {
        cell.paragraphs.iter().map(|p| p.text.as_str()).collect::<Vec<_>>().join("\n")
    }

    /// 칸의 글을 바꾼다. 첫 문단 모양을 잇고, 개체가 든 칸은 건드리지 않는다.
    fn h4_set_cell(&mut self, s: usize, p: usize, c: usize, i: usize, value: &str) -> Result<(), HwpError> {
        {
            let cell = self.get_table_mut(s, p, c)?.cells.get_mut(i).ok_or_else(|| bad("cell"))?;
            if cell.paragraphs.iter().any(|x| !x.controls.is_empty()) { return Err(bad("그림이나 필드가 든 칸은 채울 수 없습니다.")); }
            cell.paragraphs.truncate(1);
        }
        let v = value.replace('\n', " ");
        self.h4_edit(&cell_pos(s, p, c, i), |x| { let n = cp_len(x); x.replace_text_inheriting_char_shapes(0, n, &v); })
    }

    /// 블록 계산(합·평균·곱) — 결과는 블록 바로 아래(없으면 오른쪽) 빈칸에, 그것도 없으면 값만 돌려준다.
    fn h4_block_calc(&mut self, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Out {
        let (s, p, c) = self.h4_table_addr(at, a)?;
        let r = self.h4_block(s, p, c, at, to, a)?;
        let table = self.h4_table(s, p, c)?;
        let values: Vec<f64> = table.cells.iter().filter(|x| touches(r, x)).filter_map(|x| number_of(&Self::h4_cell_text(x))).collect();
        if values.is_empty() { return Err(bad("고른 칸에 수가 없습니다.")); }
        let result = match text(a, "kind") {
            "avg" => values.iter().sum::<f64>() / values.len() as f64,
            "product" => values.iter().product(),
            _ => values.iter().sum(),
        };
        let shown = trim_number(result);
        let empty = |row: u16, col: u16| table.cell_index_at(row, col).filter(|i| Self::h4_cell_text(&table.cells[*i]).trim().is_empty() && table.cells[*i].paragraphs.iter().all(|x| x.controls.is_empty()));
        let target = if flag(a, "write") {
            table.cells.iter().enumerate().filter(|(_, x)| touches(r, x) && Self::h4_cell_text(x).trim().is_empty() && x.paragraphs.iter().all(|y| y.controls.is_empty())).map(|(i, _)| i).last()
                .or_else(|| if r.2 + 1 < table.row_count { empty(r.2 + 1, r.3) } else { None })
                .or_else(|| if r.3 + 1 < table.col_count { empty(r.2, r.3 + 1) } else { None })
        } else { None };
        if let Some(i) = target { self.h4_set_cell(s, p, c, i, &grouped(&shown))?; }
        Ok((json!({"value": shown, "count": values.len(), "written": target.is_some()}), target.map(|i| cell_pos(s, p, c, i))))
    }

    fn h4_autofill(&mut self, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Out {
        let (s, p, c) = self.h4_table_addr(at, a)?;
        let r = self.h4_block(s, p, c, at, to, a)?;
        let table = self.h4_table(s, p, c)?;
        let down = r.2 > r.0; // 한 줄만 골랐으면 옆으로, 아니면 아래로
        let lines: Vec<Vec<usize>> = if down {
            (r.1..=r.3).map(|col| (r.0..=r.2).filter_map(|row| table.cell_index_at(row, col)).collect()).collect()
        } else {
            vec![(r.1..=r.3).filter_map(|col| table.cell_index_at(r.0, col)).collect()]
        };
        let mut plan = Vec::new();
        for mut line in lines {
            line.dedup();
            let seed: Vec<String> = line.iter().map(|i| Self::h4_cell_text(&table.cells[*i])).take_while(|t| !t.trim().is_empty()).collect();
            if seed.is_empty() || seed.len() == line.len() { continue; }
            plan.extend(line[seed.len()..].iter().copied().zip(fill_series(&seed, line.len() - seed.len())));
        }
        if plan.is_empty() { return Err(bad("앞 칸에 값을 넣고 채울 빈칸까지 함께 고르세요.")); }
        let count = plan.len();
        for (i, v) in plan { self.h4_set_cell(s, p, c, i, &v)?; }
        Ok((json!({"count": count}), None))
    }

    /// 숫자 서식: comma · plain · percent · won · decimals(places).
    fn h4_number_format(&mut self, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Out {
        let (s, p, c) = self.h4_table_addr(at, a)?;
        let mut count = 0;
        for i in self.h4_block_cells(s, p, c, at, to, a)? {
            let old = Self::h4_cell_text(&self.h4_table(s, p, c)?.cells[i]);
            let Some(v) = number_of(&old) else { continue };
            let new = match text(a, "format") {
                "plain" => trim_number(v),
                "percent" => if old.contains('%') { old.trim().to_string() } else { format!("{}%", trim_number(v * 100.0)) },
                "won" => format!("₩{}", grouped(&trim_number(v))),
                "decimals" => grouped(&format!("{:.*}", int(a, "places", 2).clamp(0, 6) as usize, v)),
                _ => grouped(&trim_number(v)),
            };
            if new != old { self.h4_set_cell(s, p, c, i, &new)?; count += 1; }
        }
        Ok((json!({"count": count}), None))
    }

    /// 줄(칸)을 새 차례로 놓는다. order[새 자리] = 옛 자리. 합친 칸이 있으면 거부한다.
    fn h4_reorder(&mut self, s: usize, p: usize, c: usize, rows: bool, order: &[u16]) -> Result<(), HwpError> {
        let table = self.get_table_mut(s, p, c)?;
        if table.cells.iter().any(|x| x.row_span > 1 || x.col_span > 1) { return Err(bad("합친 칸이 있는 표는 줄·칸을 옮길 수 없습니다.")); }
        let mut place = vec![0u16; order.len()];
        for (new, old) in order.iter().enumerate() { place[*old as usize] = new as u16; }
        for x in table.cells.iter_mut() {
            if rows { x.row = place[x.row as usize]; } else { x.col = place[x.col as usize]; }
        }
        table.cells.sort_by_key(|x| (x.row, x.col));
        table.rebuild_grid();
        table.update_ctrl_dimensions();
        self.document.sections[s].raw_stream = None;
        self.mark_cell_control_dirty(s, p, c);
        self.recompose_section(s);
        Ok(())
    }

    fn h4_table_move(&mut self, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Out {
        let (s, p, c) = self.h4_table_addr(at, a)?;
        let r = self.h4_block(s, p, c, at, to, a)?;
        let table = self.h4_table(s, p, c)?;
        let rows = text(a, "axis") != "col";
        let forward = int(a, "delta", 1) > 0;
        let (first, last, count) = if rows { (r.0, r.2, table.row_count) } else { (r.1, r.3, table.col_count) };
        if (forward && last + 1 >= count) || (!forward && first == 0) { return Err(bad("더 옮길 자리가 없습니다.")); }
        let mut order: Vec<u16> = (0..count).collect();
        if forward { order[first as usize..=last as usize + 1].rotate_right(1) } else { order[first as usize - 1..=last as usize].rotate_left(1) }
        self.h4_reorder(s, p, c, rows, &order)?;
        let step = |v: u16| if forward { v + 1 } else { v - 1 };
        let (row, col) = if rows { (step(r.0), r.1) } else { (r.0, step(r.1)) };
        let i = self.h4_table(s, p, c)?.cell_index_at(row, col).unwrap_or(0);
        Ok((json!({}), Some(cell_pos(s, p, c, i))))
    }

    /// 캐럿 칸(열) 값으로 줄 정렬. 수가 먼저, 수끼리는 크기로, 글은 가나다로. 빈칸은 늘 뒤로.
    fn h4_table_sort(&mut self, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Out {
        let (s, p, c) = self.h4_table_addr(at, a)?;
        let r = self.h4_block(s, p, c, at, to, a)?;
        let table = self.h4_table(s, p, c)?;
        let (first, last) = if r.0 == r.2 { (if flag(a, "header") { 1 } else { 0 }, table.row_count.saturating_sub(1)) } else { (r.0, r.2) };
        if first >= last { return Err(bad("정렬할 줄이 둘 이상이어야 합니다.")); }
        let key = |row: u16| table.cell_at(row, r.1).map(Self::h4_cell_text).unwrap_or_default().trim().to_string();
        let mut rows: Vec<(u16, String, Option<f64>)> = (first..=last).map(|x| { let k = key(x); let n = number_of(&k); (x, k, n) }).collect();
        let desc = flag(a, "desc");
        rows.sort_by(|x, y| {
            use std::cmp::Ordering::*;
            match (x.1.is_empty(), y.1.is_empty()) { (true, true) => return Equal, (true, false) => return Greater, (false, true) => return Less, _ => {} }
            let o = match (x.2, y.2) {
                (Some(m), Some(n)) => m.partial_cmp(&n).unwrap_or(Equal),
                (Some(_), None) => Less,
                (None, Some(_)) => Greater,
                _ => x.1.cmp(&y.1),
            };
            if desc { o.reverse() } else { o }
        });
        let mut order: Vec<u16> = (0..table.row_count).collect();
        for (i, row) in rows.iter().enumerate() { order[first as usize + i] = row.0; }
        self.h4_reorder(s, p, c, true, &order)?;
        let i = self.h4_table(s, p, c)?.cell_index_at(first, r.1).unwrap_or(0);
        Ok((json!({"count": rows.len()}), Some(cell_pos(s, p, c, i))))
    }

    fn h4_table_to_text(&mut self, at: Option<&Pos>, a: &Value) -> Out {
        let (s, p, c) = self.h4_table_addr(at, a)?;
        let sep = match text(a, "separator") { "comma" => ",", "space" => " ", "line" => "\n", _ => "\t" };
        let table = self.h4_table(s, p, c)?;
        if table.cells.iter().any(|x| x.paragraphs.iter().any(|y| y.controls.iter().any(|z| object_kind(z).is_some()))) {
            return Err(bad("그림이나 표가 든 표는 글로 바꿀 수 없습니다."));
        }
        let mut lines = vec![Vec::new(); table.row_count as usize];
        for x in &table.cells { if let Some(l) = lines.get_mut(x.row as usize) { l.push(Self::h4_cell_text(x).replace('\n', " ")); } }
        let value = lines.iter().map(|l| l.join(sep)).collect::<Vec<_>>().join("\n");
        native(self.delete_table_control_native(s, p, c)?)?;
        let len = cp_len(self.h4_paragraph(&pos(s, p, 0))?);
        let start = if len > 0 { self.split_paragraph_native(s, p, len, None)?; pos(s, p + 1, 0) } else { pos(s, p, 0) };
        let end = self.h4_body_text(&start, &value)?;
        Ok((json!({"rows": lines.len()}), Some(end)))
    }

    fn h4_text_to_table(&mut self, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Out {
        let spans = self.h4_spans(Some(body(at)?), to)?;
        let (s, first, _) = parts(&spans[0].0);
        if spans.iter().any(|x| x.0.section as usize != s) { return Err(bad("한 구역 안에서 고르세요.")); }
        let paras: Vec<&Paragraph> = spans.iter().map(|x| self.h4_paragraph(&x.0)).collect::<Result<_, _>>()?;
        if paras.iter().any(|p| p.controls.iter().any(|x| object_kind(x).is_some() || matches!(x, Control::SectionDef(_) | Control::ColumnDef(_)) && spans.len() > 1 && !std::ptr::eq(*p, paras[0]))) {
            return Err(bad("표나 그림이 섞인 글은 표로 바꿀 수 없습니다."));
        }
        let lines: Vec<String> = paras.iter().map(|p| p.text.clone()).collect();
        let sep = match text(a, "separator") {
            "comma" => ',', "space" => ' ', "tab" => '\t',
            _ => if lines.iter().any(|l| l.contains('\t')) { '\t' } else if lines.iter().any(|l| l.contains(',')) { ',' } else { ' ' },
        };
        let grid: Vec<Vec<String>> = lines.iter().map(|l| l.split(sep).map(|x| x.trim().to_string()).collect()).collect();
        let cols = grid.iter().map(Vec::len).max().unwrap_or(1).clamp(1, 32);
        if grid.len() > 200 { return Err(bad("한 번에 200줄까지 바꿀 수 있습니다.")); }
        let last = first + spans.len() - 1;
        let end = cp_len(paras[paras.len() - 1]);
        self.delete_range_native(s, first, 0, last, end, None)?;
        let v = native(self.create_table_native(s, first, 0, grid.len() as u16, cols as u16)?)?;
        let (p, c) = (int(&v, "paraIdx", first as i64) as usize, int(&v, "controlIdx", 0) as usize);
        for (row, line) in grid.iter().enumerate() {
            for (col, value) in line.iter().take(cols).enumerate() {
                if value.is_empty() { continue; }
                if let Some(i) = self.h4_table(s, p, c)?.cell_index_at(row as u16, col as u16) { self.h4_set_cell(s, p, c, i, value)?; }
            }
        }
        Ok((json!({"rows": grid.len(), "cols": cols}), Some(cell_pos(s, p, c, 0))))
    }

    /// 표 마당 — 제목 줄 색, 줄무늬, 바깥 테두리를 한 번에.
    fn h4_table_style(&mut self, at: Option<&Pos>, a: &Value) -> Out {
        let (s, p, c) = self.h4_table_addr(at, a)?;
        let solid = |v: &str| Fill { fill_type: FillType::Solid,
            solid: Some(crate::model::style::SolidFill { background_color: css_color_to_bgr(v).unwrap_or(0xFFFFFF), pattern_color: 0, pattern_type: -1 }), ..Default::default() };
        let line = |t: i64, w: i64, v: &str| BorderLine { line_type: u8_to_border_line_type(t as u8), width: w as u8, color: css_color_to_bgr(v).unwrap_or(0) };
        let (rows, cols) = { let t = self.h4_table(s, p, c)?; (t.row_count, t.col_count) };
        let edge = text(a, "line").to_string();
        let (head, band) = (text(a, "head").to_string(), text(a, "band").to_string());
        let open = flag(a, "open"); // 좌우 바깥 선 없음
        self.h4_restyle_cells(s, p, c, |x, bf| {
            let (r2, c2) = end_of(x);
            let (thin, thick) = (line(1, int(a, "inner", 1), &edge), line(1, int(a, "outer", 6), &edge));
            let side = if open { line(0, 0, &edge) } else { thick };
            bf.borders = [if x.col == 0 { side } else { thin }, if c2 + 1 >= cols { side } else { thin },
                          if x.row == 0 { thick } else { thin }, if r2 + 1 >= rows { thick } else { thin }];
            bf.fill = if x.row == 0 && !head.is_empty() { solid(&head) }
                else if x.row % 2 == 0 && x.row > 0 && !band.is_empty() { solid(&band) } else { Fill::default() };
            true
        })?;
        let heads: Vec<(usize, usize)> = self.h4_table(s, p, c)?.cells.iter().enumerate().filter(|(_, x)| x.row == 0).map(|(i, x)| (i, x.paragraphs.len())).collect();
        if !head.is_empty() {
            let ink = if text(a, "headText").is_empty() { "#000000" } else { text(a, "headText") };
            for (i, n) in heads { for cp in 0..n {
                let len = self.h4_table(s, p, c)?.cells[i].paragraphs.get(cp).map_or(0, cp_len);
                if len > 0 { self.apply_char_format_in_cell_native(s, p, c, i, cp, 0, len, &json!({"bold": true, "textColor": ink}).to_string())?; }
            } }
        }
        Ok((json!({}), None))
    }

    // ───────────── 개체 ─────────────

    fn h4_picture(&mut self, at: Option<&Pos>, a: &Value) -> Out {
        let at = need(at)?;
        let (s, p, o) = parts(at);
        let (bytes, ext) = read_image(text(a, "file"))?;
        let (pw, ph) = image_size(&bytes, a);
        // 96dpi 기준 크기에서 본문 너비·높이를 넘으면 비율을 지켜 줄인다.
        let area = { let d = &self.document.sections.get(s).ok_or_else(|| bad("section"))?.section_def.page_def;
            crate::model::page::PageAreas::from_page_def(d).body_area };
        let (mut w, mut h) = (pw as f64 * 75.0, ph as f64 * 75.0);
        let limit = if at.cell_path.is_empty() { ((area.right - area.left) as f64, (area.bottom - area.top) as f64 * 0.8) } else { (14000.0, 14000.0) };
        let scale = (limit.0 / w).min(limit.1 / h).min(1.0);
        w *= scale; h *= scale;
        // 놓을 크기를 정해 준 경우(수식·차트를 같은 크기의 그림으로 바꾸기).
        let (fw, fh) = (int(a, "width", 0), int(a, "height", 0));
        if fw > 0 && fh > 0 { w = fw.min(200_000) as f64; h = fh.min(200_000) as f64; }
        let path = path_of(at);
        let raw = if path.is_empty() {
            self.insert_picture_native(s, p, o, &path, &bytes, w as u32, h as u32, pw, ph, &ext, text(a, "name"), None, None)?
        } else {
            self.insert_picture_in_cell_native(s, p, o, &path, &bytes, w as u32, h as u32, pw, ph, &ext, text(a, "name"), None, None)?
        };
        let v = native(raw)?;
        if path.is_empty() {
            if !flag(a, "inline") {
                self.h4_place_at_caret(s, &v, p, &Value::Null)?;
            } else {
                self.h4_object_props(s, int(&v, "paraIdx", p as i64) as usize, int(&v, "controlIdx", 0) as usize, &json!({"treatAsChar": true}).to_string())?;
            }
        }
        Ok((v, None))
    }

    /// 새 개체를 캐럿 문단 자리에 놓는다. 상류 기본은 종이 왼쪽 위 모서리라 다른 쪽 글을 보고 있으면 안 보였다.
    fn h4_place_at_caret(&mut self, s: usize, made: &Value, p: usize, props: &Value) -> Result<(), HwpError> {
        let (pp, c) = (int(made, "paraIdx", p as i64) as usize, int(made, "controlIdx", 0) as usize);
        if self.h4_common(s, pp, c)?.treat_as_char || props.get("vertRelTo").is_some() || props.get("treatAsChar").is_some() { return Ok(()); }
        self.h4_object_props(s, pp, c, &json!({"vertRelTo": "Para", "vertAlign": "Top", "vertOffset": 0, "horzRelTo": "Para", "horzAlign": "Left", "horzOffset": 0}).to_string())
    }

    fn h4_shape(&mut self, at: Option<&Pos>, a: &Value) -> Out {
        let (s, p, o) = parts(body(at)?);
        let (w, h) = (int(a, "width", 14000).clamp(0, 200000) as u32, int(a, "height", 8500).clamp(0, 200000) as u32);
        // 점은 0~1000 비율로 받는다(프리셋 도형·자유선).
        let points: Vec<crate::model::Point> = a.get("points").and_then(Value::as_array).map(|l| l.iter().filter_map(|v| {
            Some(crate::model::Point { x: (v.get(0)?.as_i64()? * w as i64 / 1000) as i32, y: (v.get(1)?.as_i64()? * h as i64 / 1000) as i32 })
        }).collect()).unwrap_or_default();
        let kind = if text(a, "type").is_empty() { "rectangle" } else { text(a, "type") };
        let wrap = if text(a, "wrap").is_empty() { "InFrontOfText" } else { text(a, "wrap") };
        let v = native(self.create_shape_control_native(s, p, o, w, h, int(a, "x", 0).max(0) as u32, int(a, "y", 0).max(0) as u32,
            flag(a, "inline"), wrap, if kind == "curve" { "polygon" } else { kind }, flag(a, "flipX"), flag(a, "flipY"), &points)?)?;
        let (pp, c) = (int(&v, "paraIdx", p as i64) as usize, int(&v, "controlIdx", 0) as usize);
        if kind == "curve" {
            // 상류의 도형 만들기에는 곡선이 없다. 다각형으로 만든 뒤 같은 점을 지나는 곡선으로 바꾼다.
            if let Control::Shape(shape) = self.h4_control(s, pp, c)? {
                if let ShapeObject::Polygon(x) = shape.as_ref() {
                    let (mut common, mut drawing) = (x.common.clone(), x.drawing.clone());
                    common.ctrl_id = crate::parser::tags::SHAPE_CURVE_ID;
                    common.description = "곡선입니다.".into();
                    drawing.shape_attr.ctrl_id = crate::parser::tags::SHAPE_CURVE_ID;
                    let points = x.points.clone();
                    let segment_types = vec![1; points.len().saturating_sub(1)];
                    **shape = ShapeObject::Curve(CurveShape { common, drawing, points, segment_types });
                }
            }
            self.document.sections[s].raw_stream = None;
            self.recompose_section(s);
        }
        if int(a, "x", 0) == 0 && int(a, "y", 0) == 0 { self.h4_place_at_caret(s, &v, p, a.get("props").unwrap_or(&Value::Null))?; }
        let more = props(a, "props");
        if more != "{}" { self.h4_object_props(s, pp, c, &more)?; }
        if kind == "textbox" {
            if flag(a, "vertical") {
                if let Control::Shape(shape) = self.h4_control(s, pp, c)? {
                    if let Some(tb) = super::helpers::get_textbox_from_shape_mut(shape) { tb.list_attr |= 1; }
                }
                self.document.sections[s].raw_stream = None;
            }
            return Ok((v, Some(cell_pos(s, pp, c, 0))));
        }
        Ok((v, None))
    }

    fn h4_object_props(&mut self, s: usize, p: usize, c: usize, raw: &str) -> Result<(), HwpError> {
        // 그림·도형·수식은 색을 숫자(BGR)로 받는다. 화면은 늘 "#RRGGBB" 로 보낸다.
        let ctrl = self.h4_control_ref(s, p, c)?;
        let mut fixed = if matches!(ctrl, Control::Table(_)) { raw.to_string() } else { map_colors(raw, true) };
        if matches!(ctrl, Control::Shape(_) | Control::Equation(_)) {
            // 도형·수식의 자리는 상류가 부호 없는 수로만 읽어 음수(기준보다 위·왼쪽)를 버린다. 같은 비트의 u32 로 보낸다.
            if let Ok(mut v) = serde_json::from_str::<Value>(&fixed) {
                for key in ["horzOffset", "vertOffset"] {
                    if let Some(n) = v.get(key).and_then(Value::as_i64).filter(|n| *n < 0) { v[key] = json!(n as i32 as u32); }
                }
                fixed = v.to_string();
            }
        }
        let raw = fixed.as_str();
        let pushed = self.h4_pushes_text(s, p, c);
        match self.h4_control_ref(s, p, c)? {
            Control::Table(_) => { self.set_table_properties_native(s, p, c, raw)?; }
            Control::Picture(_) => { self.set_picture_properties_native(s, p, c, raw)?; }
            Control::Shape(_) => { self.set_shape_properties_native(s, p, c, raw)?; }
            Control::Equation(_) => { self.set_equation_properties_native(s, p, c, None, None, raw)?; }
            Control::Form(_) => {
                let v: Value = serde_json::from_str(raw).unwrap_or(Value::Null);
                if let Control::Form(f) = self.h4_control(s, p, c)? {
                    if v.get("width").is_some() { f.width = int(&v, "width", 0).max(100) as u32; f.common.width = f.width; }
                    if v.get("height").is_some() { f.height = int(&v, "height", 0).max(100) as u32; f.common.height = f.height; }
                }
                self.document.sections[s].raw_stream = None;
                self.reflow_paragraph(s, p);
                self.recompose_section(s);
            }
            _ => return Err(bad("속성을 바꿀 수 있는 개체가 아닙니다.")),
        }
        if pushed && !self.h4_pushes_text(s, p, c) { self.h4_close_wrap(s, p); }
        Ok(())
    }

    /// 글을 옆으로 밀어내는(어울림) 개체인가.
    fn h4_pushes_text(&mut self, s: usize, p: usize, c: usize) -> bool {
        self.h4_common(s, p, c).is_ok_and(|x| !x.treat_as_char && matches!(x.text_wrap, TextWrap::Square | TextWrap::Tight | TextWrap::Through))
    }

    /// 어울림 개체가 사라졌거나 글자처럼·글 앞뒤로 바뀐 뒤, 옆으로 밀려 좁아져 있던 줄을 원래 너비로 편다.
    /// 상류는 개체가 든 문단만 다시 짜서 이웃 문단의 줄이 들어간 채로 저장까지 됐다.
    fn h4_close_wrap(&mut self, s: usize, p: usize) {
        let count = self.document.sections.get(s).map_or(0, |x| x.paragraphs.len());
        let mut changed = Vec::new();
        for q in p..count.min(p + 200) {
            let before = self.document.sections[s].paragraphs[q].line_segs.clone();
            if before.is_empty() { continue; }
            let end = crate::renderer::composer::paragraph_flow_end(&self.document.sections[s].paragraphs[q]);
            self.reflow_paragraph(s, q);
            let after = &self.document.sections[s].paragraphs[q].line_segs;
            let narrow = before.iter().zip(after).any(|(b, a)| a.segment_width - b.segment_width > 200);
            if !narrow {
                self.document.sections[s].paragraphs[q].line_segs = before;
                if q > p { break; }
                continue;
            }
            self.finish_body_inline_object_reflow(s, q, end);
            changed.push(q);
        }
        if changed.is_empty() { return; }
        // 같은 문단들에 다른 어울림 개체가 있으면 그 자리는 다시 비운다.
        for q in changed {
            let n = self.document.sections[s].paragraphs[q].controls.len();
            if (0..n).any(|c| self.h4_pushes_text(s, q, c)) { let _ = self.apply_body_edit_through_picture_band(s, q, |_| {}); }
        }
        self.document.sections[s].raw_stream = None;
        self.rebuild_section(s);
    }

    /// 미세 이동 — 글자처럼 놓인 개체는 옮길 자리가 없어 거부한다.
    fn h4_object_move(&mut self, at: Option<&Pos>, a: &Value) -> Out {
        for (s, p, c) in self.h4_objects(at, a)? {
            let common = self.h4_common(s, p, c)?;
            if common.treat_as_char { return Err(bad("글자처럼 취급하는 개체입니다. 배치를 바꾼 뒤 옮기세요.")); }
            if common.locked { return Err(bad("잠긴 개체입니다.")); }
            let (x, y) = (common.horizontal_offset as i32 as i64 + int(a, "dx", 0), common.vertical_offset as i32 as i64 + int(a, "dy", 0));
            self.h4_object_props(s, p, c, &json!({"horzOffset": x, "vertOffset": y}).to_string())?;
        }
        Ok((json!({}), None))
    }

    fn h4_caption(&mut self, at: Option<&Pos>, a: &Value) -> Out {
        // 표 칸 안에서는 개체를 고르지 않아도 그 표에 단다.
        let (s, p, c) = if a.get("obj").is_some() { self.h4_objects(at, a)?[0] } else { self.h4_table_addr(at, a)? };
        let side = text(a, "side").to_string();
        let shown = !flag(a, "remove");
        let direction = match side.as_str() { "top" => CaptionDirection::Top, "left" => CaptionDirection::Left, "right" => CaptionDirection::Right, _ => CaptionDirection::Bottom };
        let kind = match text(a, "kind") { "table" => "table", "equation" => "equation", "picture" => "picture", _ => if matches!(self.h4_control_ref(s, p, c)?, Control::Table(_)) { "table" } else { "picture" } };
        let (number, prefix) = number_kind(kind)?;
        let width = {
            // 번호 범주가 없는 개체는 늘 1 로 보인다 — 캡션을 달 때 범주를 정해 차례로 세게 한다.
            let common = self.h4_common(s, p, c)?;
            if shown && common.numbering_type == ObjectNumberingType::None {
                common.numbering_type = match number { AutoNumberType::Table => ObjectNumberingType::Table, AutoNumberType::Equation => ObjectNumberingType::Equation, _ => ObjectNumberingType::Picture };
                common.attr = common.attr & !ObjectNumberingType::HWP5_ATTR_MASK | common.numbering_type.hwp5_attr_bits();
            }
            common.width
        };
        let fresh = |old: Option<Caption>| -> Option<Caption> {
            if !shown { return None; }
            let mut cap = old.unwrap_or_else(|| Caption {
                width: 8504, spacing: 850, max_width: width,
                paragraphs: vec![Paragraph::new_auto_number_caption(prefix, AutoNumber { number_type: number, ..Default::default() })],
                ..Default::default()
            });
            cap.direction = direction;
            Some(cap)
        };
        let ctrl = self.h4_control(s, p, c)?;
        let slot: &mut Option<Caption> = match ctrl {
            Control::Table(t) => { if shown { t.attr |= 1 << 29 } else { t.attr &= !(1u32 << 29) } t.common.attr = t.attr; &mut t.caption }
            Control::Picture(x) => { if shown { x.common.attr |= 1 << 29 } else { x.common.attr &= !(1u32 << 29) } &mut x.caption }
            Control::Shape(x) => { let m = x.common_mut(); if shown { m.attr |= 1 << 29 } else { m.attr &= !(1u32 << 29) } shape_caption(x) }
            _ => return Err(bad("캡션을 달 수 있는 개체가 아닙니다.")),
        };
        *slot = fresh(slot.take());
        if let (Some(cap), Some(words)) = (slot.as_mut(), a.get("text").and_then(Value::as_str)) {
            if let Some(para) = cap.paragraphs.last_mut() {
                // "표 1 " 뒤의 글만 바꾼다.
                let head = para.controls.iter().position(|x| matches!(x, Control::AutoNumber(_)))
                    .and_then(|i| find_control_text_positions(para).get(i).copied()).map_or(0, |i| i + 1);
                let len = cp_len(para);
                if len > head { para.delete_text_at(head, len - head); }
                let at = cp_len(para);
                para.insert_text_at(at, &format!(" {}", words.trim()));
            }
        }
        self.document.sections[s].raw_stream = None;
        self.mark_cell_control_dirty(s, p, c);
        self.rebuild_section(s);
        Ok((json!({}), None))
    }

    /// 도형 안 글자 붙이기·떼기, 글자 방향.
    fn h4_text_box(&mut self, at: Option<&Pos>, a: &Value) -> Out {
        let (s, p, c) = self.h4_objects(at, a)?[0];
        let on = !flag(a, "remove");
        let vertical = a.get("vertical").and_then(Value::as_bool);
        let Control::Shape(shape) = self.h4_control(s, p, c)? else { return Err(bad("글을 넣을 수 있는 도형이 아닙니다.")) };
        let (w, _) = (shape.common().width, 0);
        let drawing = shape.drawing_mut().ok_or_else(|| bad("글을 넣을 수 있는 도형이 아닙니다."))?;
        if on && drawing.text_box.is_none() {
            drawing.text_box = Some(TextBox { paragraphs: vec![Paragraph::new_empty()], margin_left: 283, margin_right: 283, margin_top: 283, margin_bottom: 283,
                max_width: w, vertical_align: crate::model::table::VerticalAlign::Center, ..Default::default() });
        } else if !on { drawing.text_box = None; }
        if let (Some(tb), Some(v)) = (drawing.text_box.as_mut(), vertical) { if v { tb.list_attr |= 1 } else { tb.list_attr &= !7 } }
        drawing.sync_text_box_storage_bit();
        self.document.sections[s].raw_stream = None;
        if on { self.reflow_cell_paragraph_by_path(s, p, &[(c, 0, 0)], 0); }
        self.rebuild_section(s);
        Ok((json!({}), on.then(|| cell_pos(s, p, c, 0))))
    }

    // ───────────── 입력·검토 ─────────────

    fn h4_link(&mut self, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Out {
        let at = need(at)?;
        let target = link_target(at);
        let id = int(a, "id", 0);
        if id > 0 { self.update_hyperlink_native(&target, id as u32, text(a, "url"))?; return Ok((json!({"id": id}), None)); }
        let mut start = at.scalar_offset as usize;
        let mut end = to.filter(|t| t.section == at.section && t.paragraph == at.paragraph && t.cell_path == at.cell_path).map_or(start, |t| t.scalar_offset as usize);
        if end < start { std::mem::swap(&mut start, &mut end); }
        if end == start {
            // 고른 글이 없으면 보일 글(없으면 주소)을 먼저 넣는다.
            let shown = [text(a, "text"), text(a, "url"), text(a, "bookmark")].into_iter().find(|x| !x.is_empty()).unwrap_or("").to_string();
            if shown.is_empty() { return Err(bad("주소를 적으세요.")); }
            self.h4_edit(at, |p| { p.insert_text_at(start, &shown); })?;
            end = start + shown.chars().count();
        }
        let made = if text(a, "bookmark").is_empty() { self.insert_hyperlink_native(&target, start, end, text(a, "url"))? }
            else { self.insert_bookmark_hyperlink_native(&target, start, end, text(a, "bookmark"))? };
        let mut q = at.clone();
        q.scalar_offset = end as u32;
        Ok((json!({"id": made}), Some(q)))
    }

    fn h4_memo(&mut self, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Out {
        let at = need(at)?;
        let (s, p, o) = parts(at);
        let len = cp_len(self.h4_paragraph(at)?);
        let mut range = to.filter(|t| t.section == at.section && t.paragraph == at.paragraph && t.cell_path == at.cell_path)
            .map_or((o, o), |t| (o.min(t.scalar_offset as usize), o.max(t.scalar_offset as usize)));
        if range.0 == range.1 {
            // 고른 글이 없으면 캐럿 옆 글자 하나에 단다.
            if len == 0 { return Err(bad("글이 있는 문단에 메모를 다세요.")); }
            range = if o < len { (o, o + 1) } else { (len - 1, len) };
        }
        if self.h4_paragraph(at)?.controls.iter().any(|c| matches!(c, Control::NewNumber(_) | Control::AutoNumber(_) | Control::Ruby(_) | Control::CharOverlap(_) | Control::Hyperlink(_))) {
            return Err(bad("새 번호·자동 번호·덧말·글자 겹침이 든 문단에는 메모를 달 수 없습니다."));
        }
        let body = json!({"author": text(a, "author"), "text": text(a, "text")}).to_string();
        let path = path_of(at);
        if path.is_empty() { memo(self.insert_memo_json_native(s, p, range.0, range.1, &body)) }
        else {
            let json: Vec<Value> = path.iter().map(|(c, cell, cp)| json!({"controlIndex": c, "cellIndex": cell, "cellParaIndex": cp})).collect();
            memo(self.insert_memo_by_path_json_native(s, p, &Value::Array(json).to_string(), range.0, range.1, &body))
        }
    }

    /// 저절로 바뀌는 번호 — 파서처럼 자리표 글자 한 칸을 함께 넣는다(합 8칸).
    fn h4_insert_number(&mut self, at: &Pos, kind: AutoNumberType) -> Result<(), HwpError> {
        let o = at.scalar_offset as usize;
        self.h4_edit(at, |para| {
            let index = para.control_text_positions().iter().filter(|p| **p < o).count();
            para.align_ctrl_data_records();
            para.insert_text_at(o, " ");
            para.controls.insert(index, Control::AutoNumber(AutoNumber { number_type: kind, ..Default::default() }));
            para.ctrl_data_records.insert(index, None);
            para.char_count += 7;
            para.control_mask |= 1u32 << 0x0012;
        })
    }

    fn h4_form(&mut self, at: Option<&Pos>, a: &Value) -> Out {
        let at = need(at)?;
        let o = at.scalar_offset as usize;
        let kind = match text(a, "kind") { "edit" => FormType::Edit, "radio" => FormType::RadioButton, "combo" => FormType::ComboBox, _ => FormType::CheckBox };
        let (w, h) = if kind == FormType::Edit { (14174, 1984) } else { (8504, 1984) };
        let mut common = CommonObjAttr { width: w, height: h, treat_as_char: true, ..Default::default() };
        common.attr |= 1;
        let form = FormObject {
            common, form_type: kind, name: text(a, "name").into(), caption: text(a, "caption").into(), text: text(a, "text").into(),
            width: w, height: h, fore_color: 0, back_color: 0xFFFFFF, value: 0, enabled: true, ..Default::default()
        };
        let index = self.h4_edit(at, |para| {
            let index = find_control_text_positions(para).iter().position(|p| *p > o).unwrap_or(para.controls.len());
            para.align_ctrl_data_records();
            para.controls.insert(index, Control::Form(Box::new(form)));
            para.ctrl_data_records.insert(index, None);
            para.shift_for_inline_control_insert(index, o);
            para.char_count += 8;
            para.control_mask |= 1u32 << 0x000B;
            para.has_para_text = true;
            para.stored_text_partition_dirty = true;
            index
        })?;
        Ok((json!({"controlIdx": index}), None))
    }

    // ───────────── 조회 ─────────────

    pub fn hwp4tvos_query(&self, name: &str, at: Option<&Pos>, to: Option<&Pos>, a: &Value) -> Result<Value, HwpError> {
        let read = |raw: String| -> Result<Value, HwpError> { serde_json::from_str(&raw).map_err(|e| bad(e.to_string())) };
        match name {
            "page" => {
                let s = need(at)?.section as usize;
                let hf = read(self.get_header_footer_list_native(s, true, 0)?).unwrap_or(Value::Null);
                let columns = Self::find_initial_column_def(&self.document.sections.get(s).ok_or_else(|| bad("section"))?.paragraphs);
                Ok(json!({
                    "page": read(self.get_page_def_native(s)?)?, "section": read(self.get_section_def_native(s)?)?,
                    "number": read(self.get_page_number_position_native(s)?)?, "border": read(self.get_page_border_fill_native(s)?)?,
                    "headers": hf, "masters": read(self.get_master_pages_native(s)?)?, "sections": self.document.sections.len(),
                    "columns": {"count": columns.column_count.max(1), "spacing": columns.spacing, "same": columns.same_width,
                                "lineType": columns.separator_type, "lineWidth": columns.separator_width, "type": columns.column_type as u8},
                    "footnote": read(self.get_footnote_shape_native(s)?)?, "endnote": read(self.get_endnote_shape_native(s)?)?,
                }))
            }
            "headerText" => {
                let s = need(at)?.section as usize;
                let (header, apply) = (flag(a, "header"), int(a, "apply", 0) as u8);
                let n = self.h4_header_paragraphs(s, header, apply);
                let lines: Vec<String> = (0..n).filter_map(|i| self.get_hf_paragraph_ref(s, header, apply, i)).map(Self::h4_tokens).collect();
                Ok(json!({"exists": n > 0, "text": lines.join("\n")}))
            }
            "styles" => {
                let used = need(at).ok().and_then(|p| self.h4_paragraph(p).ok()).map(|p| p.style_id);
                Ok(json!({"current": used, "styles": self.document.doc_info.styles.iter().enumerate().map(|(i, s)| json!({
                    "id": i, "name": s.local_name, "englishName": s.english_name, "type": s.style_type, "next": s.next_style_id,
                    "char": read(self.build_char_properties_json_by_id(s.char_shape_id)).unwrap_or(Value::Null),
                })).collect::<Vec<_>>()}))
            }
            "styleDetail" => {
                let s = self.document.doc_info.styles.get(int(a, "id", 0) as usize).ok_or_else(|| bad("style"))?;
                Ok(json!({"char": read(self.build_char_properties_json_by_id(s.char_shape_id))?, "para": read(self.build_para_properties_json(s.para_shape_id, 0))?}))
            }
            "table" => {
                let (s, p, c) = self.h4_table_addr(at, a)?;
                let t = self.h4_table(s, p, c)?;
                let cell = need(at).ok().and_then(|q| q.cell_path.first()).map(|e| e.cell as usize);
                let cell = match cell { Some(i) if i < t.cells.len() => read(self.get_cell_properties_native(s, p, c, i)?)?, _ => Value::Null };
                Ok(json!({"rows": t.row_count, "cols": t.col_count, "table": read(self.get_table_properties_native(s, p, c)?)?, "cell": cell}))
            }
            "cellsCopy" => {
                // 고른 칸을 앱 안 클립보드로(글·모양째). 돌려주는 글은 줄=표 줄, 탭=칸.
                let (s, p, c) = self.h4_table_addr(at, a)?;
                let r = self.h4_block(s, p, c, at, to, a)?;
                let table = self.h4_table(s, p, c)?;
                let mut picked: Vec<&Cell> = table.cells.iter().filter(|x| touches(r, x)).collect();
                picked.sort_by_key(|x| (x.row, x.col));
                let mut out = String::new();
                let mut row = None;
                for x in &picked {
                    if let Some(last) = row { out.push(if last == x.row { '\t' } else { '\n' }); }
                    row = Some(x.row);
                    out.push_str(&x.paragraphs.iter().map(|q| q.text.replace('\u{fffc}', "")).collect::<Vec<_>>().join(" "));
                }
                let kept = picked.iter().map(|x| (x.row - r.0, x.col - r.1, x.paragraphs.clone())).collect();
                CELL_CLIPBOARD.with(|v| *v.borrow_mut() = kept);
                Ok(json!({"count": picked.len(), "text": out}))
            }
            "pageObjects" => {
                let page = int(a, "page", 0).max(0) as u32;
                let mut v = read(self.get_page_control_layout_native(page)?)?;
                // 상류 목록에는 양식 개체가 없다.
                let mut forms = Vec::new();
                visit_nodes(&self.build_page_tree_cached(page)?.root, &mut |n| if let RenderNodeType::FormObject(f) = &n.node_type {
                    let mut o = json!({"type": "form", "x": n.bbox.x, "y": n.bbox.y, "w": n.bbox.width, "h": n.bbox.height,
                        "secIdx": f.section_index, "paraIdx": f.para_index, "controlIdx": f.control_index});
                    if let Some((p, c, cell, cp)) = f.cell_location {
                        o["parentParaIdx"] = json!(p);
                        o["cellPath"] = json!([{"controlIndex": c, "cellIndex": cell, "cellParaIndex": cp}]);
                    }
                    forms.push(o);
                });
                if let Some(list) = v.get_mut("controls").and_then(Value::as_array_mut) { list.extend(forms); }
                Ok(v)
            }
            "cellRects" => {
                // 고른 칸들이 한 쪽에서 차지하는 자리(칸 블록 표시).
                let (s, p, c) = self.h4_table_addr(at, a)?;
                let r = self.h4_block(s, p, c, at, to, a)?;
                let picked: std::collections::HashSet<usize> = self.h4_table(s, p, c)?.cells.iter().enumerate().filter(|(_, x)| touches(r, x)).map(|(i, _)| i).collect();
                let mut out = Vec::new();
                visit_nodes(&self.build_page_tree_cached(int(a, "page", 0).max(0) as u32)?.root, &mut |n| if let RenderNodeType::Table(t) = &n.node_type {
                    if (t.section_index, t.para_index, t.control_index) != (Some(s), Some(p), Some(c)) || t.cell_context.is_some() { return; }
                    for cell in &n.children {
                        let RenderNodeType::TableCell(x) = &cell.node_type else { continue };
                        if x.model_cell_index.is_some_and(|i| picked.contains(&(i as usize))) {
                            out.push(json!([cell.bbox.x, cell.bbox.y, cell.bbox.width, cell.bbox.height]));
                        }
                    }
                });
                Ok(Value::Array(out))
            }
            "objects" => Ok(Value::Array(self.h4_object_list())),
            "object" => {
                let (s, p, c) = self.h4_objects(at, a)?[0];
                let ctrl = self.h4_control_ref(s, p, c)?;
                let kind = object_kind(ctrl).ok_or_else(|| bad("개체가 아닙니다."))?;
                let raw = match ctrl {
                    Control::Table(_) => return Ok(json!({"kind": kind, "locked": matches!(ctrl, Control::Table(t) if t.common.locked), "props": read(self.get_table_properties_native(s, p, c)?)?})),
                    Control::Picture(_) => self.get_picture_properties_native(s, p, c)?,
                    Control::Shape(_) => self.get_shape_properties_native(s, p, c)?,
                    Control::Equation(_) => self.get_equation_properties_native(s, p, c, None, None)?,
                    Control::Form(_) => self.get_form_object_info_native(s, p, c)?,
                    _ => "{}".into(),
                };
                let locked = match ctrl { Control::Table(t) => t.common.locked, Control::Shape(x) => x.common().locked, Control::Picture(x) => x.common.locked, _ => false };
                Ok(json!({"kind": kind, "locked": locked, "props": read(map_colors(&raw, false))?}))
            }
            "charts" => read(self.list_charts_native()?),
            "chart" => { let (s, p, c) = self.h4_objects(at, a)?[0]; read(self.get_chart_data_native(s, p, c)?) }
            "equationSvg" => Ok(json!({"svg": self.render_equation_preview_native(text(a, "script"), int(a, "fontSize", 1000).max(100) as u32, color(a, "color", 0))?})),
            "bookmarks" => read(self.get_bookmarks_native()?),
            "links" => {
                // 캐럿 문단의 링크, 자리가 없으면 문서 전체.
                let mut out = Vec::new();
                let mut add = |q: &Pos| if let Ok(list) = self.hyperlinks_native(&link_target(q)) {
                    for l in list { let mut v = serde_json::to_value(&l).unwrap_or(Value::Null); v["at"] = json!(q); out.push(v); }
                };
                match at { Some(q) => add(q), None => { let mut all = Vec::new(); self.h4_each_paragraph(&mut |q, p| if p.controls.iter().any(|c| matches!(c, Control::Field(_) | Control::Hyperlink(_))) { all.push(q.clone()) }); all.iter().for_each(add) } }
                Ok(Value::Array(out))
            }
            "memos" => read(self.get_memo_list_json()),
            "memoShape" => read(self.get_memo_shape_json(0).map_err(|e| bad(e.message))?),
            "outline" => read(self.get_outline_navigation_native()?),
            "notes" => Ok(Value::Array(self.h4_notes())),
            "paragraphs" => { let mut out = Vec::new(); self.h4_each_paragraph(&mut |q, p| if !p.text.is_empty() { out.push(json!({"at": q, "text": p.text})) }); Ok(Value::Array(out)) }
            "formatRuns" => Ok(Value::Array(self.h4_format_runs(a.get("find").unwrap_or(&Value::Null), int(a, "limit", 2000).max(1) as usize)?
                .into_iter().map(|(q, from, end)| json!({"at": q, "length": end - from})).collect())),
            "marks" => Ok(Value::Array(self.h4_marks(text(a, "kind")))),
            "track" => Ok(json!({"flags": self.document.doc_info.track_change_flags()})),
            "otherParagraphs" => {
                let other = open(text(a, "file"), text(a, "password"))?;
                let mut out = Vec::new();
                other.h4_each_paragraph(&mut |_, p| if !p.text.trim().is_empty() { out.push(json!(p.text)) });
                Ok(json!({"pages": other.page_count(), "paragraphs": out}))
            }
            "export" => self.h4_export(a),
            "merge" => {
                // 병합: 지금 문서의 사본에 값을 채워 파일로 쓴다. 열린 문서는 그대로다.
                let mut copy = Self::from_bytes(&self.export_hwpx_native()?)?;
                let (v, _) = copy.hwp4tvos_op("fields", None, None, a)?;
                copy.h4_export(a)?;
                Ok(v)
            }
            "blank" => {
                let mut fresh = Self::new_empty();
                fresh.create_blank_document_native()?;
                if !text(a, "text").is_empty() { fresh.h4_body_text(&pos(0, 0, 0), text(a, "text"))?; }
                fresh.h4_export(a)
            }
            "imageData" => {
                let (s, p, c, path) = self.h4_object(at, a)?;
                let bytes = self.get_control_image_data_native(s, p, &path, c)?;
                write_file(text(a, "file"), &bytes)?;
                Ok(json!({"bytes": bytes.len(), "size": super::html_table_import::image_pixel_size(&bytes)}))
            }
            other => Err(bad(format!("unknown query {other}"))),
        }
    }

    /// 머리말 문단의 글 — 자동으로 바뀌는 칸은 {쪽}{총쪽} 으로 되돌려 보여 준다.
    fn h4_tokens(para: &Paragraph) -> String {
        let at = para.control_text_positions();
        let mut out = String::new();
        let mut skip = false;
        for i in 0..=cp_len(para) {
            for (k, ctrl) in para.controls.iter().enumerate().filter(|(k, _)| at.get(*k) == Some(&i)) {
                let _ = k;
                match ctrl {
                    Control::AutoNumber(n) if n.number_type == AutoNumberType::Page => { out.push_str("{쪽}"); skip = true; }
                    Control::AutoNumber(n) if n.number_type == AutoNumberType::TotalPage => { out.push_str("{총쪽}"); skip = true; }
                    _ => {}
                }
            }
            if let Some(ch) = para.text.chars().nth(i) {
                let token = match ch { '\u{15}' => "{쪽}", '\u{16}' => "{총쪽}", '\u{17}' => "{파일}", _ => "" };
                if !token.is_empty() { out.push_str(token) } else if !(skip && ch == ' ') { out.push(ch) }
                skip = false;
            }
        }
        out
    }

    fn h4_object_list(&self) -> Vec<Value> {
        let mut out = Vec::new();
        // 차트는 OLE 로 읽힌다 — OLE 가 있을 때만 어느 것이 차트인지 찾는다.
        let mut ole = false;
        self.h4_each_paragraph(&mut |_, para| ole |= para.controls.iter().any(|c| object_kind(c) == Some("ole")));
        let charts: Vec<(usize, usize, usize)> = if !ole { Vec::new() } else {
            super::queries::chart_extract::collect_charts(&self.document).iter().filter(|c| c.is_top_level()).map(|c| (c.section, c.paragraph, c.control)).collect()
        };
        self.h4_each_paragraph(&mut |q, para| {
            for (c, ctrl) in para.controls.iter().enumerate() {
                let Some(mut kind) = object_kind(ctrl) else { continue };
                // 화면 목록의 순서 값은 종이 기준 개체에만 있다 — 문서에 적힌 값을 함께 준다.
                let z = match ctrl {
                    Control::Table(t) => t.common.z_order, Control::Picture(x) => x.common.z_order, Control::Shape(x) => x.common().z_order,
                    Control::Equation(x) => x.common.z_order, Control::Form(x) => x.common.z_order, _ => 0,
                };
                if kind == "ole" && q.cell_path.is_empty() && charts.contains(&(q.section as usize, q.paragraph as usize, c)) { kind = "chart"; }
                let (w, h, locked, inline, label) = match ctrl {
                    Control::Table(t) => (t.common.width, t.common.height, t.common.locked, t.common.treat_as_char, format!("{}줄 {}칸", t.row_count, t.col_count)),
                    Control::Picture(x) => (x.common.width, x.common.height, x.common.locked, x.common.treat_as_char, x.common.description.clone()),
                    Control::Equation(x) => (x.common.width, x.common.height, x.common.locked, x.common.treat_as_char, x.script.clone()),
                    Control::Form(x) => (x.width, x.height, false, true, x.caption.clone()),
                    Control::Shape(x) => (x.common().width, x.common().height, x.common().locked, x.common().treat_as_char,
                        super::helpers::get_textbox_from_shape(x).map(|t| t.paragraphs.iter().map(|p| p.text.as_str()).collect::<Vec<_>>().join(" ")).unwrap_or_default()),
                    _ => continue,
                };
                out.push(json!({"kind": kind, "s": q.section, "p": q.paragraph, "c": c,
                    "path": path_of(q).iter().map(|x| json!([x.0, x.1, x.2])).collect::<Vec<_>>(), "at": q,
                    "width": w, "height": h, "zOrder": z, "locked": locked, "inline": inline, "label": label.chars().take(60).collect::<String>()}));
            }
        });
        out
    }

    fn h4_notes(&self) -> Vec<Value> {
        let mut out = Vec::new();
        self.h4_each_paragraph(&mut |q, para| for (c, ctrl) in para.controls.iter().enumerate() {
            let (end, list) = match ctrl { Control::Footnote(f) => (false, &f.paragraphs), Control::Endnote(e) => (true, &e.paragraphs), _ => continue };
            out.push(json!({"end": end, "s": q.section, "p": q.paragraph, "c": c, "at": q,
                "text": list.iter().map(|p| p.text.trim()).collect::<Vec<_>>().join(" ")}));
        });
        out
    }

    /// 조판 부호 자리: tab · page · column · section · note · bookmark · field · object.
    fn h4_marks(&self, kind: &str) -> Vec<Value> {
        let mut out = Vec::new();
        let mut add = |q: &Pos, o: usize| { let mut q = q.clone(); q.scalar_offset = o as u32; out.push(json!({"at": q})); };
        self.h4_each_paragraph(&mut |q, para| match kind {
            "tab" => for (i, ch) in para.text.chars().enumerate() { if ch == '\t' { add(q, i); } },
            "page" => if para.column_type == ColumnBreakType::Page { add(q, 0) },
            "column" => if para.column_type == ColumnBreakType::Column { add(q, 0) },
            "section" => if q.cell_path.is_empty() && q.section > 0 && q.paragraph == 0 { add(q, 0) },
            _ => {
                let at = para.control_text_positions();
                for (i, ctrl) in para.controls.iter().enumerate() {
                    let hit = match kind {
                        "note" => matches!(ctrl, Control::Footnote(_) | Control::Endnote(_)),
                        "bookmark" => matches!(ctrl, Control::Bookmark(_)),
                        "field" => matches!(ctrl, Control::Field(_)),
                        "object" => object_kind(ctrl).is_some(),
                        _ => false,
                    };
                    if hit { add(q, at.get(i).copied().unwrap_or(0).min(cp_len(para))); }
                }
            }
        });
        out
    }

    /// 파일로 쓴다. 쓴 뒤 바로 다시 열어 쪽 수·문단 수를 견준다 — 다르면 파일을 지우고 실패로 알린다.
    fn h4_export(&self, a: &Value) -> Result<Value, HwpError> {
        let (file, format, password) = (text(a, "file"), text(a, "format"), text(a, "password"));
        let bytes = match (format, password.is_empty()) {
            ("hwp", true) => self.export_hwp_with_adapter_snapshot()?,
            ("hwp", false) => self.export_hwp_with_adapter_with_password(password.as_bytes())?,
            ("hwpx", true) => self.export_hwpx_native()?,
            ("hwpx", false) => self.export_hwpx_native_with_password(password.as_bytes())?,
            ("hml", _) => self.export_hml_native().map_err(|e| bad(format!("hml: {e:?}")))?,
            _ => return Err(bad(format!("unknown format {format}"))),
        };
        let back = if password.is_empty() { Self::from_bytes(&bytes)? } else { Self::from_bytes_with_password(&bytes, password.as_bytes())? };
        let count = |d: &Self| { let (mut n, mut chars) = (0usize, 0usize); d.h4_each_paragraph(&mut |_, p| { n += 1; chars += cp_len(p); }); (n, chars) };
        let (mine, theirs) = (count(self), count(&back));
        let (pages, pages2) = (self.page_count(), back.page_count());
        if mine.0 != theirs.0 || mine.1 != theirs.1 {
            return Err(bad(format!("저장 검증 실패: 문단 {}→{}, 글자 {}→{}", mine.0, theirs.0, mine.1, theirs.1)));
        }
        write_file(file, &bytes)?;
        Ok(json!({"bytes": bytes.len(), "pages": pages, "pagesAfter": pages2, "paragraphs": mine.0, "characters": mine.1}))
    }
}

// ───────────── 모듈 함수 ─────────────

fn visit_nodes(node: &RenderNode, visit: &mut dyn FnMut(&RenderNode)) {
    visit(node);
    for child in &node.children { visit_nodes(child, visit); }
}

fn end_of(x: &Cell) -> (u16, u16) {
    (x.row + x.row_span.max(1) - 1, x.col + x.col_span.max(1) - 1)
}
fn touches(r: Rect, x: &Cell) -> bool {
    let (r2, c2) = end_of(x);
    x.row <= r.2 && r2 >= r.0 && x.col <= r.3 && c2 >= r.1
}
fn cover(r: Rect, x: &Cell) -> Rect {
    let (r2, c2) = end_of(x);
    (r.0.min(x.row), r.1.min(x.col), r.2.max(r2), r.3.max(c2))
}

fn link_target(at: &Pos) -> HyperlinkTarget {
    HyperlinkTarget { section: at.section as usize, para: at.paragraph as usize, cell_path: path_of(at) }
}

fn memo(result: Result<String, super::queries::memo_query::MemoError>) -> Out {
    let raw = result.map_err(|e| bad(e.message))?;
    Ok((serde_json::from_str(&raw).unwrap_or_else(|_| json!({})), None))
}

fn read_image(file: &str) -> Result<(Vec<u8>, String), HwpError> {
    const LIMIT: u64 = 64 * 1024 * 1024;
    let size = std::fs::metadata(file).map_err(|e| bad(format!("그림 파일을 열지 못했습니다: {e}")))?.len();
    if size > LIMIT { return Err(bad("64MB가 넘는 그림은 넣을 수 없습니다.")); }
    let bytes = std::fs::read(file).map_err(|e| bad(format!("그림 파일을 열지 못했습니다: {e}")))?;
    let ext = std::path::Path::new(file).extension().and_then(|e| e.to_str()).unwrap_or("").to_lowercase();
    let ext = if ext == "jpeg" { "jpg".to_string() } else { ext };
    if !["png", "jpg", "gif", "bmp", "tif", "tiff", "wmf", "emf", "svg"].contains(&ext.as_str()) { return Err(bad("넣을 수 없는 그림 형식입니다.")); }
    Ok((bytes, ext))
}

/// 그림의 원래 크기(px). 엔진이 못 읽는 형식은 화면이 잰 값(pw, ph)을 쓴다.
fn image_size(bytes: &[u8], a: &Value) -> (u32, u32) {
    super::html_table_import::image_pixel_size(bytes).filter(|x| x.0 > 0 && x.1 > 0)
        .or_else(|| vector_size(bytes))
        .or_else(|| Some((int(a, "pw", 0), int(a, "ph", 0))).filter(|x| x.0 > 0 && x.1 > 0).map(|x| (x.0 as u32, x.1 as u32)))
        .unwrap_or((400, 300))
}

/// 벡터 그림(EMF·WMF·SVG)의 크기를 96dpi 화소로 읽는다.
fn vector_size(b: &[u8]) -> Option<(u32, u32)> {
    let i32_at = |i: usize| b.get(i..i + 4).map(|x| i32::from_le_bytes([x[0], x[1], x[2], x[3]]) as f64);
    let i16_at = |i: usize| b.get(i..i + 2).map(|x| i16::from_le_bytes([x[0], x[1]]) as f64);
    let px = |w: f64, h: f64| (w.is_finite() && h.is_finite() && w >= 1.0 && h >= 1.0 && w < 100_000.0 && h < 100_000.0)
        .then(|| (w.round() as u32, h.round() as u32));
    if b.starts_with(&[1, 0, 0, 0]) && b.get(40..44) == Some(b" EMF".as_slice()) {
        // rclFrame — 0.01mm 단위.
        return px((i32_at(32)? - i32_at(24)?).abs() * 96.0 / 2540.0, (i32_at(36)? - i32_at(28)?).abs() * 96.0 / 2540.0);
    }
    if b.starts_with(&[0xD7, 0xCD, 0xC6, 0x9A]) {
        let inch = i16_at(14).filter(|n| *n > 0.0)?;
        return px((i16_at(10)? - i16_at(6)?).abs() * 96.0 / inch, (i16_at(12)? - i16_at(8)?).abs() * 96.0 / inch);
    }
    let head = String::from_utf8_lossy(&b[..b.len().min(64 * 1024)]);
    let tag = &head[head.find("<svg")?..];
    let tag = &tag[..tag.find('>')?];
    let attr = |name: &str| -> Option<&str> {
        let at = tag.match_indices(name).find(|(i, _)| tag[..*i].ends_with(char::is_whitespace) && tag[i + name.len()..].trim_start().starts_with('='))?.0;
        let rest = tag[at + name.len()..].trim_start().strip_prefix('=')?.trim_start();
        let quote = rest.chars().next().filter(|c| *c == '"' || *c == '\'')?;
        rest[1..].split(quote).next()
    };
    let length = |v: &str| -> Option<f64> {
        let v = v.trim();
        let cut = v.find(|c: char| !(c.is_ascii_digit() || c == '.')).unwrap_or(v.len());
        let unit = match v[cut..].trim() { "" | "px" => 1.0, "pt" => 96.0 / 72.0, "pc" => 16.0, "in" => 96.0, "mm" => 96.0 / 25.4, "cm" => 96.0 / 2.54, _ => return None };
        Some(v[..cut].parse::<f64>().ok()? * unit)
    };
    let view: Vec<f64> = attr("viewBox").map(|v| v.split(|c: char| c == ',' || c.is_whitespace()).filter_map(|x| x.parse().ok()).collect()).unwrap_or_default();
    let (w, h) = (attr("width").and_then(length), attr("height").and_then(length));
    let ratio = (view.len() == 4 && view[2] > 0.0 && view[3] > 0.0).then(|| view[3] / view[2]);
    match (w, h, ratio) {
        (Some(w), Some(h), _) => px(w, h),
        (Some(w), None, Some(r)) => px(w, w * r),
        (None, Some(h), Some(r)) => px(h / r, h),
        (None, None, Some(_)) => px(view[2], view[3]),
        _ => None,
    }
}

fn open(file: &str, password: &str) -> Result<DocumentCore, HwpError> {
    let bytes = std::fs::read(file).map_err(|e| bad(format!("파일을 열지 못했습니다: {e}")))?;
    if password.is_empty() { DocumentCore::from_bytes(&bytes) } else { DocumentCore::from_bytes_with_password(&bytes, password.as_bytes()) }
}

fn write_file(file: &str, bytes: &[u8]) -> Result<(), HwpError> {
    if file.is_empty() { return Err(bad("file")); }
    let part = format!("{file}.part");
    std::fs::write(&part, bytes).and_then(|_| std::fs::rename(&part, file)).map_err(|e| bad(format!("파일을 쓰지 못했습니다: {e}")))
}

