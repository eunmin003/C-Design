"""
꽉BBANG - 전국보안등정보표준데이터 API → 안양시만 골라 light.csv 로 저장

받은 뒤에는 기존 코드로 DB에 넣어요.
    python fetch_light.py
    python load_facility.py light light.csv

먼저 '경기도 안양시' 조건으로 빠르게 받아 보고,
0건이면 전국을 전부 받아서 안양시만 골라요(조금 오래 걸려요).

필요한 것: .env 의 DATA_GO_KR_KEY (실거래가와 같은 키, 이 API도 활용신청 필요)
"""
import csv
import os
import sys
import time

import requests
from dotenv import load_dotenv

load_dotenv()
SERVICE_KEY = os.getenv("DATA_GO_KR_KEY")
URL = "https://api.data.go.kr/openapi/tn_pubr_public_scrty_lmp_api"
ROWS = 1000

# API 항목 이름 → load_facility.py 가 알아보는 한글 열 이름
COLUMNS = {
    "lmpLcNm": "보안등위치명",
    "installationCo": "설치개수",
    "rdnmadr": "소재지도로명주소",
    "lnmadr": "소재지지번주소",
    "latitude": "위도",
    "longitude": "경도",
    "installationYear": "설치연도",
    "installationType": "설치형태",
    "institutionNm": "관리기관명",
    "referenceDate": "데이터기준일자",
}


def get_page(page, extra=None):
    params = {"serviceKey": SERVICE_KEY, "pageNo": page, "numOfRows": ROWS, "type": "json"}
    params.update(extra or {})
    for attempt in range(3):
        try:
            res = requests.get(URL, params=params, timeout=30)
            res.raise_for_status()
            data = res.json()
            break
        except (requests.RequestException, ValueError) as e:
            if attempt == 2:
                # 인증키가 오류 메시지에 찍히지 않게 종류만 표시
                raise RuntimeError(f"요청 실패 ({type(e).__name__}). 응답: {res.text[:200] if 'res' in locals() else ''}") from None
            time.sleep(3 * (attempt + 1))

    data = data.get("response") or data  # {"response": {...}} 이든 바로 {"header":..., "body":...} 이든 처리
    header = data.get("header") or {}
    if not header:
        # 예상과 다른 모양의 응답 → 서버가 보낸 내용을 그대로 보여 줌 (인증키는 가림)
        raw = res.text.replace(SERVICE_KEY, "***")[:500]
        raise RuntimeError(f"예상과 다른 응답이에요. 서버 응답 내용:\n{raw}")
    if header.get("resultCode") not in ("00", "000", "03"):  # 03 = 데이터 없음
        raise RuntimeError(f"API 오류 ({header.get('resultCode')}): {header.get('resultMsg')}")
    body = data.get("body") or {}
    items = body.get("items") or []
    if isinstance(items, dict):  # 응답 모양이 {"item": [...]} 인 경우
        items = items.get("item") or []
    if isinstance(items, dict):
        items = [items]
    return items, int(body.get("totalCount") or 0)


def is_anyang(item):
    text = " ".join(str(item.get(k) or "") for k in ("rdnmadr", "lnmadr", "institutionNm", "insttNm"))
    return "안양시" in text


def collect(extra=None, label=""):
    items, total = get_page(1, extra)
    print(f"{label} 전체 {total:,}건")
    if total == 0:
        return []
    pages = (total + ROWS - 1) // ROWS
    result = [it for it in items if is_anyang(it)]
    for p in range(2, pages + 1):
        page_items, _ = get_page(p, extra)
        result += [it for it in page_items if is_anyang(it)]
        if p % 20 == 0 or p == pages:
            print(f"  {p}/{pages} 페이지 (안양시 {len(result):,}건)")
        time.sleep(0.1)
    return result


def main():
    if not SERVICE_KEY:
        sys.exit(".env 에 DATA_GO_KR_KEY 를 넣어 주세요.")

    # ① 기관명(insttNm)으로 빠르게 — 안양시, 만안구, 동안구를 각각 받아서 합침
    found, seen = [], set()
    for name in ("경기도 안양시", "경기도 안양시 만안구", "경기도 안양시 동안구"):
        try:
            items = collect({"insttNm": name}, f"[빠른 방법] 기관명='{name}'")
        except RuntimeError as e:
            print(f"  빠른 방법 실패: {e}")
            continue
        for it in items:
            key = (it.get("lmpLcNm"), it.get("latitude"), it.get("longitude"))
            if key not in seen:
                seen.add(key)
                found.append(it)

    # ② 안 되면 전국 전체를 받아서 고르기
    if not found:
        print("\n빠른 방법으로 못 찾아서 전국 데이터를 전부 받아 안양시만 골라요. (몇 분 걸려요)")
        try:
            found = collect(None, "[전체 받기]")
        except RuntimeError as e:
            sys.exit(f"\n{e}\n\n위 내용을 캡처해서 보내 주세요.")

    if not found:
        sys.exit("안양시 보안등을 찾지 못했어요. 미리보기 화면을 캡처해서 보내 주세요.")

    print(f"\n받은 항목 이름 예시: {list(found[0].keys())}")
    with open("light.csv", "w", encoding="utf-8-sig", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(COLUMNS.values()))
        writer.writeheader()
        for it in found:
            writer.writerow({kr: it.get(en, "") for en, kr in COLUMNS.items()})
    print(f"완료! 안양시 보안등 {len(found):,}건 → light.csv")
    print("다음: python load_facility.py light light.csv")


if __name__ == "__main__":
    main()
