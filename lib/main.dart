import 'package:flutter/material.dart';
import 'package:flutter_naver_map/flutter_naver_map.dart';

const naverClientId = String.fromEnvironment('NAVER_MAP_CLIENT_ID');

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
    return const MaterialApp(
      title: '꽉BBANG',
      debugShowCheckedModeBanner: false,
      home: MapScreen(),
    );
  }
}

class MapScreen extends StatelessWidget {
  const MapScreen({super.key});

  static const anyangUniv = NLatLng(37.3917, 126.9193); // 안양대 근처

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('꽉BBANG')),
      body: NaverMap(
        options: const NaverMapViewOptions(
          initialCameraPosition: NCameraPosition(target: anyangUniv, zoom: 15),
        ),
        onMapReady: (controller) {
          final marker = NMarker(
            id: 'anyang_univ',
            position: anyangUniv,
            caption: const NOverlayCaption(text: '안양대학교'),
          );
          controller.addOverlay(marker);
        },
      ),
    );
  }
}