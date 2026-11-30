"""
꽉BBANG - 자연어 조건 변환 (Gemini)

사용자 문장 → 개인정보 가림 → LLM 변환(정해진 JSON) → 범위·목적지 검증
LLM은 '조건과 중요도'만 만들고, 점수·순위 계산은 server.py의 고정 수식이 함.

필요한 것: .env 의 GEMINI_API_KEY (선택: GEMINI_MODEL, 기본 gemini-2.5-flash)
"""
import json
import os
import re
import time

import requests
from dotenv import load_dotenv

load_dotenv()

GEMINI_KEY = os.getenv("GEMINI_API_KEY")
GEMINI_MODEL = os.getenv("GEMINI_MODEL", "gemini-2.5-flash")
GEMINI_URL = "https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"

MAX_LEN = 200
DEFAULT_IMPORTANCE = {"distance": 3, "budget": 3, "area": 0, "new": 0}

# 목적지 (DB destination 테이블과 같은 id)
DESTINATIONS = {
    1: ["안양대학교", "안양대", "안대"],
    2: ["성결대학교", "성결대"],
    3: ["대림대학교", "대림대"],
    4: ["연성대학교", "연성대"],
}

PROMPT = """너는 자취방 추천 앱의 '조건 변환기'야. 사용자 문장을 아래 JSON 조건으로만 바꿔. 추천이나 설명은 하지 마.

[목적지] 다음 중 하나의 정식 이름, 언급이 없으면 null: {schools}
[조건] 문장에 숫자가 있을 때만 채우고, 없으면 null
- max_rent: 월세 상한(만 원, 정수). 예) "월세 40 이하" → 40, "50만 원까지" → 50
- max_distance_m: 학교까지 거리 상한(m, 정수). 예) "1km 이내" → 1000, "걸어서 10분" → 800
- min_pyeong: 최소 평수(숫자). 예) "6평 이상" → 6
[중요도] 0~5 정수. 문장에 언급이 없는 기준은 기본값 그대로: distance 3, budget 3, area 0, new 0
- distance: 학교와 가까운 것 / budget: 저렴한 것 / area: 넓은 것 / new: 새 건물
- 강도 규칙: "무조건, 제일, 최대한, 꼭" → 5 / "중요, 아끼고 싶다, 가까웠으면" → 4 /
  "적당히, 보통" → 3 / "별로 상관없다, 괜찮다(멀어도·좁아도·비싸도)" → 1 (area·new는 0)
[근거] evidence: 값을 정할 때 쓴 문장 속 표현을 그대로 짧게 인용 (기준별 최대 1개)

사용자 문장: \"\"\"{text}\"\"\""""

RESPONSE_SCHEMA = {
    "type": "OBJECT",
    "properties": {
        "destination": {"type": "STRING", "nullable": True},
        "max_rent": {"type": "INTEGER", "nullable": True},
        "max_distance_m": {"type": "INTEGER", "nullable": True},
        "min_pyeong": {"type": "NUMBER", "nullable": True},
        "importance": {
            "type": "OBJECT",
            "properties": {k: {"type": "INTEGER"} for k in DEFAULT_IMPORTANCE},
            "required": list(DEFAULT_IMPORTANCE),
        },
        "evidence": {
            "type": "ARRAY",
            "items": {
                "type": "OBJECT",
                "properties": {"field": {"type": "STRING"}, "quote": {"type": "STRING"}},
                "required": ["field", "quote"],
            },
        },
    },
    "required": ["importance"],
}


class NLError(Exception):
    pass


# ① 개인정보 가림
PII_PATTERNS = [
    (re.compile(r"\d{6}\s*-\s*[1-4]\d{6}"), "[주민번호]"),
    (re.compile(r"01[016789]\s*-?\s*\d{3,4}\s*-?\s*\d{4}"), "[전화번호]"),
    (re.compile(r"0\d{1,2}\s*-\s*\d{3,4}\s*-\s*\d{4}"), "[전화번호]"),
    (re.compile(r"[\w.+-]+@[\w-]+\.[\w.]+"), "[이메일]"),
]


def mask_pii(text):
    masked = text
    for pattern, label in PII_PATTERNS:
        masked = pattern.sub(label, masked)
    return masked


# ② LLM 변환
def call_gemini(text):
    if not GEMINI_KEY:
        raise NLError(".env 에 GEMINI_API_KEY 가 없어요")
    body = {
        "contents": [{"role": "user", "parts": [{"text": PROMPT.format(
            text=text, schools=", ".join(names[0] for names in DESTINATIONS.values()))}]}],
        "generationConfig": {
            "temperature": 0,
            "responseMimeType": "application/json",
            "responseSchema": RESPONSE_SCHEMA,
        },
    }
    res = None
    waits = [3, 8]  # 붐빔(503)·한도(429)·끊김이면 3초, 8초 쉬고 다시 (최대 3번 시도)
    for attempt in range(len(waits) + 1):
        try:
            res = requests.post(
                GEMINI_URL.format(model=GEMINI_MODEL),
                headers={"x-goog-api-key": GEMINI_KEY, "Content-Type": "application/json"},
                json=body,
                timeout=60,
            )
            if res.status_code not in (429, 500, 503) or attempt == len(waits):
                break
        except requests.RequestException as e:
            if attempt == len(waits):
                raise NLError(f"Gemini 연결 실패 ({type(e).__name__})") from None
        time.sleep(waits[attempt])
    if res.status_code in (429, 503):
        raise NLError("AI 서버가 지금 붐벼요. 잠시 후 다시 시도하거나 슬라이더로 직접 설정해 주세요")
    if res.status_code == 404:
        raise NLError(f"모델 '{GEMINI_MODEL}'을 쓸 수 없어요. .env 의 GEMINI_MODEL 을 바꿔 주세요. 구글 응답: {res.text[:200]}")
    if res.status_code != 200:
        raise NLError(f"Gemini 오류 (HTTP {res.status_code}): {res.text[:200]}")
    try:
        raw = res.json()["candidates"][0]["content"]["parts"][0]["text"]
        return json.loads(raw)
    except (KeyError, IndexError, ValueError):
        raise NLError("Gemini 응답을 JSON으로 읽지 못했어요") from None


# ③ 검증 (LLM이 이상한 값을 줘도 앱에 안전한 값만 넘김)
def find_destination(name):
    if not name:
        return None
    name = name.replace(" ", "")
    for dest_id, names in DESTINATIONS.items():
        if any(n in name or name in n for n in names):
            return dest_id
    return None


def clamp(v, lo, hi, cast):
    try:
        v = cast(v)
    except (TypeError, ValueError):
        return None
    return max(lo, min(hi, v))


def validate(raw):
    warnings = []
    imp_raw = raw.get("importance") or {}
    importance = {}
    for k, default in DEFAULT_IMPORTANCE.items():
        v = clamp(imp_raw.get(k, default), 0, 5, int)
        importance[k] = default if v is None else v
    if sum(importance.values()) == 0:
        importance = dict(DEFAULT_IMPORTANCE)
        warnings.append("중요도가 모두 0이라 기본값으로 바꿨어요")

    dest_name = raw.get("destination")
    dest_id = find_destination(dest_name)
    if dest_name and dest_id is None:
        warnings.append(f"'{dest_name}'은 아직 지원하지 않는 학교라 무시했어요")

    max_rent = clamp(raw["max_rent"], 10, 300, int) if raw.get("max_rent") is not None else None
    max_dist = clamp(raw["max_distance_m"], 100, 3000, int) if raw.get("max_distance_m") is not None else None
    min_py = clamp(raw["min_pyeong"], 0, 30, float) if raw.get("min_pyeong") is not None else None

    evidence = [
        {"field": str(e.get("field", "")), "quote": str(e.get("quote", ""))[:60]}
        for e in (raw.get("evidence") or [])[:6]
        if isinstance(e, dict)
    ]
    return {
        "destination_id": dest_id,
        "max_rent": max_rent,
        "max_distance_m": max_dist,
        "min_pyeong": min_py,
        "importance": importance,
        "evidence": evidence,
        "warnings": warnings,
    }


def parse(text):
    """문장 → 검증된 조건. 문장은 저장하지 않음"""
    text = (text or "").strip()
    if not text:
        raise NLError("문장을 입력해 주세요")
    if len(text) > MAX_LEN:
        raise NLError(f"{MAX_LEN}자 이내로 입력해 주세요")
    masked = mask_pii(text)
    result = validate(call_gemini(masked))
    result["masked"] = masked != text
    return result
