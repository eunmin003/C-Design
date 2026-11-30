import 'package:flutter/material.dart';
import 'package:flutter_naver_map/flutter_naver_map.dart';

import 'api.dart';
import 'chick.dart';
import 'favorites.dart';
import 'secrets.dart';
import 'tabs.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await FlutterNaverMap().init(
    clientId: naverClientId,
    onAuthFailed: (ex) => debugPrint('네이버 지도 인증 실패: $ex'),
  );
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '꽉BBANG',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: const RootScreen(),
    );
  }
}

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  // 목적지 (DB destination 테이블과 같은 id)
  // 서버에서 받아 오기 전 기본값 (불러오면 대림대·연성대·한세대 등이 추가됨)
  Map<int, (String, NLatLng)> schools = {
    1: ('안양대학교', const NLatLng(37.3917, 126.9193)),
  };

  Future<void> _loadSchools() async {
    try {
      final list = await fetchDestinations();
      if (list.isEmpty || !mounted) return;
      setState(() {
        schools = {for (final e in list.entries) e.key: (e.value.$1, NLatLng(e.value.$2, e.value.$3))};
        if (!schools.containsKey(_destId)) _destId = schools.keys.first;
      });
    } catch (e) {
      debugPrint('학교 목록 불러오기 실패: $e');
    }
  }
  int _destId = 1;
  NLatLng get _schoolPos => schools[_destId]!.$2;
  String get _schoolName => schools[_destId]!.$1;
  static const pyeong = 3.3058; // 1평 = 3.3058㎡

  // 슬라이더 조건 (끝값이면 '제한 없음')
  static const rentMin = 20.0, rentMax = 100.0; // 월세 (만 원)
  static const distMin = 500.0, distMax = 3000.0; // 학교까지 거리 (m)
  static const areaMin = 0.0, areaMax = 15.0; // 최소 평수

  // 기준별 중요도 (0~5). 넓이·신축은 0이면 점수에 반영 안 됨
  static const criteriaLabels = {
    'distance': '학교까지 거리',
    'budget': '예산 (저렴함)',
    'area': '넓이',
    'new': '신축',
  };
  static const shortLabels = {'distance': '거리', 'budget': '예산', 'area': '넓이', 'new': '신축'};

  NaverMapController? _map;
  final Map<String, int> _importance = {'distance': 3, 'budget': 3, 'area': 0, 'new': 0};
  double _rentLimit = 50;
  double _distLimit = 1500;
  double _minPyeong = 0;

  String get _rentText => _rentLimit >= rentMax ? '제한 없음' : '${_rentLimit.round()}만 원 이하';
  String get _distText => _distLimit >= distMax
      ? '3km 이내'
      : _distLimit < 1000
          ? '${_distLimit.round()}m 이내'
          : '${(_distLimit / 1000).toStringAsFixed(_distLimit % 1000 == 0 ? 0 : 2)}km 이내';
  String get _areaText => _minPyeong <= areaMin ? '제한 없음' : '${_minPyeong.round()}평 이상';
  bool _loading = false;
  String? _error; // 검색 실패 이유 (결과 없음과 구분해서 보여 줌)
  List<Room> _rooms = []; // 지금 지도·목록에 보이는 순위

  // 비교 화면: 서버가 주는 두 순위
  List<Room> _baseRooms = []; // 기본 순위 (거리 5 : 예산 5)
  List<Room> _myRooms = []; // 내 중요도 순위
  String _view = 'mine'; // 'base' | 'mine' | 'compare'

  // 자연어 입력
  final _nlController = TextEditingController();
  bool _parsing = false;

  void _changeSchool(int id) {
    if (id == _destId) return;
    setState(() {
      _destId = id;
      _facilities = []; // 학교 주변 시설을 새로 불러오게
    });
    _map?.updateCamera(NCameraUpdate.scrollAndZoomTo(target: _schoolPos, zoom: 14));
  }

  static const _fieldNames = {
    'distance': '거리', 'budget': '예산', 'area': '넓이', 'new': '신축',
    'destination': '학교', 'max_rent': '월세', 'max_distance_m': '거리 상한', 'min_pyeong': '평수',
  };

  /// ① 문장 → 서버 /parse (LLM) → ② 확인 화면
  Future<void> _parseAndConfirm() async {
    final text = _nlController.text.trim();
    if (text.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() => _parsing = true);
    try {
      final p = await parseText(text);
      if (!mounted) return;
      _showConfirm(p);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('문장을 조건으로 바꾸지 못했어요. 슬라이더로 직접 설정해 주세요.\n$e')),
      );
    } finally {
      if (mounted) setState(() => _parsing = false);
    }
  }

  /// 확인 화면: AI가 바꾼 값을 보여 주고, 사용자가 적용하거나 취소
  void _showConfirm(ParsedCondition p) {
    final rows = <String>[
      if (p.destinationId != null && schools.containsKey(p.destinationId))
        '학교: ${schools[p.destinationId]!.$1}',
      if (p.maxRent != null) '월세: ${p.maxRent}만 원 이하',
      if (p.maxDistanceM != null) '학교까지: ${p.maxDistanceM}m 이내',
      if (p.minPyeong != null) '평수: ${p.minPyeong!.round()}평 이상',
    ];
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Chick(size: 36, happy: true),
                const SizedBox(width: 8),
                Text('이렇게 이해했어요!', style: Theme.of(ctx).textTheme.titleLarge),
              ],
            ),
            const SizedBox(height: 4),
            const Text('맞는지 확인해 주세요. 적용한 뒤에도 슬라이더로 바로 고칠 수 있어요.',
                style: TextStyle(fontSize: 12, color: Colors.grey)),
            const SizedBox(height: 12),
            if (rows.isEmpty)
              const Text('조건(월세·거리·평수)은 바뀌지 않아요')
            else
              ...rows.map((r) => Text('• $r')),
            const SizedBox(height: 12),
            const Text('중요도', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              children: p.importance.entries
                  .map((e) => Chip(label: Text('${_fieldNames[e.key]} ${e.value}')))
                  .toList(),
            ),
            if (p.evidence.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text('근거', style: TextStyle(fontWeight: FontWeight.bold)),
              ...p.evidence.map((e) =>
                  Text('${_fieldNames[e.key] ?? e.key}: “${e.value}”',
                      style: const TextStyle(color: Colors.black54))),
            ],
            if (p.masked)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('개인정보(전화번호 등)는 가리고 보냈어요',
                    style: TextStyle(fontSize: 12, color: kBrown)),
              ),
            ...p.warnings.map((w) => Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('※ $w', style: const TextStyle(fontSize: 12, color: Colors.orange)),
                )),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('취소'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _applyParsed(p);
                    },
                    child: const Text('적용하고 추천 받기'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// ③ 확인된 값을 슬라이더·중요도에 넣고 → 기존 고정 수식으로 추천
  void _applyParsed(ParsedCondition p) {
    if (p.destinationId != null && schools.containsKey(p.destinationId)) {
      _changeSchool(p.destinationId!);
    }
    setState(() {
      if (p.maxRent != null) _rentLimit = p.maxRent!.clamp(rentMin.toInt(), rentMax.toInt()).toDouble();
      if (p.maxDistanceM != null) _distLimit = p.maxDistanceM!.clamp(distMin.toInt(), distMax.toInt()).toDouble();
      if (p.minPyeong != null) _minPyeong = p.minPyeong!.clamp(areaMin, areaMax).roundToDouble();
      _importance.addAll(p.importance);
      if (!_isDefaultWeights) _view = 'compare'; // 바로 기본 순위와 비교해서 보여 줌
    });
    _search();
  }

  /// 중요도를 안 바꿨으면(거리=예산, 넓이·신축 0) 기본 순위와 같음
  bool get _isDefaultWeights =>
      _importance['distance'] == _importance['budget'] &&
      _importance['area'] == 0 &&
      _importance['new'] == 0;

  void _setView(String v) {
    setState(() {
      _view = v;
      _rooms = v == 'base' ? _baseRooms : _myRooms;
    });
    _drawMarkers();
  }

  // 치안 시설 아이콘 (점수와 무관, 지도 표시용)
  bool _showFacilities = true;
  List<Facility> _facilities = [];
  NOverlayImage? _cctvIcon;
  NOverlayImage? _lightIcon;

  /// 이모지 한 글자를 작은 동그라미 아이콘으로 (한 번만 만들어서 재사용)
  Future<NOverlayImage> _emojiIcon(String emoji, Color border) {
    return NOverlayImage.fromWidget(
      widget: Container(
        width: 22,
        height: 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          border: Border.all(color: border, width: 1.5),
        ),
        child: Text(emoji, style: const TextStyle(fontSize: 12)),
      ),
      size: const Size(22, 22),
      context: context,
    );
  }

  Future<void> _loadFacilities() async {
    if (_facilities.isNotEmpty) return;
    try {
      _cctvIcon ??= await _emojiIcon('📹', kBrown);
      _lightIcon ??= await _emojiIcon('💡', Colors.amber);
      _facilities = await fetchFacilities(
        lat: _schoolPos.latitude,
        lng: _schoolPos.longitude,
        radius: 700, // 에뮬레이터가 버벅이지 않게 학교 주변만
      );
    } catch (e) {
      debugPrint('치안 시설 불러오기 실패: $e');
    }
  }

  Future<void> _search() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await searchRooms(
        destinationId: _destId,
        maxRent: _rentLimit >= rentMax ? null : _rentLimit.round(),
        maxDistance: _distLimit.round(),
        minAreaM2: _minPyeong <= areaMin ? null : _minPyeong * pyeong,
        weightDistance: _importance['distance']! / 5,
        weightBudget: _importance['budget']! / 5,
        weightArea: _importance['area']! / 5,
        weightNew: _importance['new']! / 5,
      );
      setState(() {
        _baseRooms = result.baseRanking;
        _myRooms = result.myRanking;
        // 중요도를 안 정했으면 비교할 게 없으니 기본 순위 화면으로
        if (_isDefaultWeights && _view == 'compare') _view = 'mine';
        _rooms = _view == 'base' ? _baseRooms : _myRooms;
      });
      if (_showFacilities) await _loadFacilities();
      await _drawMarkers();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e'.contains('서버 오류')
          ? '서버에서 오류가 났어요\nDB(PostgreSQL)가 켜져 있는지 확인해 주세요'
          : '서버에 연결할 수 없어요\n서버(uvicorn)가 켜져 있는지 확인해 주세요');
      final msg = '$e'.contains('서버 오류')
          ? '서버에서 오류가 났어요. uvicorn 터미널의 빨간 오류를 확인해 주세요.\n$e'
          : '서버에 연결할 수 없어요. 서버(uvicorn)가 켜져 있는지 확인해 주세요.\n$e';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 6)),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _drawMarkers() async {
    final map = _map;
    if (map == null) return;
    await map.clearOverlays();

    final overlays = <NAddableOverlay>{
      NMarker(
        id: 'school',
        position: _schoolPos,
        caption: NOverlayCaption(text: _schoolName),
      ),
    };
    for (final room in _rooms) {
      final marker = NMarker(
        id: 'tx_${room.txId}',
        position: NLatLng(room.lat, room.lng),
        caption: NOverlayCaption(text: '${room.rank}위'),
        iconTintColor: room.approxLocation ? kBrown : kYellowDeep, // 정확한 위치: 노랑, 위치 대략: 갈색
      );
      marker.setOnTapListener((_) => _showRoom(room));
      overlays.add(marker);
    }

    // 치안 시설: 확대했을 때(줌 15 이상)만 보이게 해서 지도가 복잡해지지 않게
    if (_showFacilities && _cctvIcon != null && _lightIcon != null) {
      for (final f in _facilities) {
        final icon = NMarker(
          id: 'f_${f.id}',
          position: NLatLng(f.lat, f.lng),
          icon: f.kind == 'CCTV' ? _cctvIcon! : _lightIcon!,
          size: const Size(18, 18),
          anchor: const NPoint(0.5, 0.5),
        );
        icon.setMinZoom(15);
        icon.setGlobalZIndex(-1); // 매물 마커보다 아래
        overlays.add(icon);
      }
    }
    await map.addOverlayAll(overlays);
  }

  void _moveTo(Room room) {
    _map?.updateCamera(
      NCameraUpdate.scrollAndZoomTo(target: NLatLng(room.lat, room.lng), zoom: 16),
    );
  }

  void _showRoom(Room room) {
    showModalBottomSheet(
      context: context,
      builder: (_) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('${room.rank}위 · ${room.dong} ${room.houseType}',
                      style: Theme.of(context).textTheme.titleLarge),
                ),
                // 찜 버튼 (누르면 바로 색이 바뀜)
                ValueListenableBuilder<List<Room>>(
                  valueListenable: Favorites.instance.list,
                  builder: (_, __, ___) {
                    final on = Favorites.instance.contains(room);
                    return IconButton(
                      icon: Icon(on ? Icons.favorite : Icons.favorite_border, color: Colors.pink),
                      tooltip: on ? '찜 해제' : '찜하기',
                      onPressed: () => Favorites.instance.toggle(room),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('보증금 ${room.deposit}만 원 / 월세 ${room.rent}만 원'),
            Text('학교까지 약 ${room.distance}m (직선거리)'),
            if (room.areaM2 != null)
              Text('면적 ${room.areaM2}㎡ (약 ${(room.areaM2! / pyeong).toStringAsFixed(1)}평)'),
            if (room.buildYear != null) Text('${room.buildYear}년 준공'),
            if (room.contractDate != null) Text('계약일 ${room.contractDate}'),
            const SizedBox(height: 8),
            if (room.cctvNearby != null)
              Text('반경 200m 안: 📹 CCTV ${room.cctvNearby}곳 · 💡 보안등 ${room.lightNearby}곳')
            else
              const Text('주변 치안 시설: 위치가 대략이라 계산하지 않았어요',
                  style: TextStyle(color: Colors.grey)),
            if (room.approxLocation)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('※ 단독·다가구는 동 단위 위치라 실제 위치와 다를 수 있어요',
                    style: TextStyle(color: Colors.orange)),
              ),
            const SizedBox(height: 8),
            const Text('국토교통부 전월세 실거래 사례이며, 현재 계약 가능한 매물이 아니에요.',
                style: TextStyle(fontSize: 12, color: Colors.grey)),
          ],
        ),
      ),
    );
  }

  void _openImportanceSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('무엇이 중요한가요?', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              const Text('0은 신경 안 씀, 5는 아주 중요. 이 비율대로 점수를 합산해 순위를 정해요.',
                  style: TextStyle(fontSize: 12, color: Colors.grey)),
              const SizedBox(height: 12),
              ...criteriaLabels.entries.map((e) => Row(
                    children: [
                      SizedBox(width: 96, child: Text(e.value)),
                      Expanded(
                        child: Slider(
                          value: _importance[e.key]!.toDouble(),
                          min: 0,
                          max: 5,
                          divisions: 5,
                          label: '${_importance[e.key]}',
                          onChanged: (v) {
                            setSheet(() => _importance[e.key] = v.round());
                            setState(() {});
                          },
                        ),
                      ),
                      SizedBox(width: 20, child: Text('${_importance[e.key]}')),
                    ],
                  )),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () {
                    Navigator.pop(context);
                    _search();
                  },
                  child: const Text('이 중요도로 추천 받기'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String get _importanceSummary {
    final total = _importance.values.fold<int>(0, (a, b) => a + b);
    if (total == 0) return '중요도: 기본 (거리·예산 5:5)';
    return _importance.entries
        .where((e) => e.value > 0)
        .map((e) => '${shortLabels[e.key]} ${(e.value * 100 / total).round()}%')
        .join(' · ');
  }

  double _avg(List<Room> rooms, num Function(Room) f, [int n = 10]) {
    final top = rooms.take(n).toList();
    if (top.isEmpty) return 0;
    return top.map(f).fold<num>(0, (a, b) => a + b) / top.length;
  }

  /// 비교 탭: 내 순위 기준으로, 기본 순위에서 몇 계단 바뀌었는지
  Widget _compareList() {
    final baseRank = {for (final r in _baseRooms) r.txId: r.rank};
    final baseRent = _avg(_baseRooms, (r) => r.rent);
    final myRent = _avg(_myRooms, (r) => r.rent);
    final baseDist = _avg(_baseRooms, (r) => r.distance);
    final myDist = _avg(_myRooms, (r) => r.distance);

    String diff(double mine, double base, String unit) {
      final d = mine - base;
      if (d.abs() < 0.5) return '변화 없음';
      return '${d > 0 ? '+' : ''}${d.round()}$unit';
    }

    return ListView(
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: kYellowSoft,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('상위 10개 평균 (기본 → 내 중요도)',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text('월세 ${baseRent.round()}만 → ${myRent.round()}만 원 '
                  '(${diff(myRent, baseRent, '만')})'),
              Text('학교까지 ${baseDist.round()}m → ${myDist.round()}m '
                  '(${diff(myDist, baseDist, 'm')})'),
            ],
          ),
        ),
        ..._myRooms.map((r) {
          final before = baseRank[r.txId];
          final Widget change;
          if (before == null) {
            change = const Text('새로 진입',
                style: TextStyle(color: kBrown, fontWeight: FontWeight.bold));
          } else if (before == r.rank) {
            change = const Text('– 그대로', style: TextStyle(color: Colors.grey));
          } else {
            final up = before > r.rank;
            change = Text(
              '${up ? '▲' : '▼'} ${(before - r.rank).abs()} (기본 $before위)',
              style: TextStyle(
                color: up ? Colors.blue[700] : Colors.deepOrange[700],
                fontWeight: FontWeight.bold,
              ),
            );
          }
          return ListTile(
            leading: CircleAvatar(child: Text('${r.rank}')),
            title: Text('${r.dong} · ${r.houseType}'),
            subtitle: Text('월세 ${r.rent} · 학교까지 ${r.distance}m'),
            trailing: change,
            onTap: () {
              _moveTo(r);
              _showRoom(r);
            },
          );
        }),
      ],
    );
  }

  Widget _rankList() {
    if (_rooms.isEmpty) {
      if (!_loading && _error != null) return ChickMessage(_error!, size: 40);
      return _loading
          ? const ChickMessage('방을 찾고 있어요…', size: 40)
          : const ChickMessage('조건에 맞는 방이 없어요\n월세나 거리 조건을 조금 넓혀 볼까요?', size: 40);
    }
    return ListView.builder(
      itemCount: _rooms.length,
      itemBuilder: (_, i) {
        final r = _rooms[i];
        return ListTile(
          leading: CircleAvatar(child: Text('${r.rank}')),
          title: Row(
            children: [
              Text('${r.dong} · ${r.houseType}'),
              if (r.approxLocation) ...[
                const SizedBox(width: 6),
                const Text('위치 대략', style: TextStyle(fontSize: 11, color: Colors.orange)),
              ],
            ],
          ),
          subtitle: Text('보증금 ${r.deposit} / 월세 ${r.rent} · '
              '${r.areaM2 != null ? '${(r.areaM2! / pyeong).toStringAsFixed(1)}평 · ' : ''}'
              '학교까지 ${r.distance}m'),
          trailing: ValueListenableBuilder<List<Room>>(
            valueListenable: Favorites.instance.list,
            builder: (_, __, ___) {
              final on = Favorites.instance.contains(r);
              return IconButton(
                icon: Icon(on ? Icons.favorite : Icons.favorite_border, color: Colors.pink),
                onPressed: () => Favorites.instance.toggle(r),
              );
            },
          ),
          onTap: () {
            _moveTo(r); // 지도를 그 매물 위치로 옮기고
            _showRoom(r); // 정보창도 같이 띄움
          },
        );
      },
    );
  }

  Widget _limitSlider({
    required String label,
    required String valueText,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
  }) {
    return Row(
      children: [
        SizedBox(width: 64, child: Text(label)),
        Expanded(
          child: Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 84,
          child: Text(valueText, textAlign: TextAlign.right, style: const TextStyle(fontSize: 13)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const ChickTitle('꽉BBANG')),
      body: Column(
        children: [
          // 지도
          Expanded(
            flex: 4,
            child: Stack(
              children: [
                NaverMap(
                  options: NaverMapViewOptions(
                    initialCameraPosition: NCameraPosition(target: schools[1]!.$2, zoom: 14),
                  ),
                  onMapReady: (controller) async {
                    _map = controller;
                    await _loadSchools();
                    _search();
                  },
                ),
                // 확대 · 축소 버튼 (두 손가락으로 벌려도 확대됨)
                Positioned(
                  right: 10,
                  bottom: 10,
                  child: Column(
                    children: [
                      FloatingActionButton.small(
                        heroTag: 'zoom_in',
                        backgroundColor: Colors.white,
                        foregroundColor: kInk,
                        tooltip: '확대',
                        onPressed: () => _map?.updateCamera(NCameraUpdate.zoomIn()),
                        child: const Icon(Icons.add),
                      ),
                      const SizedBox(height: 6),
                      FloatingActionButton.small(
                        heroTag: 'zoom_out',
                        backgroundColor: Colors.white,
                        foregroundColor: kInk,
                        tooltip: '축소',
                        onPressed: () => _map?.updateCamera(NCameraUpdate.zoomOut()),
                        child: const Icon(Icons.remove),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // 조건
          // 조건 영역: 높이를 제한하고 안에서 스크롤 (하단 탭까지 들어가도 화면이 넘치지 않게)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 230),
            child: SingleChildScrollView(
            child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _nlController,
                        maxLength: 200,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _parseAndConfirm(),
                        decoration: const InputDecoration(
                          hintText: '예: 성결대 다니는데 월세는 최대한 아끼고 싶어요',
                          counterText: '',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: _parsing ? null : _parseAndConfirm,
                      child: Text(_parsing ? '...' : 'AI'),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                  children: [
                    const SizedBox(width: 64, child: Text('학교')),
                    ...schools.entries.map((e) => Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(e.value.$1),
                            selected: _destId == e.key,
                            onSelected: (_) {
                              _changeSchool(e.key);
                              _search();
                            },
                          ),
                        )),
                  ],
                  ),
                ),
                _limitSlider(
                  label: '월세',
                  valueText: _rentText,
                  value: _rentLimit,
                  min: rentMin,
                  max: rentMax,
                  divisions: 16, // 5만 원 단위
                  onChanged: (v) => setState(() => _rentLimit = v),
                ),
                _limitSlider(
                  label: '학교까지',
                  valueText: _distText,
                  value: _distLimit,
                  min: distMin,
                  max: distMax,
                  divisions: 10, // 250m 단위
                  onChanged: (v) => setState(() => _distLimit = v),
                ),
                _limitSlider(
                  label: '평수',
                  valueText: _areaText,
                  value: _minPyeong,
                  min: areaMin,
                  max: areaMax,
                  divisions: 15, // 1평 단위
                  onChanged: (v) => setState(() => _minPyeong = v),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilterChip(
                    avatar: const Text('📹'),
                    label: const Text('CCTV · 보안등 보기 (확대 시)'),
                    selected: _showFacilities,
                    onSelected: (v) async {
                      setState(() => _showFacilities = v);
                      if (v) await _loadFacilities();
                      await _drawMarkers();
                    },
                  ),
                ),
                InkWell(
                  onTap: _openImportanceSheet,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      children: [
                        const Icon(Icons.tune, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(_importanceSummary, overflow: TextOverflow.ellipsis),
                        ),
                        const Text('중요도 조절 >', style: TextStyle(color: kBrown, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                ),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _loading ? null : _search,
                    child: Text(_loading ? '찾는 중...' : '추천 받기'),
                  ),
                ),
              ],
            ),
          ),
            ),
          ),

          // 결과: [기본] [내 중요도] [비교] 탭
          Expanded(
            flex: 4,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: SegmentedButton<String>(
                    segments: [
                      const ButtonSegment(value: 'base', label: Text('기본 5:5')),
                      const ButtonSegment(value: 'mine', label: Text('내 중요도')),
                      ButtonSegment(
                        value: 'compare',
                        label: const Text('비교'),
                        enabled: !_isDefaultWeights,
                      ),
                    ],
                    selected: {_view},
                    showSelectedIcon: false,
                    onSelectionChanged: (v) => _setView(v.first),
                  ),
                ),
                if (_isDefaultWeights && _rooms.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      '중요도를 정하지 않아 기본 기준(거리·예산 5:5)으로 정렬했어요. '
                      '“중요도 조절”에서 바꾸면 비교할 수 있어요.',
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ),
                Expanded(child: _view == 'compare' ? _compareList() : _rankList()),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
