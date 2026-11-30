"""
꽉BBANG - 자연어 변환 평가 (eval_set.json 30문장)

    python nl_eval.py                  # 기본 문장 (eval_set.json)
    python nl_eval.py eval_hard.json   # 어려운 문장

지표
  - JSON 통과율: 오류 없이 조건으로 바뀐 비율
  - 목적지 일치율: 정답 목적지(없으면 '없음')와 같은 비율
  - 중요도 방향 일치율: 정답에 '가장 중요한 기준'이 있는 문장만, 그 기준이 혼자 가장 높게 나왔는지
  - 숫자 조건 일치율: 정답에 월세·거리·평수 숫자가 있는 문장만, 그 숫자가 맞았는지
결과는 nl_eval_result.csv 에 저장 (보고서용)
"""
import csv
import json
import sys
import time

import nl

DELAY = 6.5  # 무료 등급 분당 호출 한도를 넘지 않게 (30문장 ≈ 3~4분)


def top_criterion(importance):
    best = max(importance.values())
    tops = [k for k, v in importance.items() if v == best]
    return tops[0] if len(tops) == 1 else None


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else "eval_set.json"
    cases = json.load(open(path, encoding="utf-8"))
    print(f"평가 파일: {path} ({len(cases)}문장)\n")
    rows = []
    n_ok = n_dest = 0
    n_top = n_top_total = 0
    n_num = n_num_total = 0

    for i, c in enumerate(cases, 1):
        row = {"no": i, "text": c["text"], "error": "", "dest_ok": "", "top_ok": "", "num_ok": "", "output": ""}
        try:
            r = nl.parse(c["text"])
            n_ok += 1
            row["output"] = json.dumps(
                {k: r[k] for k in ("destination_id", "max_rent", "max_distance_m", "min_pyeong", "importance")},
                ensure_ascii=False,
            )
            dest_ok = r["destination_id"] == c["destination"]
            n_dest += dest_ok
            row["dest_ok"] = dest_ok

            if c.get("top"):
                n_top_total += 1
                top_ok = top_criterion(r["importance"]) == c["top"]
                n_top += top_ok
                row["top_ok"] = top_ok

            nums = [k for k in ("max_rent", "max_distance_m", "min_pyeong") if k in c]
            if nums:
                n_num_total += 1
                num_ok = all(r[k] is not None and abs(float(r[k]) - c[k]) < 0.01 for k in nums)
                n_num += num_ok
                row["num_ok"] = num_ok
        except nl.NLError as e:
            row["error"] = str(e)
            if "GEMINI_API_KEY" in str(e) or "모델" in str(e):
                raise SystemExit(f"설정 문제로 멈춰요: {e}")

        mark = "X" if row["error"] or row["dest_ok"] is False or row["top_ok"] is False or row["num_ok"] is False else "O"
        print(f"{i:2}. [{mark}] {c['text']}", flush=True)
        if mark == "X":
            print(f"      → {row['error'] or row['output']}")
        rows.append(row)
        time.sleep(DELAY)

    total = len(cases)
    pct = lambda a, b: f"{a / b * 100:.1f}% ({a}/{b})" if b else "-"
    print("\n===== 결과 =====")
    print("JSON 통과율        :", pct(n_ok, total))
    print("목적지 일치율      :", pct(n_dest, total))
    print("중요도 방향 일치율 :", pct(n_top, n_top_total))
    print("숫자 조건 일치율   :", pct(n_num, n_num_total))
    print(f"모델: {nl.GEMINI_MODEL}")

    out = "nl_eval_result.csv" if path == "eval_set.json" else path.replace(".json", "_result.csv")
    with open(out, "w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    print(f"자세한 결과: {out}")


if __name__ == "__main__":
    main()
