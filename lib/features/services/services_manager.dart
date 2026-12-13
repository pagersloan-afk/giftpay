import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:utilityhub/core/services/user_services_api.dart';
import 'services_catalog.dart';

class ServicesManager {
  static const _key = "user_services";

  /// Loads a customer's service shortcuts and migrates the retired Food
  /// shortcut to Marketplace in both local storage and the cloud.
  static Future<List<ServiceItem>> load({required String userId}) async {
    final prefs = await SharedPreferences.getInstance();

    // Prefer the server copy, but persist any migration back to both stores.
    final cloud = await UserServicesApi.loadLayout(userId);
    if (cloud != null) {
      final normalized = _normalizeTitles(cloud);
      if (!_sameTitles(cloud, normalized)) {
        await _persistTitles(normalized, userId: userId, prefs: prefs);
      } else {
        await prefs.setString(_key, jsonEncode(normalized));
      }
      return _mapTitlesToItems(normalized);
    }

    // Fall back to the device copy and migrate it to the cloud.
    final raw = prefs.getString(_key);
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final localTitles = decoded.map((e) => e.toString()).toList();
          final normalized = _normalizeTitles(localTitles);
          if (!_sameTitles(localTitles, normalized)) {
            await _persistTitles(normalized, userId: userId, prefs: prefs);
          }
          return _mapTitlesToItems(normalized);
        }
      } catch (_) {
        // A malformed local preference should not prevent the default layout.
      }
    }

    // First-time customers receive seven editable shortcuts plus the fixed More card.
    final defaults = ServicesCatalog.all.take(7).toList();
    await save(defaults, userId: userId);
    return defaults;
  }

  /// Saves only known, unique service shortcuts (maximum seven).
  static Future<void> save(
    List<ServiceItem> items, {
    required String userId,
  }) async {
    final titles = _normalizeTitles(items.map((e) => e.title).toList())
        .take(7)
        .toList();
    final prefs = await SharedPreferences.getInstance();
    await _persistTitles(titles, userId: userId, prefs: prefs);
  }

  static List<String> _normalizeTitles(List<String> titles) {
    final migrated = titles.map((title) {
      final value = title.trim();
      if (value.toLowerCase() == 'food') return 'Marketplace';
      if (value == 'Recharge PINs & e-PINs') return 'Airtime PIN';
      return value;
    });

    final allowed = ServicesCatalog.all.map((item) => item.title).toSet();
    final result = <String>[];
    for (final title in migrated) {
      if (allowed.contains(title) && !result.contains(title)) {
        result.add(title);
      }
    }
    return result;
  }

  static bool _sameTitles(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static Future<void> _persistTitles(
    List<String> titles, {
    required String userId,
    required SharedPreferences prefs,
  }) async {
    await prefs.setString(_key, jsonEncode(titles));
    await UserServicesApi.saveLayout(userId: userId, services: titles);
  }

  static List<ServiceItem> _mapTitlesToItems(List<String> titles) {
    final byTitle = {for (final item in ServicesCatalog.all) item.title: item};
    return titles.map((title) => byTitle[title]).whereType<ServiceItem>().toList();
  }
}
