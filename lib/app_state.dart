import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'reminder.dart';
import 'workout.dart';

class Settings {
  final bool sound, vibration, voice, keepAwake;
  final bool reminder;
  final int readySecs, reminderMins; // reminderMins: minutes after midnight
  final String themeMode; // 'system' | 'light' | 'dark'
  const Settings({
    this.sound = true,
    this.vibration = true,
    this.voice = true,
    this.keepAwake = true,
    this.readySecs = 5,
    this.themeMode = 'system',
    this.reminder = false,
    this.reminderMins = 480,
  });

  Settings copyWith({
    bool? sound,
    bool? vibration,
    bool? voice,
    bool? keepAwake,
    int? readySecs,
    String? themeMode,
    bool? reminder,
    int? reminderMins,
  }) => Settings(
    sound: sound ?? this.sound,
    vibration: vibration ?? this.vibration,
    voice: voice ?? this.voice,
    keepAwake: keepAwake ?? this.keepAwake,
    readySecs: readySecs ?? this.readySecs,
    themeMode: themeMode ?? this.themeMode,
    reminder: reminder ?? this.reminder,
    reminderMins: reminderMins ?? this.reminderMins,
  );

  Map<String, dynamic> toJson() => {
    'sound': sound,
    'vibration': vibration,
    'voice': voice,
    'keepAwake': keepAwake,
    'readySecs': readySecs,
    'themeMode': themeMode,
    'reminder': reminder,
    'reminderMins': reminderMins,
  };

  factory Settings.fromJson(Map<String, dynamic> j) => Settings(
    sound: j['sound'] ?? true,
    vibration: j['vibration'] ?? true,
    voice: j['voice'] ?? true,
    keepAwake: j['keepAwake'] ?? true,
    readySecs: j['readySecs'] ?? 5,
    themeMode: j['themeMode'] ?? 'system',
    reminder: j['reminder'] ?? false,
    reminderMins: j['reminderMins'] ?? 480,
  );
}

/// Single app-wide state, persisted to SharedPreferences on every change.
class AppState extends ChangeNotifier {
  final SharedPreferences _prefs;
  late Workout current;
  late List<Workout> saved, recent;
  late Settings settings;
  late Map<String, int> log; // see dayKey

  AppState(this._prefs) {
    // Corrupt or old-format data shouldn't brick the app: fall back to defaults.
    current = _read('current', (j) => Workout.fromJson(j), presets.last);
    saved = _read(
      'saved',
      (j) => [for (final w in j) Workout.fromJson(w)],
      <Workout>[],
    );
    recent = _read(
      'recent',
      (j) => [for (final w in j) Workout.fromJson(w)],
      <Workout>[],
    );
    settings = _read('settings', (j) => Settings.fromJson(j), const Settings());
    log = _read('log', (j) => Map<String, int>.from(j), <String, int>{});
  }

  T _read<T>(String key, T Function(dynamic) parse, T fallback) {
    try {
      final raw = _prefs.getString(key);
      return raw == null ? fallback : parse(jsonDecode(raw));
    } catch (_) {
      return fallback;
    }
  }

  void _write(String key, Object value) {
    _prefs.setString(key, jsonEncode(value));
    notifyListeners();
  }

  /// Editing a loaded preset turns it into an unnamed custom workout.
  void edit(Workout w) {
    current = w.copyWith(name: w.sameAs(current) ? current.name : '');
    _write('current', current);
  }

  void load(Workout w) {
    current = w;
    _write('current', current);
  }

  void saveAs(String name) {
    current = current.copyWith(name: name);
    saved = [current, ...saved.where((w) => w.name != name)];
    _write('current', current);
    _write('saved', saved);
  }

  /// Returns an undo that puts it back where it was.
  VoidCallback deleteSaved(Workout w) {
    final i = saved.indexOf(w);
    saved = saved.where((s) => s != w).toList();
    _write('saved', saved);
    return () {
      saved = [...saved]..insert(i.clamp(0, saved.length), w);
      _write('saved', saved);
    };
  }

  void recordRun() {
    recent = [
      current,
      ...recent.where((w) => !w.sameAs(current)),
    ].take(15).toList();
    _write('recent', recent);
  }

  // ponytail: one entry per day, never pruned; ~15 KB after a year.
  void logRun(int secs) {
    final day = dayKey(DateTime.now());
    log = {...log, day: (log[day] ?? 0) + secs};
    _write('log', log);
    syncReminder(settings, log); // today is done: skip today's reminder
  }

  /// Everything, as one JSON text to keep somewhere safe.
  String backup() => jsonEncode({
    'current': current,
    'saved': saved,
    'recent': recent,
    'settings': settings,
    'log': log,
  });

  /// Replaces everything with a [backup]. Throws, changing nothing, if the
  /// text isn't a valid backup.
  void restore(String text) {
    final j = jsonDecode(text) as Map<String, dynamic>;
    Workout workout(dynamic w) {
      final parsed = Workout.fromJson(w);
      if (!parsed.inRange) throw const FormatException('workout out of range');
      return parsed;
    }

    final c = workout(j['current']);
    final s = [for (final w in j['saved']) workout(w)];
    final r = [for (final w in j['recent']) workout(w)];
    final st = Settings.fromJson(j['settings']);
    if (!['system', 'light', 'dark'].contains(st.themeMode) ||
        st.reminderMins < 0 ||
        st.reminderMins >= 24 * 60) {
      throw const FormatException('bad settings');
    }
    final l = Map<String, int>.from(j['log']);
    current = c;
    saved = s;
    recent = r;
    log = l;
    _write('current', current);
    _write('saved', saved);
    _write('recent', recent);
    _write('log', log);
    updateSettings(st);
  }

  void updateSettings(Settings s) {
    settings = s;
    _write('settings', settings);
    syncReminder(settings, log);
  }
}
