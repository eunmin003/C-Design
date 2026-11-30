"""
꽉BBANG - 국토부 전월세 실거래가(안양시) 수집 → rent_transaction 테이블 적재

사용법
    python collect.py        # 최근 12개월 수집
    python collect.py 1      # 최근 1개월만 (처음 테스트할 때)

필요한 것: 같은 폴더의 .env 파일 (DATA_GO_KR_KEY, DB_PASSWORD)
"""
import os
import sys
import time
import xml.etree.ElementTree as ET
from datetime import date

import psycopg2
import requests
from dotenv import load_dotenv

load_dotenv()

SERVICE_KEY = os.getenv("DATA_GO_KR_KEY")  # 공공데이터포털 '일반 인증키(Decoding)'
DB = dict(
    host=os.getenv("DB_HOST", "localhost"),
    port=int(os.getenv("DB_PORT", "5432")),
    dbname=os.getenv("DB_NAME", "kkwakbbang"),
    user=os.getenv("DB_USER", "postgres"),
    password=os.getenv("DB_PASSWORD"),
)

# 안양시 시군구 코드
SIGUNGU = {"41171": "만안구", "41173": "동안구"}

# (data_source 테이블의 source_id, API 주소, 기본 주택유형)
APIS = [
    (1, "https://apis.data.go.kr/1613000/RTMSDataSvcSHRent/getRTMSDataSvcSHRent", "단독다가구"),
    (2, "https://apis.data.go.kr/1613000/RTMSDataSvcOffiRent/getRTMSDataSvcOffiRent", "오피스텔"),
    (3, "https://apis.data.go.kr/1613000/RTMSDataSvcRHRent/getRTMSDataSvcRHRent", "연립다세대"),
]

INSERT_SQL = """
INSERT INTO rent_transaction
    (source_id, dedup_key, sigungu_code, dong, jibun, house_type,
     deposit, rent, area_m2, build_year, contract_date, loc_unit)
VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
ON CONFLICT (dedup_key) DO NOTHING
"""


def recent_months(n):
    """지난달부터 거꾸로 n개월 (예: ['202610', '202609', ...])"""
    y, m = date.today().year, date.today().month
    months = []
    for _ in range(n):
        m -= 1
        if m == 0:
            y, m = y - 1, 12
        months.append(f"{y}{m:02d}")
    return months


def to_int(text):
    text = (text or "").replace(",", "").strip()
    return int(float(text)) if text else None


def to_float(text):
    text = (text or "").replace(",", "").strip()
    return float(text) if text else None


def get_with_retry(url, params, tries=3):
    """연결이 잠깐 끊겨도 최대 3번까지 다시 시도"""
    for attempt in range(1, tries + 1):
        try:
            res = requests.get(url, params=params, timeout=30)
            res.raise_for_status()
            return res
        except requests.RequestException as e:
            if attempt == tries:
                # 오류 메시지에 인증키가 찍히지 않게 종류만 표시
                raise RuntimeError(f"연결 실패 ({type(e).__name__}), {tries}번 시도함") from None
            time.sleep(3 * attempt)


def fetch(url, lawd_cd, deal_ymd):
    """API 한 번(구 1개 + 1개월) 호출. 1000건 넘으면 다음 페이지까지 받음"""
    items, page = [], 1
    while True:
        res = get_with_retry(
            url,
            {
                "serviceKey": SERVICE_KEY,
                "LAWD_CD": lawd_cd,
                "DEAL_YMD": deal_ymd,
                "numOfRows": 1000,
                "pageNo": page,
            },
        )
        root = ET.fromstring(res.content)

        code = root.findtext(".//resultCode")
        if code not in ("000", "00"):
            msg = root.findtext(".//resultMsg") or root.findtext(".//returnAuthMsg") or res.text[:200]
            raise RuntimeError(f"API 오류 ({code}): {msg}")

        page_items = [{c.tag: (c.text or "").strip() for c in item} for item in root.iter("item")]
        items.extend(page_items)

        total = int(root.findtext(".//totalCount") or 0)
        if not page_items or len(items) >= total:
            return items
        page += 1


def to_row(item, source_id, default_type, lawd_cd):
    """API 항목 1개 → DB 한 줄. 필수값이 없으면 None"""
    deposit = to_int(item.get("deposit"))
    rent = to_int(item.get("monthlyRent"))
    y, m, d = item.get("dealYear"), item.get("dealMonth"), item.get("dealDay")
    if deposit is None or rent is None or not (y and m and d):
        return None

    contract = date(int(y), int(m), int(d))
    dong = item.get("umdNm", "")
    jibun = item.get("jibun") or None
    area = to_float(item.get("excluUseAr") or item.get("totalFloorAr"))
    house_type = item.get("houseType") or default_type
    build_year = to_int(item.get("buildYear"))
    floor = item.get("floor", "")

    # 같은 거래가 두 번 들어가지 않게 하는 기준
    dedup_key = "|".join([
        str(source_id), lawd_cd, dong, jibun or "", contract.isoformat(),
        str(deposit), str(rent), str(area or ""), floor,
    ])[:120]

    loc_unit = "jibun" if jibun else "dong"
    return (source_id, dedup_key, lawd_cd, dong, jibun, house_type,
            deposit, rent, area, build_year, contract, loc_unit)


def main():
    if not SERVICE_KEY or not DB["password"]:
        sys.exit(".env 파일에 DATA_GO_KR_KEY와 DB_PASSWORD를 넣어 주세요.")

    n_months = int(sys.argv[1]) if len(sys.argv) > 1 else 12
    months = recent_months(n_months)
    print(f"수집 기간: {months[-1]} ~ {months[0]} ({n_months}개월)\n")

    conn = psycopg2.connect(**DB)
    cur = conn.cursor()
    cur.execute("SELECT COUNT(*) FROM rent_transaction")
    before = cur.fetchone()[0]

    for source_id, url, default_type in APIS:
        for lawd_cd, gu in SIGUNGU.items():
            for ymd in months:
                try:
                    items = fetch(url, lawd_cd, ymd)
                except Exception as e:
                    print(f"  [실패] {default_type} {gu} {ymd}: {e}")
                    continue
                rows = [r for r in (to_row(it, source_id, default_type, lawd_cd) for it in items) if r]
                if rows:
                    cur.executemany(INSERT_SQL, rows)
                    conn.commit()
                print(f"  {default_type:6} {gu} {ymd}: {len(rows)}건")
                time.sleep(0.2)  # API에 너무 빨리 요청하지 않게

    cur.execute("UPDATE data_source SET base_date = %s", (date.today(),))
    conn.commit()

    cur.execute("SELECT COUNT(*) FROM rent_transaction")
    after = cur.fetchone()[0]
    cur.close()
    conn.close()
    print(f"\n완료! 새로 저장 {after - before}건 (전체 {after}건)")


if __name__ == "__main__":
    main()
