"""
꽉BBANG - 실거래 주소 → 좌표 변환 (네이버 Geocoding)

- 번지가 있는 거래(오피스텔·다세대·연립): '안양시 ○○구 ○○동 번지'로 정확한 좌표
- 번지가 없는 거래(단독·다가구): '안양시 ○○구 ○○동'으로 동 중심 좌표 (위치 대략)

사용법
    python geocode.py

이미 좌표가 있는 건 건너뛰므로 여러 번 실행해도 괜찮아요.
필요한 것: .env 에 NAVER_CLIENT_ID, NAVER_CLIENT_SECRET, DB_PASSWORD
"""
import os
import sys
import time

import psycopg2
import requests
from dotenv import load_dotenv

load_dotenv()

NAVER_ID = os.getenv("NAVER_CLIENT_ID")
NAVER_SECRET = os.getenv("NAVER_CLIENT_SECRET")
DB = dict(
    host=os.getenv("DB_HOST", "localhost"),
    port=int(os.getenv("DB_PORT", "5432")),
    dbname=os.getenv("DB_NAME", "kkwakbbang"),
    user=os.getenv("DB_USER", "postgres"),
    password=os.getenv("DB_PASSWORD"),
)

GEOCODE_URL = "https://maps.apigw.ntruss.com/map-geocode/v2/geocode"
GU = {"41171": "만안구", "41173": "동안구"}


def geocode(address):
    """주소 → (경도, 위도). 못 찾으면 None"""
    for attempt in range(3):
        try:
            res = requests.get(
                GEOCODE_URL,
                params={"query": address},
                headers={
                    "x-ncp-apigw-api-key-id": NAVER_ID,
                    "x-ncp-apigw-api-key": NAVER_SECRET,
                    "Accept": "application/json",
                },
                timeout=15,
            )
        except requests.RequestException:
            time.sleep(2 * (attempt + 1))
            continue

        if res.status_code in (401, 403):
            sys.exit(
                f"\n네이버 인증 실패 ({res.status_code}). NCP 콘솔 Maps Application에서\n"
                "  ① Geocoding 체크  ② Client ID / Client Secret 이 .env 와 같은지 확인해 주세요."
            )
        if res.status_code != 200:
            time.sleep(2 * (attempt + 1))
            continue

        addresses = res.json().get("addresses") or []
        if not addresses:
            return None
        return float(addresses[0]["x"]), float(addresses[0]["y"])
    return None


def main():
    if not (NAVER_ID and NAVER_SECRET and DB["password"]):
        sys.exit(".env 에 NAVER_CLIENT_ID, NAVER_CLIENT_SECRET, DB_PASSWORD 를 넣어 주세요.")

    conn = psycopg2.connect(**DB)
    cur = conn.cursor()

    # ① 번지 있는 주소
    cur.execute("""
        SELECT DISTINCT sigungu_code, dong, jibun FROM rent_transaction
        WHERE loc_unit = 'jibun' AND geom IS NULL
    """)
    targets = cur.fetchall()
    print(f"[1/2] 번지 주소 {len(targets)}개 변환 시작")
    ok = fail = 0
    for i, (sgg, dong, jibun) in enumerate(targets, 1):
        point = geocode(f"경기도 안양시 {GU.get(sgg, '')} {dong} {jibun}")
        if point:
            cur.execute("""
                UPDATE rent_transaction SET geom = ST_SetSRID(ST_MakePoint(%s, %s), 4326)
                WHERE sigungu_code = %s AND dong = %s AND jibun = %s
            """, (point[0], point[1], sgg, dong, jibun))
            ok += 1
        else:
            fail += 1
        if i % 100 == 0:
            conn.commit()
            print(f"  {i}/{len(targets)} (성공 {ok}, 실패 {fail})")
        time.sleep(0.05)
    conn.commit()
    print(f"  끝: 성공 {ok}, 실패 {fail}\n")

    # ② 번지 없는 거래 → 동 중심
    cur.execute("""
        SELECT DISTINCT sigungu_code, dong FROM rent_transaction
        WHERE loc_unit = 'dong' AND geom IS NULL
    """)
    dongs = cur.fetchall()
    print(f"[2/2] 동 {len(dongs)}개 중심 좌표 변환 시작")
    for sgg, dong in dongs:
        point = geocode(f"경기도 안양시 {GU.get(sgg, '')} {dong}")
        if point:
            cur.execute("""
                UPDATE rent_transaction SET geom = ST_SetSRID(ST_MakePoint(%s, %s), 4326)
                WHERE sigungu_code = %s AND dong = %s AND loc_unit = 'dong'
            """, (point[0], point[1], sgg, dong))
            print(f"  {dong}: 네이버 좌표")
        else:
            # 네이버가 못 찾으면, 같은 동의 번지 좌표들의 가운데로 대신
            cur.execute("""
                UPDATE rent_transaction SET geom = (
                    SELECT ST_Centroid(ST_Collect(geom)) FROM rent_transaction
                    WHERE sigungu_code = %s AND dong = %s AND loc_unit = 'jibun' AND geom IS NOT NULL
                )
                WHERE sigungu_code = %s AND dong = %s AND loc_unit = 'dong'
            """, (sgg, dong, sgg, dong))
            print(f"  {dong}: 네이버 결과 없음 → 같은 동 거래들의 가운데로 대체")
        time.sleep(0.05)
    conn.commit()

    cur.execute("SELECT loc_unit, COUNT(*), COUNT(geom) FROM rent_transaction GROUP BY loc_unit")
    print("\n완료! (위치단위 / 전체 / 좌표 있음)")
    for row in cur.fetchall():
        print(f"  {row[0]:6} {row[1]:6}건  {row[2]:6}건")
    cur.close()
    conn.close()


if __name__ == "__main__":
    main()
