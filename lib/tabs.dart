import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'chick.dart';
import 'favorites.dart';
import 'main.dart';

const _pyeong = 3.3058;

/// 하단 탭: 홈(지도) · 찜 · 자취 정보 · 마이페이지
class RootScreen extends StatefulWidget {
  const RootScreen({super.key});

  @override
  State<RootScreen> createState() => _RootScreenState();
}

class _RootScreenState extends State<RootScreen> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    Favorites.instance.load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // IndexedStack: 탭을 바꿔도 지도·검색 결과가 그대로 남아 있음
      body: IndexedStack(
        index: _tab,
        children: const [MapScreen(), FavoritesScreen(), InfoScreen(), MyPageScreen()],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          const NavigationDestination(icon: Icon(Icons.map_outlined), selectedIcon: Icon(Icons.map), label: '홈'),
          NavigationDestination(
            icon: ValueListenableBuilder<List<Room>>(
              valueListenable: Favorites.instance.list,
              builder: (_, favs, __) => Badge(
                isLabelVisible: favs.isNotEmpty,
                label: Text('${favs.length}'),
                child: const Icon(Icons.favorite_border),
              ),
            ),
            selectedIcon: const Icon(Icons.favorite),
            label: '찜',
          ),
          const NavigationDestination(icon: Icon(Icons.article_outlined), selectedIcon: Icon(Icons.article), label: '자취 정보'),
          const NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: '마이'),
        ],
      ),
    );
  }
}

// ───────────────────────── 자취 정보 ─────────────────────────

class InfoScreen extends StatelessWidget {
  const InfoScreen({super.key});

  static const _links = [
    ('국토교통부 실거래가 공개시스템', '계약 전에 이 동네의 실제 전월세 거래 금액 확인', 'https://rt.molit.go.kr'),
    ('대법원 인터넷등기소', '등기부등본으로 집주인과 근저당(빚) 확인', 'https://www.iros.go.kr'),
    ('정부24', '이사 후 전입신고와 확정일자', 'https://www.gov.kr'),
    ('주택도시보증공사(HUG)', '전세보증금 반환보증 안내', 'https://www.khug.or.kr'),
    ('마이홈포털', '청년 월세 지원 등 주거복지 정보', 'https://www.myhome.go.kr'),
    ('안양시청', '안양시 청년 정책과 생활 정보', 'https://www.anyang.go.kr'),
  ];

  static const _checklist = [
    '등기부등본에서 집주인 이름과 근저당 금액 확인하기',
    '계약은 집주인 본인(또는 위임장 확인)과 하기',
    '입주하면 바로 전입신고하고 확정일자 받기',
    '이 동네 실거래가와 비교해서 너무 비싸거나 싸지 않은지 보기',
  ];

  Future<void> _open(BuildContext context, String url) async {
    final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('링크를 열 수 없어요')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const ChickTitle('자취 정보')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('계약 전 체크리스트', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  ..._checklist.map((t) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.check_circle, size: 18, color: kYellowDeep),
                            const SizedBox(width: 8),
                            Expanded(child: Text(t)),
                          ],
                        ),
                      )),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text('도움이 되는 사이트', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          ..._links.map((l) => Card(
                child: ListTile(
                  title: Text(l.$1),
                  subtitle: Text(l.$2),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () => _open(context, l.$3),
                ),
              )),
        ],
      ),
    );
  }
}

// ───────────────────────── 찜 ─────────────────────────

class FavoritesScreen extends StatelessWidget {
  const FavoritesScreen({super.key});

  void _showDetail(BuildContext context, Room r) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${r.dong} ${r.houseType}', style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text('보증금 ${r.deposit}만 원 / 월세 ${r.rent}만 원'),
            Text('학교까지 약 ${r.distance}m (직선거리, 찜할 때 기준)'),
            if (r.areaM2 != null) Text('면적 ${r.areaM2}㎡ (약 ${(r.areaM2! / _pyeong).toStringAsFixed(1)}평)'),
            if (r.buildYear != null) Text('${r.buildYear}년 준공'),
            if (r.contractDate != null) Text('계약일 ${r.contractDate}'),
            if (r.cctvNearby != null)
              Text('반경 200m 안: 📹 CCTV ${r.cctvNearby}곳 · 💡 보안등 ${r.lightNearby}곳'),
            if (r.approxLocation)
              const Text('※ 단독·다가구는 동 단위 위치라 실제 위치와 다를 수 있어요',
                  style: TextStyle(color: Colors.orange)),
            const SizedBox(height: 8),
            const Text('국토교통부 전월세 실거래 사례이며, 현재 계약 가능한 매물이 아니에요.',
                style: TextStyle(fontSize: 12, color: Colors.grey)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const ChickTitle('찜한 방')),
      body: ValueListenableBuilder<List<Room>>(
        valueListenable: Favorites.instance.list,
        builder: (context, favs, _) {
          if (favs.isEmpty) {
            return const ChickMessage('아직 찜한 방이 없어요\n홈에서 마음에 드는 방의 ♡를 눌러 보세요');
          }
          return ListView.builder(
            itemCount: favs.length,
            itemBuilder: (_, i) {
              final r = favs[i];
              return ListTile(
                leading: const Icon(Icons.favorite, color: Colors.pink),
                title: Text('${r.dong} · ${r.houseType}'),
                subtitle: Text('보증금 ${r.deposit} / 월세 ${r.rent} · 학교까지 ${r.distance}m'),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: '찜 해제',
                  onPressed: () => Favorites.instance.toggle(r),
                ),
                onTap: () => _showDetail(context, r),
              );
            },
          );
        },
      ),
    );
  }
}

// ───────────────────────── 마이페이지 ─────────────────────────

class MyPageScreen extends StatelessWidget {
  const MyPageScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const ChickTitle('마이페이지')),
      body: ListView(
        children: [
          const ListTile(
            leading: CircleAvatar(backgroundColor: kYellowSoft, child: Chick(size: 34)),
            title: Text('비회원으로 이용 중'),
            subtitle: Text('찜 목록은 이 휴대폰에만 저장돼요'),
          ),
          const Divider(),
          ValueListenableBuilder<List<Room>>(
            valueListenable: Favorites.instance.list,
            builder: (context, favs, _) => ListTile(
              leading: const Icon(Icons.favorite_border),
              title: const Text('찜한 방'),
              trailing: Text('${favs.length}개'),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.delete_sweep_outlined),
            title: const Text('찜 목록 전체 삭제'),
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('찜 목록을 모두 지울까요?'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
                    TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('삭제')),
                  ],
                ),
              );
              if (ok == true) Favorites.instance.clear();
            },
          ),
          const Divider(),
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('데이터 출처'),
            subtitle: Text('국토교통부 전월세 실거래가 (최근 12개월)\n행정안전부 CCTV · 보안등 표준데이터'),
            isThreeLine: true,
          ),
          const ListTile(
            leading: Icon(Icons.shield_outlined),
            title: Text('개인정보'),
            subtitle: Text('입력한 문장·조건은 검색에만 쓰고 서버에 저장하지 않아요'),
          ),
          const ListTile(
            leading: Icon(Icons.apps),
            title: Text('꽉BBANG'),
            subtitle: Text('AI융합캡스톤디자인 · 전수현 · 김은민'),
          ),
        ],
      ),
    );
  }
}
