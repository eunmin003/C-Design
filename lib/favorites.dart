import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

/// 매물 찜 목록 (로그인 없이 이 폰에만 저장)
/// 어느 화면에서든 favorites.value 를 보면 되고, 바뀌면 화면이 자동으로 다시 그려짐
class Favorites {
  Favorites._();
  static final instance = Favorites._();

  static const _key = 'favorites_v1';
  final ValueNotifier<List<Room>> list = ValueNotifier([]);

  bool contains(Room r) => list.value.any((e) => e.txId == r.txId);

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return;
      list.value = (jsonDecode(raw) as List).map((e) => Room.fromJson(e)).toList();
    } catch (e) {
      debugPrint('찜 목록 불러오기 실패: $e');
    }
  }

  Future<void> toggle(Room r) async {
    final next = List<Room>.from(list.value);
    if (contains(r)) {
      next.removeWhere((e) => e.txId == r.txId);
    } else {
      next.insert(0, r);
    }
    list.value = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(next.map((e) => e.toJson()).toList()));
    } catch (e) {
      debugPrint('찜 목록 저장 실패: $e');
    }
  }

  Future<void> clear() async {
    list.value = [];
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (e) {
      debugPrint('찜 목록 삭제 실패: $e');
    }
  }
}
