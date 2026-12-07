"""
꽉BBANG 추천 서버 (FastAPI)

실행
    python -m uvicorn server:app --host 0.0.0.0 --port 8000 --reload

확인
    브라우저에서 http://localhost:8000/docs  (여기서 바로 테스트 가능)
    에뮬레이터 앱에서는 http://10.0.2.2:8000 으로 접속

추천 방식 (보고서 설계 그대로)
    ① 하드 필터: 보증금·월세·통학거리 상한을 넘는 거래 제외
    ② 항목 점수: 거리 점수, 예산 점수를 후보들 안에서 0~1로 정규화 (가까울수록, 쌀수록 1)
    ③ 가중합: 점수 = Σ (기준별 중요도 × 기준별 점수)
       기준: 거리(가까울수록), 예산(쌀수록), 넓이(넓을수록), 신축(새 건물일수록)
    기본 순위(거리·예산 5:5)와 내 중요도 순위를 함께 돌려줘서 비교 화면에 씀
    넓이·신축은 기본값 0 → 사용자가 올렸을 때만 반영
"""
import os
from contextlib import contextmanager
from datetime import date
from typing import Optional

import psycopg2
import psycopg2.extras
from dotenv import load_dotenv
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field

import nl

load_dotenv()

DB = dict(
    host=os.getenv("DB_HOST", "localhost"),
    port=int(os.getenv("DB_PORT", "5432")),
    dbname=os.getenv("DB_NAME", "kkwakbbang"),
    user=os.getenv("DB_USER", "postgres"),
    password=os.getenv("DB_PASSWORD"),
    sslmode=os.getenv("DB_SSLMODE", "prefer"),
)

DEFAULT_MAX_DISTANCE = 3000   # 통학거리 상한을 안 넣으면 3km
CONVERSION_RATE = 0.05        # 보증금 → 월 비용 환산율 (연 5% 가정)
TOP_N = 30                    # 화면에 돌려줄 최대 개수

app = FastAPI(title="꽉BBANG API")


class SearchRequest(BaseModel):
    destination_id: int
    max_deposit: Optional[int] = Field(None, ge=0, description="보증금 최대 (만 원)")
    max_rent: Optional[int] = Field(None, ge=0, description="월세 최대 (만 원)")
    max_distance: Optional[int] = Field(None, gt=0, description="통학거리 최대 (m)")
    min_area_m2: Optional[float] = Field(None, ge=0, description="최소 전용면적 (㎡). 1평 = 3.3058㎡")
    weight_distance: float = Field(0.5, ge=0, le=1, description="거리 중요도 (안 넣으면 0.5)")
    weight_budget: float = Field(0.5, ge=0, le=1, description="예산 중요도 (안 넣으면 0.5)")
    weight_area: float = Field(0.0, ge=0, le=1, description="넓이 중요도 (안 넣으면 0)")
    weight_new: float = Field(0.0, ge=0, le=1, description="신축 중요도 (안 넣으면 0)")


@contextmanager
def db_cursor():
    """요청마다 DB 연결을 열고, 끝나면 반드시 닫음 (안 닫으면 연결이 쌓여 접속이 막힘)"""
    try:
        conn = psycopg2.connect(**DB, cursor_factory=psycopg2.extras.RealDictCursor)
    except UnicodeDecodeError:
        # 윈도우 한국어 환경에서 PostgreSQL 오류 메시지(한글)를 못 읽을 때
        raise HTTPException(500, "DB 접속 실패: PostgreSQL이 켜져 있는지, 연결 수가 넘치지 않았는지 확인해 주세요")
    try:
        with conn, conn.cursor() as cur:
            yield cur
    finally:
        conn.close()


@app.get("/destinations")
def destinations():
    """앱의 학교 선택 목록"""
    with db_cursor() as cur:
        cur.execute("SELECT dest_id, name, ST_Y(geom) AS lat, ST_X(geom) AS lng FROM destination ORDER BY dest_id")
        return cur.fetchall()


class ParseRequest(BaseModel):
    text: str


@app.post("/parse")
def parse(req: ParseRequest):
    """자연어 문장 → 조건·중요도 (LLM). 결과는 앱의 확인 화면에서 사용자가 확인·수정"""
    try:
        return nl.parse(req.text)
    except nl.NLError as e:
        raise HTTPException(400, str(e))


@app.get("/facilities")
def facilities(lat: float, lng: float, radius: int = 1000, limit: int = 300):
    """지도에 아이콘으로 보여 줄 치안 시설(CCTV, 보안등). 점수에는 쓰지 않음
    아이콘이 너무 많으면 앱(특히 에뮬레이터)이 멈춰서, 가까운 순으로 최대 limit개만"""
    radius = max(100, min(radius, 3000))
    limit = max(1, min(limit, 500))
    with db_cursor() as cur:
        cur.execute("""
            SELECT facility_id, kind, ST_Y(geom) AS lat, ST_X(geom) AS lng, count
            FROM facility
            WHERE ST_DWithin(geom::geography, ST_SetSRID(ST_MakePoint(%s, %s), 4326)::geography, %s)
            ORDER BY geom <-> ST_SetSRID(ST_MakePoint(%s, %s), 4326)
            LIMIT %s
        """, (lng, lat, radius, lng, lat, limit))
        return cur.fetchall()


NEARBY_RADIUS = 200  # 매물 주변 치안 시설 개수를 세는 반경 (m)


def add_nearby_counts(cur, *rankings):
    """화면에 나갈 매물들에만 반경 200m 안의 CCTV·보안등 개수를 붙임.
    위치가 대략(동 중심)인 매물은 개수가 의미 없어서 None"""
    ids = list({r["tx_id"] for ranking in rankings for r in ranking if not r["approx_location"]})
    counts = {}
    if ids:
        cur.execute("""
            SELECT r.tx_id,
                   COUNT(f.facility_id) FILTER (WHERE f.kind = 'CCTV') AS cctv,
                   COUNT(f.facility_id) FILTER (WHERE f.kind = '보안등') AS light
            FROM rent_transaction r
            LEFT JOIN facility f ON ST_DWithin(r.geom::geography, f.geom::geography, %s)
            WHERE r.tx_id = ANY(%s)
            GROUP BY r.tx_id
        """, (NEARBY_RADIUS, ids))
        counts = {row["tx_id"]: row for row in cur.fetchall()}
    for ranking in rankings:
        for r in ranking:
            c = counts.get(r["tx_id"])
            r["cctv_nearby"] = c["cctv"] if c else None
            r["light_nearby"] = c["light"] if c else None


CRITERIA = ["distance", "budget", "area", "new"]


def normalize(values, reverse):
    """0~1로 정규화. reverse=True면 작을수록 1점 (가까울수록, 쌀수록 좋음).
    값이 없는(None) 항목은 중간 점수 0.5"""
    known = [v for v in values if v is not None]
    if not known:
        return [0.5] * len(values)
    lo, hi = min(known), max(known)
    out = []
    for v in values:
        if v is None:
            out.append(0.5)
        elif hi == lo:
            out.append(1.0)
        else:
            s = (v - lo) / (hi - lo)
            out.append(1 - s if reverse else s)
    return out


def rank(candidates, weights):
    """weights: {"distance": 0.5, "budget": 0.5, "area": 0, "new": 0} → 합이 1이 되게 맞춘 뒤 가중합"""
    total = sum(weights.values())
    if total == 0:
        weights = {"distance": 0.5, "budget": 0.5, "area": 0.0, "new": 0.0}
        total = 1.0
    w = {k: v / total for k, v in weights.items()}

    ranked = []
    for c in candidates:
        score = sum(w[k] * c[f"_{k}_score"] for k in CRITERIA)
        ranked.append({k: v for k, v in c.items() if not k.startswith("_")} | {"score": round(score, 3)})
    ranked.sort(key=lambda x: x["score"], reverse=True)
    for i, item in enumerate(ranked[:TOP_N], 1):
        item["rank"] = i
    return ranked[:TOP_N]


@app.post("/search")
def search(req: SearchRequest):
    max_distance = req.max_distance or DEFAULT_MAX_DISTANCE

    # ① 하드 필터
    conditions = ["r.geom IS NOT NULL",
                  "ST_DWithin(r.geom::geography, d.geom::geography, %(max_distance)s)"]
    if req.max_deposit is not None:
        conditions.append("r.deposit <= %(max_deposit)s")
    if req.max_rent is not None:
        conditions.append("r.rent <= %(max_rent)s")
    if req.min_area_m2 is not None:
        conditions.append("r.area_m2 >= %(min_area_m2)s")

    sql = f"""
        SELECT r.tx_id, r.dong, r.house_type, r.deposit, r.rent, r.area_m2,
               r.build_year, r.contract_date, r.loc_unit,
               ST_Y(r.geom) AS lat, ST_X(r.geom) AS lng,
               ROUND(ST_Distance(r.geom::geography, d.geom::geography))::int AS distance
        FROM rent_transaction r
        JOIN destination d ON d.dest_id = %(destination_id)s
        WHERE {' AND '.join(conditions)}
    """
    params = {"destination_id": req.destination_id, "max_distance": max_distance,
              "max_deposit": req.max_deposit, "max_rent": req.max_rent,
              "min_area_m2": req.min_area_m2}

    with db_cursor() as cur:
        cur.execute("SELECT 1 FROM destination WHERE dest_id = %s", (req.destination_id,))
        if cur.fetchone() is None:
            raise HTTPException(404, "없는 목적지예요")
        cur.execute(sql, params)
        rows = cur.fetchall()
        cur.execute("SELECT MAX(base_date) AS base_date FROM data_source")
        base_date = cur.fetchone()["base_date"]

    if not rows:
        return {"count": 0, "base_ranking": [], "my_ranking": [],
                "source": "국토교통부 전월세 실거래가", "base_date": base_date}

    # ② 항목 점수
    monthly_cost = [r["rent"] + r["deposit"] * CONVERSION_RATE / 12 for r in rows]
    dist_scores = normalize([r["distance"] for r in rows], reverse=True)
    budget_scores = normalize(monthly_cost, reverse=True)
    area_scores = normalize([float(r["area_m2"]) if r["area_m2"] is not None else None for r in rows], reverse=False)
    new_scores = normalize([r["build_year"] for r in rows], reverse=False)

    candidates = []
    for r, ds, bs, ars, ns in zip(rows, dist_scores, budget_scores, area_scores, new_scores):
        candidates.append({
            "tx_id": r["tx_id"],
            "lat": r["lat"], "lng": r["lng"],
            "dong": r["dong"],
            "house_type": r["house_type"],
            "deposit": r["deposit"], "rent": r["rent"],
            "area_m2": float(r["area_m2"]) if r["area_m2"] is not None else None,
            "build_year": r["build_year"],
            "contract_date": r["contract_date"].isoformat() if isinstance(r["contract_date"], date) else None,
            "distance": r["distance"],
            "approx_location": r["loc_unit"] == "dong",   # 단독·다가구: 위치 대략
            "_distance_score": ds, "_budget_score": bs, "_area_score": ars, "_new_score": ns,
        })

    # ③ 가중합 → 기본(거리·예산 5:5) 순위와 내 중요도 순위
    my_weights = {"distance": req.weight_distance, "budget": req.weight_budget,
                  "area": req.weight_area, "new": req.weight_new}
    base_ranking = rank(candidates, {"distance": 0.5, "budget": 0.5, "area": 0.0, "new": 0.0})
    my_ranking = rank(candidates, my_weights)

    # ④ 화면용 정보: 매물 주변 치안 시설 개수 (점수에는 영향 없음)
    with db_cursor() as cur:
        add_nearby_counts(cur, base_ranking, my_ranking)

    return {
        "count": len(candidates),
        "nearby_radius": NEARBY_RADIUS,
        "base_ranking": base_ranking,
        "my_ranking": my_ranking,
        "source": "국토교통부 전월세 실거래가",
        "base_date": base_date,
    }
