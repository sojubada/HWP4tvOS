import XCTest
@testable import HWP4tvOS

/// 요청 JSON 이 상류 계약과 글자 그대로 맞는지 본다.
///
/// 엔진도 기기도 샘플 문서도 필요 없다 — **CI 에서 바로 돌고, 바로 빨개진다.**
/// 상류가 요청·좌표 타입에 `deny_unknown_fields` 를 걸어 두었으므로 키 이름 하나가 틀리면
/// 요청 전체가 거부된다. 그 실패를 기기까지 가져가지 않으려고 여기서 막는다.
///
/// 비교 기준은 추측이 아니라 상류 소스다(bindings/Native/src/session.rs 의
/// `#[serde(tag = "op", rename_all = "camelCase", rename_all_fields = "camelCase",
/// deny_unknown_fields)]`). 근거는 docs/hwpedit-session-abi-contract.md.
final class RhwpRequestEncodingTests: XCTestCase {

    private func json(_ req: RhwpRequest) throws -> [String: Any] {
        let data = try JSONEncoder().encode(req)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            XCTFail("요청이 JSON 객체가 아닙니다: \(req.op)")
            return [:]
        }
        return object
    }

    // MARK: - 갈래 이름 키

    func test_갈래키는_op_이고_type_이_아니다() throws {
        let object = try json(.hitTest(page: 1, x: 200, y: 300))
        XCTAssertEqual(object["op"] as? String, "hitTest")
        XCTAssertNil(object["type"], "상류는 tag = \"op\" 다. type 로 보내면 거부된다")
    }

    func test_갈래이름은_소문자로_시작한다() throws {
        // rename_all = "camelCase" → PascalCase 로 보내면 거부된다.
        let samples: [RhwpRequest] = [
            .prepareSave(format: .hwpx),
            .selectionRects(selection: .init(caretAt: .init())),
            .isFrameCurrent(revision: 1, fontGeneration: 2),
            .setRasterCacheLimit(maxBytes: 1024),
            .renderTiledRegion(page: 1, x: 0, y: 0, width: 10, height: 10, scale: 1)
        ]
        for req in samples {
            let object = try json(req)
            let op = try XCTUnwrap(object["op"] as? String)
            XCTAssertEqual(op, req.op)
            let first = try XCTUnwrap(op.first)
            XCTAssertTrue(first.isLowercase, "op 가 대문자로 시작합니다: \(op)")
        }
    }

    // MARK: - 좌표 필드 이름

    func test_위치_필드는_section_paragraph_scalarOffset_cellPath() throws {
        let object = try json(.caret(position: .init(section: 0, paragraph: 3, scalarOffset: 7)))
        let position = try XCTUnwrap(object["position"] as? [String: Any])
        XCTAssertEqual(Set(position.keys), ["section", "paragraph", "scalarOffset", "cellPath"])
        XCTAssertEqual(position["paragraph"] as? Int, 3)
        XCTAssertEqual(position["scalarOffset"] as? Int, 7)
        // cellPath 는 기본값이 없다 — 비어 있어도 반드시 실려야 한다.
        XCTAssertNotNil(position["cellPath"] as? [Any])
        // 흔히 틀리는 이름들이 섞여 들어가면 안 된다.
        XCTAssertNil(position["sectionIndex"])
        XCTAssertNil(position["paragraphIndex"])
        XCTAssertNil(position["charOffset"])
    }

    func test_셀경로는_control_cell_paragraph() throws {
        let inCell = RhwpTextPosition(
            section: 0, paragraph: 2, scalarOffset: 0,
            cellPath: [.init(control: 1, cell: 4, paragraph: 0)])
        let object = try json(.caret(position: inCell))
        let position = try XCTUnwrap(object["position"] as? [String: Any])
        let path = try XCTUnwrap(position["cellPath"] as? [[String: Any]])
        XCTAssertEqual(Set(path[0].keys), ["control", "cell", "paragraph"])
    }

    // MARK: - 편집 명령은 객체다

    func test_executeCommand_는_중첩객체로_싣는다() throws {
        let object = try json(.executeCommand(command: .moveLeft(extendSelection: true),
                                              expectedRevision: 12))
        XCTAssertEqual(object["op"] as? String, "executeCommand")
        XCTAssertEqual(object["expectedRevision"] as? Int, 12)
        // 낱말 하나가 아니라 객체다. 상류가 tag = "command" 로 내부 태깅했다.
        let command = try XCTUnwrap(object["command"] as? [String: Any],
                                    "command 는 문자열이 아니라 객체다")
        XCTAssertEqual(command["command"] as? String, "moveLeft")
        XCTAssertEqual(command["extendSelection"] as? Bool, true)
    }

    func test_세로이동_명령은_preferredX_를_반드시_싣는다() throws {
        // preferred_x 에는 serde(default) 가 없다 → 없으면 거부된다. null 이라도 보내야 한다.
        let object = try json(.executeCommand(command: .moveUp(extendSelection: false, preferredX: nil),
                                              expectedRevision: 1))
        let command = try XCTUnwrap(object["command"] as? [String: Any])
        XCTAssertTrue(command.keys.contains("preferredX"),
                      "moveUp 에 preferredX 키가 없습니다 — 상류가 거부합니다")
        XCTAssertTrue(command["preferredX"] is NSNull)
    }

    func test_빈_명령에는_없는_필드를_넣지_않는다() throws {
        // deny_unknown_fields — deleteBackward 는 필드가 없는 갈래다.
        let object = try json(.executeCommand(command: .deleteBackward, expectedRevision: 1))
        let command = try XCTUnwrap(object["command"] as? [String: Any])
        XCTAssertEqual(Set(command.keys), ["command"])
    }

    // MARK: - 조합

    func test_조합시작은_글자를_받지_않는다() throws {
        // 상류 BeginComposition 은 expected_revision 하나뿐이다.
        let object = try json(.beginComposition(expectedRevision: 5))
        XCTAssertEqual(Set(object.keys), ["op", "expectedRevision"])
        XCTAssertNil(object["text"], "beginComposition 에 text 를 넣으면 거부된다")
    }

    func test_조합갱신은_compositionId_를_동반한다() throws {
        let object = try json(.updateComposition(compositionId: 9, text: "가", expectedRevision: 5))
        XCTAssertEqual(object["compositionId"] as? Int, 9)
        XCTAssertEqual(object["text"] as? String, "가")
        XCTAssertEqual(object["expectedRevision"] as? Int, 5)
    }

    // MARK: - 저장 · 글꼴

    func test_저장형식은_소문자다() throws {
        let object = try json(.prepareSave(format: .hwpx))
        XCTAssertEqual(object["format"] as? String, "hwpx")   // rename_all = "lowercase"
    }

    func test_저장토큰은_숫자다() throws {
        // NativeSaveToken 은 serde(transparent) 인 u64 다. 객체로 싸면 거부된다.
        let object = try json(.acknowledgeSave(token: 3))
        XCTAssertEqual(object["token"] as? Int, 3)
        XCTAssertFalse(object["token"] is [String: Any])
    }

    func test_setFonts_는_environment_를_null_로_싣는다() throws {
        let object = try json(.setFonts(paths: ["/a/b.ttf"]))
        XCTAssertEqual(object["paths"] as? [String], ["/a/b.ttf"])
        XCTAssertTrue(object["environment"] is NSNull,
                      "environment 는 Option<FontEnvironment> 다. 문자열을 넣으면 거부된다")
    }

    func test_세로이동_조회는_방향을_소문자로_싣는다() throws {
        let object = try json(.moveVertical(position: .init(), direction: .down, preferredX: 120))
        XCTAssertEqual(object["direction"] as? String, "down")
        XCTAssertEqual(object["preferredX"] as? Double, 120)
    }

    // MARK: - 변경 요청은 리비전을 동반한다

    func test_모든_변경요청은_expectedRevision_을_싣는다() throws {
        let mutating: [RhwpRequest] = [
            .beginEdit(selection: .init(caretAt: .init()), expectedRevision: 1),
            .setSelection(selection: .init(caretAt: .init()), expectedRevision: 1),
            .replaceSelection(text: "가", expectedRevision: 1),
            .pasteText(text: "가", expectedRevision: 1),
            .pasteHtml(html: "<p/>", expectedRevision: 1),
            .cutSelection(expectedRevision: 1),
            .beginComposition(expectedRevision: 1),
            .updateComposition(compositionId: 1, text: "가", expectedRevision: 1),
            .commitComposition(compositionId: 1, expectedRevision: 1),
            .cancelComposition(compositionId: 1, expectedRevision: 1),
            .focusLost(policy: .commit, expectedRevision: 1),
            .undo(expectedRevision: 1),
            .redo(expectedRevision: 1),
            .clearHistory(expectedRevision: 1)
        ]
        for req in mutating {
            let object = try json(req)
            XCTAssertNotNil(object["expectedRevision"], "\(req.op) 에 expectedRevision 이 없습니다")
            XCTAssertTrue(req.isMutating, "\(req.op) 가 isMutating 이 아닙니다")
        }
    }

    func test_읽기요청은_변경으로_분류되지_않는다() throws {
        let readOnly: [RhwpRequest] = [
            .info, .fontState, .pageSize(page: 1),
            .hitTest(page: 1, x: 0, y: 0),
            .caret(position: .init()),
            .render(page: 1, scale: 2),
            .isFrameCurrent(revision: 1, fontGeneration: 1),
            .prepareSave(format: .hwpx)
        ]
        for req in readOnly {
            XCTAssertFalse(req.isMutating, "\(req.op) 가 변경 요청으로 분류됐습니다")
        }
    }

    // MARK: - 응답 키

    func test_요청마다_꺼낼_응답키를_안다() {
        XCTAssertEqual(RhwpRequest.hitTest(page: 1, x: 0, y: 0).payloadKey, "hit")
        XCTAssertEqual(RhwpRequest.caret(position: .init()).payloadKey, "caret")
        XCTAssertEqual(RhwpRequest.selectionRects(selection: .init(caretAt: .init())).payloadKey,
                       "rects")
        XCTAssertEqual(RhwpRequest.moveVertical(position: .init(),
                                                direction: .up,
                                                preferredX: nil).payloadKey, "movement")
        XCTAssertEqual(RhwpRequest.pageSize(page: 1).payloadKey, "size")
        XCTAssertEqual(RhwpRequest.undo(expectedRevision: 1).payloadKey, "outcome")
        // 평평하게 실려 오는 것들
        XCTAssertNil(RhwpRequest.info.payloadKey)
        XCTAssertNil(RhwpRequest.render(page: 1, scale: 1).payloadKey)
        XCTAssertNil(RhwpRequest.prepareSave(format: .hwp).payloadKey)
    }
}
