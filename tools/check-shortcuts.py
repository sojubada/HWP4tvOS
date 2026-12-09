#!/usr/bin/env python3
"""기능 원장의 단축키 충돌을 검사한다.

원장 14.0절은 **같은 키에 문맥별로 다른 기능을 걸지 않는다**고 못박았다. 그런데 사람이 적는
표에서는 그것이 지켜지는지 눈으로 알 수 없었고, 실제로 2026-12-09 검사에서 4건이 걸렸다
(⌘⇧C · ⌘G · ⌘↩ · ⌃방향).

`AP-04 단축키 설명서` 를 이 표에서 자동 생성하기로 했으므로, 표가 **기계가 읽을 수 있는
모양**이어야 한다. 그래서 구분자는 ` · ` 하나로 통일했다.

의도된 공유는 아래 ALLOWED 에 **이유와 함께** 적는다. 적지 않은 공유는 실패다.
"""
import collections
import pathlib
import re
import sys

# 한 키를 여럿이 나눠 쓰는 것이 옳은 경우. 이유 없이 넣지 않는다.
ALLOWED: dict[str, tuple[set[str], str]] = {
    "⌘S": ({"FL-03", "FL-03b"},
           "같은 명령이다. 어느 형식으로 저장할지는 문서가 정한다(설계 7.1절)"),
    "⌘⇧S": ({"FL-04", "FL-04b"},
            "〃"),
    "⌫": ({"ED-02", "ED-20", "ED-30"},
          "엔진 deleteBackward 자체가 '선택이 있으면 선택, 없으면 한 글자'다. "
          "우리가 문맥 분기를 새로 만드는 것이 아니라 엔진 의미를 그대로 쓴다"),
    "⌘C": ({"ED-07", "TB-29"},
           "엔진 copySelection 하나다. 표 안이면 셀을, 밖이면 글을 복사한다"),
    "⌘V": ({"ED-08", "TB-29"},
           "엔진 pasteText/pasteHtml 하나다. 붙일 자리는 선택이 정한다"),
    "⇥": ({"PA-20", "TB-03"},
          "표 안에서는 셀 이동, 밖에서는 수준 내리기. 한글도 같고 사용자가 아는 동작이다"),
}


def parse(path: pathlib.Path) -> list[tuple[str, str, str]]:
    rows = []
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = re.sub(r"<!--.*?-->", "", raw).strip()
        if not line.startswith("|"):
            continue
        cells = [c.strip() for c in line.strip("|").split("|")]
        while cells and cells[-1] == "":
            cells.pop()
        if len(cells) < 5:
            continue
        feature_id = re.sub(r"\*+|`", "", cells[0]).strip()
        if not re.fullmatch(r"[A-Z]{2}-\d{1,3}[a-z]?", feature_id):
            continue
        shortcut = re.sub(r"\*+", "", cells[-2]).strip()
        name = re.sub(r"\*+", "", cells[1]).strip()
        rows.append((feature_id, shortcut, name))
    return rows


def main() -> int:
    path = pathlib.Path(sys.argv[1] if len(sys.argv) > 1
                        else "docs/hwpedit-feature-matrix.md")
    rows = parse(path)
    if not rows:
        print(f"{path} 에서 기능 행을 못 찾았습니다.", file=sys.stderr)
        return 2

    owners: dict[str, list[tuple[str, str]]] = collections.defaultdict(list)
    bad_notation = []
    for feature_id, shortcut, name in rows:
        if not shortcut or shortcut == "—":
            continue
        # 옛 표기(`/` 로 나눔)가 남아 있으면 기계가 읽을 수 없다.
        if "/" in shortcut:
            bad_notation.append((feature_id, shortcut))
            continue
        for key in (part.strip() for part in shortcut.split("·")):
            if key and key != "—":
                owners[key].append((feature_id, name))

    problems = 0

    if bad_notation:
        print("표기 이상 — 단축키를 여러 개 적을 때는 ' · ' 로 나눕니다:")
        for feature_id, shortcut in bad_notation:
            print(f"  {feature_id}: {shortcut}")
        problems += len(bad_notation)

    shared = {k: v for k, v in owners.items() if len(v) > 1}
    for key, holders in sorted(shared.items()):
        ids = {feature_id for feature_id, _ in holders}
        allowed = ALLOWED.get(key)
        if allowed and ids <= allowed[0]:
            print(f"공유(의도) {key:10} {' · '.join(sorted(ids))} — {allowed[1]}")
            continue
        print(f"충돌 {key:10} " + " ↔ ".join(f"{f} {n}" for f, n in holders))
        problems += 1

    total_keys = len(owners)
    print(f"\n단축키 {total_keys}개 · 기능 {len(rows)}개 · 문제 {problems}건")
    if problems:
        print("원장 14.0절: 같은 키에 문맥별로 다른 기능을 걸지 않습니다.", file=sys.stderr)
        print("의도된 공유라면 tools/check-shortcuts.py 의 ALLOWED 에 이유와 함께 적으십시오.",
              file=sys.stderr)
        return 1
    print("충돌 없음")
    return 0


if __name__ == "__main__":
    sys.exit(main())
