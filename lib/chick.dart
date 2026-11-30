import 'dart:math' as math;

import 'package:flutter/material.dart';

// ───────── 꽉BBANG 색 (노란 병아리 테마) ─────────
const kYellow = Color(0xFFFFD43B); // 메인 노랑
const kYellowDeep = Color(0xFFF2A900); // 진한 노랑 (마커·강조)
const kYellowSoft = Color(0xFFFFF1B8); // 연한 노랑 (카드 배경)
const kCream = Color(0xFFFFFBEB); // 화면 배경
const kInk = Color(0xFF3B2F12); // 글자 (노랑 위에서도 잘 읽히는 진갈색)
const kBrown = Color(0xFF8A5A00); // 링크·강조 글자
const kBeak = Color(0xFFFF8A3D); // 부리 주황

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: kYellow,
    primary: kYellowDeep,
    onPrimary: kInk,
    primaryContainer: kYellow,
    onPrimaryContainer: kInk,
    secondaryContainer: kYellowSoft,
    onSecondaryContainer: kInk,
    surface: kCream,
    onSurface: kInk,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: kCream,
    appBarTheme: const AppBarTheme(
      backgroundColor: kYellow,
      foregroundColor: kInk,
      elevation: 0,
      titleTextStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: kInk),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: kYellow,
      labelTextStyle: WidgetStateProperty.all(const TextStyle(fontSize: 12, color: kInk)),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: kYellowSoft, width: 1.5),
      ),
    ),
    chipTheme: ChipThemeData(
      selectedColor: kYellow,
      backgroundColor: Colors.white,
      side: const BorderSide(color: kYellowSoft),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: kYellow,
        foregroundColor: kInk,
        textStyle: const TextStyle(fontWeight: FontWeight.w800),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: kYellowDeep,
      thumbColor: kYellowDeep,
      inactiveTrackColor: kYellowSoft,
    ),
  );
}

// ───────── 병아리 캐릭터 (직접 그린 그림, 이미지 파일 없음) ─────────

/// 동그란 노란 병아리. [happy]면 눈웃음, 아니면 동그란 눈
class Chick extends StatelessWidget {
  final double size;
  final bool happy;
  const Chick({super.key, this.size = 40, this.happy = false});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _ChickPainter(happy)),
    );
  }
}

class _ChickPainter extends CustomPainter {
  final bool happy;
  _ChickPainter(this.happy);

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final body = Paint()..color = kYellow;
    final line = Paint()
      ..color = kYellowDeep
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.04;

    // 머리 위 깃털 세 가닥
    final tuft = Paint()
      ..color = kYellowDeep
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.05
      ..strokeCap = StrokeCap.round;
    for (final dx in [-0.08, 0.0, 0.08]) {
      canvas.drawLine(Offset(w * (0.5 + dx), h * 0.14), Offset(w * (0.5 + dx * 1.6), h * 0.03), tuft);
    }

    // 몸통
    final center = Offset(w * 0.5, h * 0.56);
    final r = w * 0.42;
    canvas.drawCircle(center, r, body);
    canvas.drawCircle(center, r, line);

    // 날개
    final wing = Paint()..color = kYellowDeep.withValues(alpha: 0.55);
    canvas.drawOval(Rect.fromCenter(center: Offset(w * 0.16, h * 0.66), width: w * 0.16, height: h * 0.24), wing);
    canvas.drawOval(Rect.fromCenter(center: Offset(w * 0.84, h * 0.66), width: w * 0.16, height: h * 0.24), wing);

    // 눈
    final eye = Paint()..color = kInk;
    if (happy) {
      final arc = Paint()
        ..color = kInk
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.045
        ..strokeCap = StrokeCap.round;
      for (final x in [0.36, 0.64]) {
        canvas.drawArc(Rect.fromCenter(center: Offset(w * x, h * 0.50), width: w * 0.13, height: h * 0.10),
            math.pi, math.pi, false, arc);
      }
    } else {
      for (final x in [0.36, 0.64]) {
        canvas.drawCircle(Offset(w * x, h * 0.48), w * 0.055, eye);
        canvas.drawCircle(Offset(w * (x + 0.018), h * 0.465), w * 0.018, Paint()..color = Colors.white);
      }
    }

    // 볼터치
    final cheek = Paint()..color = const Color(0xFFFF9EAA).withValues(alpha: 0.7);
    canvas.drawOval(Rect.fromCenter(center: Offset(w * 0.29, h * 0.61), width: w * 0.12, height: h * 0.07), cheek);
    canvas.drawOval(Rect.fromCenter(center: Offset(w * 0.71, h * 0.61), width: w * 0.12, height: h * 0.07), cheek);

    // 부리
    final beak = Path()
      ..moveTo(w * 0.42, h * 0.57)
      ..lineTo(w * 0.58, h * 0.57)
      ..lineTo(w * 0.50, h * 0.67)
      ..close();
    canvas.drawPath(beak, Paint()..color = kBeak);
  }

  @override
  bool shouldRepaint(covariant _ChickPainter old) => old.happy != happy;
}

/// 병아리 + 한마디 (빈 화면, 안내용)
class ChickMessage extends StatelessWidget {
  final String text;
  final bool happy;
  final double size;
  const ChickMessage(this.text, {super.key, this.happy = false, this.size = 72});

  @override
  Widget build(BuildContext context) {
    // 좁은 칸에서도 넘치지 않게 스크롤 가능
    return Center(
      child: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Chick(size: size, happy: happy),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center, style: const TextStyle(color: kInk, height: 1.5)),
          ],
        ),
      ),
    );
  }
}

/// 앱바 제목: 병아리 + 글자
class ChickTitle extends StatelessWidget {
  final String text;
  const ChickTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Chick(size: 30, happy: true),
        const SizedBox(width: 8),
        Text(text),
      ],
    );
  }
}
