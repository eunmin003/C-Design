"""
꽉BBANG - 치안 시설(CCTV, 보안등) CSV → facility 테이블 적재 (안양시만)

전국 표준데이터 CSV를 받아서 안양시 것만 골라 넣어요.
점수에는 쓰지 않고, 지도에 아이콘으로 보여 주는 용도예요.

사용법 (backend 폴더에서)
    python load_facility.py cctv  CCTV파일.csv
    python load_facility.py light 보안등파일.csv

같은 종류를 다시 넣으면 그 종류의 기존 데이터를 지우고 새로 넣어요.
"""
import csv
import json
import os
import sys
import time
from datetime import date

import psycopg2
import requests
from dotenv import load_dotenv

load_dotenv()
DB = dict(
    host=os.getenv("DB_HOST", "localhost"),
    port=int(os.getenv("DB_PORT", "5432")),
    dbname=os.getenv("DB_NAME", "kkwakbbang"),
    user=os.getenv("DB_USER", "postgres"),
    password=os.getenv("DB_PASSWORD"),
)

KINDS = {"cctv": "CCTV", "light": "보안등"}

NAVER_ID = os.getenv("NAVER_CLIENT_ID")
NAVER_SECRET = os.getenv("NAVER_CLIENT_SECRET")
GEOCODE_URL = "https://maps.apigw.ntruss.com/map-geocode/v2/geocode"
_geo_cache = {}


_geo_stats = {"tried": 0, "found": 0, "errors": 0, "last_error": ""}
CACHE_FILE = "geocode_cache.json"  # 한 번 찾은 주소 좌표를 저장 → 다시 실행할 때 빠름

CREATE_SQL = """
CREATE TABLE IF NOT EXISTS facility (
    facility_id  BIGSERIAL PRIMARY KEY,
    kind         VARCHAR(10) NOT NULL,
    address      VARCHAR(200),
    purpose      VARCHAR(50),
    count        INT,
    base_date    DATE,
    geom         GEOMETRY(Point, 4326) NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_facility_geom ON facility USING GIST (geom);
CREATE INDEX IF NOT EXISTS idx_facility_kind ON facility (kind);
"""


def load_cache():
    try:
        with open(CACHE_FILE, encoding="utf-8") as f:
            _geo_cache.update({k: tuple(v) if v else None for k, v in json.load(f).items()})
        print(f"저장해 둔 주소 좌표 {len(_geo_cache):,}개를 불러왔어요")
    except (FileNotFoundError, ValueError):
        pass


def save_cache():
    with open(CACHE_FILE, "w", encoding="utf-8") as f:
        json.dump(_geo_cache, f, ensure_ascii=False)


def geocode(address):
    """좌표가 없는 시설의 주소 → (위도, 경도). 네이버 지오코딩, 같은 주소는 한 번만 요청"""
    if not (NAVER_ID and NAVER_SECRET) or not address:
        return None
    if address in _geo_cache:
        return _geo_cache[address]

    _geo_stats["tried"] += 1
    point = None
    failed = False  # 오류(시간 초과 등)면 저장하지 않고 다음 실행 때 다시 시도
    try:
        res = requests.get(
            GEOCODE_URL,
            params={"query": address},
            headers={"x-ncp-apigw-api-key-id": NAVER_ID, "x-ncp-apigw-api-key": NAVER_SECRET,
                     "Accept": "application/json"},
            timeout=5,
        )
        if res.status_code == 200:
            addrs = res.json().get("addresses") or []
            if addrs:
                point = (float(addrs[0]["y"]), float(addrs[0]["x"]))
                _geo_stats["found"] += 1
        else:
            failed = True
            _geo_stats["errors"] += 1
            _geo_stats["last_error"] = f"HTTP {res.status_code}: {res.text[:150]}"
    except (requests.RequestException, ValueError) as e:
        failed = True
        _geo_stats["errors"] += 1
        _geo_stats["last_error"] = type(e).__name__

    # 진행 상황
    t = _geo_stats["tried"]
    if t % 50 == 0:
        print(f"  지오코딩 {t}건 (찾음 {_geo_stats['found']}, 오류 {_geo_stats['errors']})", flush=True)
    # 처음 20건이 전부 오류면 더 해도 소용없으니 멈춤
    if t == 20 and _geo_stats["errors"] == 20:
        sys.exit(f"\n네이버 지오코딩이 계속 실패해요. 마지막 오류: {_geo_stats['last_error']}\n이 내용을 보내 주세요.")

    if not failed:
        _geo_cache[address] = point
    time.sleep(0.05)
    return point


def read_csv(path):
    """한글 CSV는 인코딩이 제각각이라 차례로 시도"""
    for enc in ("utf-8-sig", "cp949", "euc-kr"):
        try:
            with open(path, encoding=enc, newline="") as f:
                rows = list(csv.DictReader(f))
            print(f"파일 읽기 성공 (인코딩 {enc}, {len(rows):,}행)")
            return rows
        except UnicodeDecodeError:
            continue
    sys.exit("파일 인코딩을 읽을 수 없어요.")


def find_col(headers, *keywords, exclude=()):
    """열 이름에 keyword가 들어간 첫 번째 열"""
    for kw in keywords:
        for h in headers:
            if kw in h and not any(x in h for x in exclude):
                return h
    return None


def to_float(v):
    try:
        return float(str(v).strip())
    except (TypeError, ValueError):
        return None


def to_int(v):
    try:
        return int(float(str(v).replace(",", "").strip()))
    except (TypeError, ValueError):
        return None


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in KINDS:
        sys.exit("사용법: python load_facility.py [cctv|light] 파일.csv")
    kind = KINDS[sys.argv[1]]
    rows = read_csv(sys.argv[2])
    load_cache()
    if not rows:
        sys.exit("빈 파일이에요.")

    headers = list(rows[0].keys())
    col = {
        "lat": find_col(headers, "위도"),
        "lng": find_col(headers, "경도"),
        "road": find_col(headers, "도로명주소", "도로명"),
        "jibun": find_col(headers, "지번주소", "지번"),
        "agency": find_col(headers, "관리기관명", "기관명"),
        "purpose": find_col(headers, "설치목적", "설치형태"),
        "count": find_col(headers, "카메라대수", "설치개수", "대수", "개수"),
        "date": find_col(headers, "데이터기준일자", "기준일자"),
    }
    print("찾은 열:", {k: v for k, v in col.items() if v})
    if not (col["lat"] and col["lng"]):
        sys.exit(f"위도/경도 열을 못 찾았어요. 파일의 열 이름: {headers}")

    def is_anyang(r):
        """주소·기관명에 안양시/만안구/동안구가 있거나, 글자 정보가 아예 없으면 일단 통과
        (최종 판단은 아래 좌표 범위로)"""
        text = " ".join(str(r.get(col[k]) or "") for k in ("road", "jibun", "agency") if col[k]).strip()
        if not text:
            return True
        return any(w in text for w in ("안양시", "만안구", "동안구"))

    data = []
    dropped = {"안양시 아님": 0, "좌표 없음(주소로도 못 찾음)": 0, "좌표가 안양시 밖": 0}
    geocoded = 0
    no_coord_total = sum(
        1 for r in rows
        if not to_float(r.get(col["lat"])) or not to_float(r.get(col["lng"]))
    )
    if no_coord_total and NAVER_ID:
        print(f"좌표 없는 {no_coord_total:,}건은 주소로 좌표를 찾아요 (몇 분 걸려요)", flush=True)
    for r in rows:
        if not is_anyang(r):
            dropped["안양시 아님"] += 1
            continue
        lat, lng = to_float(r.get(col["lat"])), to_float(r.get(col["lng"]))
        if not lat or not lng:
            # 좌표가 없으면 주소로 찾기 (도로명 → 지번 순서)
            point = None
            for k in ("road", "jibun"):
                addr = (r.get(col[k]) or "").strip() if col[k] else ""
                if addr:
                    if "안양시" not in addr:
                        addr = "경기도 안양시 " + addr
                    point = geocode(addr)
                    if point:
                        break
            if not point:
                dropped["좌표 없음(주소로도 못 찾음)"] += 1
                continue
            lat, lng = point
            geocoded += 1
        if not (37.33 < lat < 37.45 and 126.86 < lng < 127.00):  # 안양시 주변 범위
            dropped["좌표가 안양시 밖"] += 1
            continue
        address = (r.get(col["road"]) if col["road"] else None) or (r.get(col["jibun"]) if col["jibun"] else None)
        base = r.get(col["date"]) if col["date"] else None
        try:
            base = date.fromisoformat(base.strip()) if base else None
        except ValueError:
            base = None
        data.append((
            kind,
            (address or "").strip()[:200] or None,
            (r.get(col["purpose"]) or "").strip()[:50] or None if col["purpose"] else None,
            to_int(r.get(col["count"])) if col["count"] else None,
            base,
            lng, lat,
        ))

    print(f"안양시 {kind}: {len(data):,}곳")
    save_cache()
    if geocoded:
        print(f"  그중 주소로 좌표를 채운 것: {geocoded:,}곳")
    if _geo_stats["errors"]:
        print(f"  ⚠ 지오코딩 오류 {_geo_stats['errors']}건 (마지막 오류: {_geo_stats['last_error']})")
        print("    → 한 번 더 실행하면 오류 난 것만 다시 시도해요")
    print("  빠진 것:", {k: v for k, v in dropped.items() if v} or "없음")
    if not data:
        sys.exit("안양시 데이터가 0건이에요. 파일이 맞는지 확인해 주세요.")

    conn = psycopg2.connect(**DB)
    cur = conn.cursor()
    cur.execute(CREATE_SQL)
    cur.execute("DELETE FROM facility WHERE kind = %s", (kind,))
    cur.executemany("""
        INSERT INTO facility (kind, address, purpose, count, base_date, geom)
        VALUES (%s, %s, %s, %s, %s, ST_SetSRID(ST_MakePoint(%s, %s), 4326))
    """, data)
    conn.commit()
    cur.execute("SELECT kind, COUNT(*) FROM facility GROUP BY kind")
    print("\n완료! 현재 facility 테이블:")
    for k, n in cur.fetchall():
        print(f"  {k}: {n:,}곳")
    cur.close()
    conn.close()


if __name__ == "__main__":
    main()
