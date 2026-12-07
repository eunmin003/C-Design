import 'dart:convert';

import 'package:http/http.dart' as http;

/// 에뮬레이터에서 내 컴퓨터(서버)에 접속하는 주소는 10.0.2.2
/// (실제 휴대폰으로 테스트할 땐 컴퓨터의 IP로 바꿔야 해요. 예: http://192.168.0.10:8000)
// 서버 주소: 빌드할 때 --dart-define=API_BASE=https://... 로 바꿀 수 있음
// 아무것도 안 넣으면 에뮬레이터용 내 노트북 주소
const apiBase = String.fromEnvironment('API_BASE', defaultValue: 'http://10.0.2.2:8000');

// 무료 서버는 15분 동안 안 쓰면 잠들고, 깨어나는 데 1분 가까이 걸림 → 넉넉히 기다림
const _wakeTimeout = Duration(seconds: 90);

class Room {
  final int txId;
  final int rank;
  final double lat;
  final double lng;
  final String dong;
  final String houseType;
  final int deposit;
  final int rent;
  final double? areaM2;
  final int? buildYear;
  final String? contractDate;
  final int distance;
  final bool approxLocation;
  final double score;
  final int? cctvNearby; // 반경 200m 안 CCTV 개수 (위치 대략이면 null)
  final int? lightNearby; // 반경 200m 안 보안등 개수

  Room.fromJson(Map<String, dynamic> j)
      : txId = j['tx_id'],
        rank = j['rank'],
        lat = (j['lat'] as num).toDouble(),
        lng = (j['lng'] as num).toDouble(),
        dong = j['dong'],
        houseType = j['house_type'],
        deposit = j['deposit'],
        rent = j['rent'],
        areaM2 = (j['area_m2'] as num?)?.toDouble(),
        buildYear = j['build_year'],
        contractDate = j['contract_date'],
        distance = j['distance'],
        approxLocation = j['approx_location'] ?? false,
        score = (j['score'] as num).toDouble(),
        cctvNearby = j['cctv_nearby'],
        lightNearby = j['light_nearby'];

  /// 찜 목록을 폰에 저장할 때 사용 (fromJson과 같은 키)
  Map<String, dynamic> toJson() => {
        'tx_id': txId,
        'rank': rank,
        'lat': lat,
        'lng': lng,
        'dong': dong,
        'house_type': houseType,
        'deposit': deposit,
        'rent': rent,
        'area_m2': areaM2,
        'build_year': buildYear,
        'contract_date': contractDate,
        'distance': distance,
        'approx_location': approxLocation,
        'score': score,
        'cctv_nearby': cctvNearby,
        'light_nearby': lightNearby,
      };
}

class SearchResult {
  final int count;
  final List<Room> baseRanking;
  final List<Room> myRanking;
  final String? baseDate;

  SearchResult.fromJson(Map<String, dynamic> j)
      : count = j['count'],
        baseRanking = (j['base_ranking'] as List).map((e) => Room.fromJson(e)).toList(),
        myRanking = (j['my_ranking'] as List).map((e) => Room.fromJson(e)).toList(),
        baseDate = j['base_date'];
}

Future<SearchResult> searchRooms({
  required int destinationId,
  int? maxDeposit,
  int? maxRent,
  int? maxDistance,
  double? minAreaM2,
  double weightDistance = 0.5,
  double weightBudget = 0.5,
  double weightArea = 0,
  double weightNew = 0,
}) async {
  final res = await http
      .post(
        Uri.parse('$apiBase/search'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'destination_id': destinationId,
          'max_deposit': maxDeposit,
          'max_rent': maxRent,
          'max_distance': maxDistance,
          'min_area_m2': minAreaM2,
          'weight_distance': weightDistance,
          'weight_budget': weightBudget,
          'weight_area': weightArea,
          'weight_new': weightNew,
        }),
      )
      .timeout(_wakeTimeout);
  if (res.statusCode != 200) {
    throw Exception('서버 오류 (${res.statusCode})');
  }
  return SearchResult.fromJson(jsonDecode(utf8.decode(res.bodyBytes)));
}

/// 지도 아이콘용 치안 시설 (점수에는 쓰지 않음)
class Facility {
  final int id;
  final String kind; // 'CCTV' 또는 '보안등'
  final double lat;
  final double lng;

  Facility.fromJson(Map<String, dynamic> j)
      : id = j['facility_id'],
        kind = j['kind'],
        lat = (j['lat'] as num).toDouble(),
        lng = (j['lng'] as num).toDouble();
}

Future<List<Facility>> fetchFacilities({
  required double lat,
  required double lng,
  int radius = 1000,
}) async {
  final uri = Uri.parse('$apiBase/facilities').replace(queryParameters: {
    'lat': '$lat',
    'lng': '$lng',
    'radius': '$radius',
  });
  final res = await http.get(uri).timeout(_wakeTimeout);
  if (res.statusCode != 200) {
    throw Exception('서버 오류 (${res.statusCode})');
  }
  final list = jsonDecode(utf8.decode(res.bodyBytes)) as List;
  return list.map((e) => Facility.fromJson(e)).toList();
}

/// 자연어 문장 → 서버(/parse)가 LLM으로 만든 조건. 앱의 확인 화면에서 사용자가 확인·수정
class ParsedCondition {
  final int? destinationId;
  final int? maxRent;
  final int? maxDistanceM;
  final double? minPyeong;
  final Map<String, int> importance;
  final List<MapEntry<String, String>> evidence; // (기준, 근거 표현)
  final List<String> warnings;
  final bool masked; // 개인정보를 가리고 보냈는지

  ParsedCondition.fromJson(Map<String, dynamic> j)
      : destinationId = j['destination_id'],
        maxRent = j['max_rent'],
        maxDistanceM = j['max_distance_m'],
        minPyeong = (j['min_pyeong'] as num?)?.toDouble(),
        importance = (j['importance'] as Map<String, dynamic>)
            .map((k, v) => MapEntry(k, (v as num).toInt())),
        evidence = (j['evidence'] as List? ?? [])
            .map((e) => MapEntry('${e['field']}', '${e['quote']}'))
            .toList(),
        warnings = (j['warnings'] as List? ?? []).map((e) => '$e').toList(),
        masked = j['masked'] ?? false;
}

Future<ParsedCondition> parseText(String text) async {
  final res = await http
      .post(
        Uri.parse('$apiBase/parse'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'text': text}),
      )
      .timeout(const Duration(seconds: 130)); // 서버가 Gemini를 최대 2번 기다림
  final body = jsonDecode(utf8.decode(res.bodyBytes));
  if (res.statusCode != 200) {
    throw Exception(body is Map && body['detail'] != null ? body['detail'] : '서버 오류 (${res.statusCode})');
  }
  return ParsedCondition.fromJson(body);
}

/// 학교 목록 (서버 destination 테이블) → {id: (이름, 위도, 경도)}
Future<Map<int, (String, double, double)>> fetchDestinations() async {
  final res = await http.get(Uri.parse('$apiBase/destinations')).timeout(_wakeTimeout);
  if (res.statusCode != 200) throw Exception('서버 오류 (${res.statusCode})');
  final list = jsonDecode(utf8.decode(res.bodyBytes)) as List;
  return {
    for (final d in list)
      d['dest_id'] as int: (
        d['name'] as String,
        (d['lat'] as num).toDouble(),
        (d['lng'] as num).toDouble(),
      ),
  };
}
