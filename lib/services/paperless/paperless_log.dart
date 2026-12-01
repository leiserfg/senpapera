import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

abstract final class PaperlessLog {
  static const _name = 'Senpapera.Paperless';
  static final ValueNotifier<List<String>> _entries = ValueNotifier([]);

  static ValueListenable<List<String>> get listenable => _entries;
  static List<String> get snapshot => List.unmodifiable(_entries.value);

  static void info(String message) => _write('INFO', message, 800);
  static void warning(String message) => _write('WARN', message, 900);
  static void error(String message) => _write('ERROR', message, 1000);

  static void _write(String level, String message, int logLevel) {
    final line = '${DateTime.now().toIso8601String()} $level $message';
    final entries = [..._entries.value, line];
    if (entries.length > 300) entries.removeRange(0, entries.length - 300);
    _entries.value = entries;
    developer.log(message, name: _name, level: logLevel);
  }
}
