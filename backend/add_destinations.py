"""
꽉BBANG - 목적지(학교) 추가·좌표 갱신 (네이버 지오코딩)

    python add_destinations.py

id는 고정 (nl.py, 앱과 같은 번호). 이미 있으면 좌표·별칭만 새로 고침.
"""
import os
import sys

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
NAVER_ID = os.getenv("NAVER_CLIENT_ID")
NAVER_SECRET = os.getenv("NAVER_CLIENT_SECRET")

# (id, 이름, 별칭, 도로명주소)
SCHOOLS = [
    (1, "안양대학교", ["안양대", "안대"], "경기도 안양시 만안구 삼덕로37번길 22"),
    (2, "성결대학교", ["성결대"], "경기도 안양시 만안구 성결대학로 53"),
    (3, "대림대학교", ["대림대"], "경기도 안양시 동안구 임곡로 29"),
    (4, "연성대학교", ["연성대"], "경기도 안양시 만안구 양화로37번길 34"),
]


def geocode(address):
    res = requests.get(
        "https://maps.apigw.ntruss.com/map-geocode/v2/geocode",
        params={"query": address},
        headers={"x-ncp-apigw-api-key-id": NAVER_ID, "x-ncp-apigw-api-key": NAVER_SECRET,
                 "Accept": "application/json"},
        timeout=15,
    )
    if res.status_code != 200:
        sys.exit(f"네이버 지오코딩 오류 (HTTP {res.status_code}): {res.text[:150]}")
    addrs = res.json().get("addresses") or []
    return (float(addrs[0]["x"]), float(addrs[0]["y"])) if addrs else None


def main():
    conn = psycopg2.connect(**DB)
    cur = conn.cursor()
    for dest_id, name, aliases, address in SCHOOLS:
        point = geocode(address)
        if not point:
            print(f"  [실패] {name}: 주소로 좌표를 못 찾았어요 ({address})")
            continue
        lng, lat = point
        cur.execute("""
            INSERT INTO destination (dest_id, name, aliases, geom)
            VALUES (%s, %s, %s, ST_SetSRID(ST_MakePoint(%s, %s), 4326))
            ON CONFLICT (dest_id) DO UPDATE
               SET name = EXCLUDED.name, aliases = EXCLUDED.aliases, geom = EXCLUDED.geom
        """, (dest_id, name, aliases, lng, lat))
        print(f"  {dest_id}. {name}: {lat:.5f}, {lng:.5f}")
    # 이전에 넣었을 수 있는 한세대(군포시, 데이터 범위 밖)는 지움
    cur.execute("DELETE FROM destination WHERE name = '한세대학교'")
    # 자동 번호가 직접 넣은 id와 겹치지 않게
    cur.execute("SELECT setval('destination_dest_id_seq', (SELECT MAX(dest_id) FROM destination))")
    conn.commit()
    cur.close()
    conn.close()
    print("완료!")


if __name__ == "__main__":
    main()
