import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_state.dart';
import 'postures.dart';
import 'reminder.dart';
import 'run_screen.dart';
import 'sheets.dart';
import 'web_cues.dart' if (dart.library.js_interop) 'web_cues_web.dart';
import 'workout.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  initWebCues();
  final app = AppState(await SharedPreferences.getInstance());
  syncReminder(app.settings, app.log);
  // A shared link (?w=...): open with its workout, then tidy the address bar
  // so a reload doesn't replace later edits.
  final shared = kIsWeb ? Uri.base.queryParameters['w'] : null;
  if (shared != null) {
    try {
      app.load(fromShareCode(shared));
    } catch (_) {
      // A broken link just opens the app as usual.
    }
    webClearQuery();
  }
  assetPaths = (await AssetManifest.loadFromAssetBundle(rootBundle))
      .listAssets()
      .toSet();
  runApp(
    ListenableBuilder(
      listenable: app,
      builder: (context, _) => MaterialApp(
        title: 'StretchTime',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: ThemeMode.values.byName(app.settings.themeMode),
        home: HomeScreen(app),
      ),
    ),
  );
}

ThemeData buildTheme(Brightness b) => ThemeData(
  brightness: b,
  colorSchemeSeed: accent,
  fontFamilyFallback: const ['Roboto', 'Helvetica Neue', 'Arial'],
);

// Calm sea-glass palette: dark ink text on a soft mint-to-sage gradient.
const accent = Color(0xFF4E8C7E);
const ink = Color(0xFF173A35);
const pine = Color(0xFF2E5B53); // secondary text on the gradient
const mist = Color(0xFFCDE8DD); // light accent on ink
const brandGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xFFC6E4D8), Color(0xFFA3CFC0), Color(0xFF8BBDB3)],
);

/// Accent colors for one setting, per brightness.
class Tone {
  final IconData icon;
  final Color darkFg, darkBg, lightFg, lightBg;
  const Tone(this.icon, this.darkFg, this.darkBg, this.lightFg, this.lightBg);

  bool _dark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;
  Color fg(BuildContext c) => _dark(c) ? darkFg : lightFg;
  Color bg(BuildContext c) => _dark(c) ? darkBg : lightBg;
}

const tones = {
  'work': Tone(
    Icons.play_arrow_rounded,
    Color(0xFF8FD3BC),
    Color(0xFF1F302C),
    Color(0xFF2F6B5E),
    Color(0xFFE1EFEA),
  ),
  'rest': Tone(
    Icons.pause_rounded,
    Color(0xFFAEB9E6),
    Color(0xFF262B3D),
    Color(0xFF4C5A88),
    Color(0xFFE5E8F4),
  ),
  'exercises': Tone(
    Icons.self_improvement_rounded,
    Color(0xFFE4E0DA),
    Color(0xFF302E2B),
    Color(0xFF4A4641),
    Color(0xFFEFECE7),
  ),
  'rounds': Tone(
    Icons.replay_rounded,
    Color(0xFFE3AE98),
    Color(0xFF3A2A25),
    Color(0xFF9A5B45),
    Color(0xFFF5E6DF),
  ),
  'reset': Tone(
    Icons.schedule_rounded,
    Color(0xFFE3C98A),
    Color(0xFF353024),
    Color(0xFF8A6A2C),
    Color(0xFFF4ECDA),
  ),
};

Color muted(BuildContext c) => Theme.of(c).colorScheme.onSurfaceVariant;

class HomeScreen extends StatelessWidget {
  final AppState app;
  const HomeScreen(this.app, {super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app,
    builder: (context, _) =>
        isWide(context) ? wideLayout(context) : phoneLayout(context),
  );

  void start(BuildContext context) => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => RunScreen(app)),
  );

  // Web: centered popup. Phone apps: full page.
  void openSettings(BuildContext context) => kIsWeb
      ? showDialog(
          context: context,
          builder: (c) => Dialog(
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: 520,
              height: MediaQuery.sizeOf(c).height * 0.8,
              child: SettingsScreen(app),
            ),
          ),
        )
      : Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => SettingsScreen(app)),
        );

  // ---------------------------------------------------------------- shared

  Widget logo({double size = 40}) => Container(
    width: size,
    height: size,
    decoration: const BoxDecoration(
      shape: BoxShape.circle,
      gradient: brandGradient,
    ),
    child: Icon(Icons.self_improvement_rounded, color: ink, size: size * 0.62),
  );

  /// "🔥 5-day streak · 42 min in the last 7 days" over a week of day dots,
  /// once anything is logged.
  Widget activity(BuildContext context) {
    final now = DateTime.now();
    final days = streak(app.log, now);
    final mins = (weekSecs(app.log, now) / 60).round();
    final summary = Text.rich(
      TextSpan(
        children: [
          if (days > 0) ...[
            const WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Icon(
                Icons.local_fire_department_rounded,
                size: 20,
                color: Color(0xFFD9895B),
              ),
            ),
            TextSpan(text: ' $days-day streak · '),
          ],
          TextSpan(text: '$mins min in the last 7 days'),
        ],
      ),
      style: TextStyle(fontSize: 15, color: muted(context)),
    );
    final scheme = Theme.of(context).colorScheme;
    // Last 7 days, today on the right; filled = worked out that day.
    Widget dot(int ago) {
      final d = daysAgo(now, ago);
      final done = app.log.containsKey(dayKey(d));
      return Container(
        width: 30,
        height: 30,
        margin: const EdgeInsets.only(right: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: done ? brandGradient : null,
          color: done ? null : scheme.surfaceContainerHighest,
          border: ago == 0 ? Border.all(color: accent, width: 2) : null,
        ),
        child: Text(
          'MTWTFSS'[d.weekday - 1],
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: done ? ink : muted(context),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        summary,
        const SizedBox(height: 10),
        Row(children: [for (var i = 6; i >= 0; i--) dot(i)]),
      ],
    );
  }

  /// 2×2 grid of timing tiles plus a full-width exercises tile.
  List<Widget> settingTiles(BuildContext context) {
    final w = app.current;
    const gap = SizedBox(width: 12, height: 12);

    void edit(
      String key,
      String label,
      int value,
      List<int> quick,
      Workout Function(int) apply, {
      bool isTime = true,
      int min = 0,
    }) => showValueEditor(
      context,
      title: label,
      value: value,
      min: isTime ? min : 1,
      max: isTime ? maxSecs : 99,
      step: isTime ? 5 : 1,
      isTime: isTime,
      quick: quick,
      color: tones[key]!.fg(context),
      onChanged: (v) => app.edit(apply(v)),
    );

    Widget badge(Tone t) => Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: t.fg(context).withValues(alpha: 0.16),
        shape: BoxShape.circle,
      ),
      child: Icon(t.icon, color: t.fg(context), size: 24),
    );

    Widget tile(String key, String label, String value, VoidCallback onTap) {
      final t = tones[key]!;
      return Material(
        color: t.bg(context),
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    badge(t),
                    const Spacer(),
                    Icon(Icons.edit_outlined, size: 18, color: muted(context)),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  label,
                  style: TextStyle(fontSize: 15, color: muted(context)),
                ),
                FittedBox(
                  child: Text(
                    value,
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w700,
                      color: t.fg(context),
                      fontFeatures: tabular,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final ex = tones['exercises']!;
    return [
      Row(
        children: [
          Expanded(
            child: tile(
              'work',
              'Work',
              fmt(w.work),
              () => edit(
                'work',
                'Work',
                w.work,
                [10, 15, 20, 30, 45, 60, 90, 120],
                (v) => app.current.copyWith(work: v),
                min: 1,
              ),
            ),
          ),
          gap,
          Expanded(
            child: tile(
              'rest',
              'Rest',
              fmt(w.rest),
              () => edit('rest', 'Rest', w.rest, [
                0,
                5,
                10,
                15,
                20,
                30,
                45,
                60,
              ], (v) => app.current.copyWith(rest: v)),
            ),
          ),
        ],
      ),
      gap,
      Row(
        children: [
          Expanded(
            child: tile(
              'rounds',
              'Rounds',
              '${w.rounds}×',
              () => edit(
                'rounds',
                'Rounds',
                w.rounds,
                [1, 2, 3, 4, 5, 8, 10],
                (v) => app.current.copyWith(rounds: v),
                isTime: false,
              ),
            ),
          ),
          if (w.circuit) ...[
            gap,
            Expanded(
              child: tile(
                'reset',
                'Round Reset',
                fmt(w.reset),
                () => edit('reset', 'Round Reset', w.reset, [
                  0,
                  10,
                  15,
                  30,
                  60,
                  90,
                  120,
                ], (v) => app.current.copyWith(reset: v)),
              ),
            ),
          ],
        ],
      ),
      if (w.rounds > 1) ...[
        gap,
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<bool>(
            segments: [
              const ButtonSegment(
                value: true,
                icon: Icon(Icons.repeat_rounded),
                label: Text('Circuit', overflow: TextOverflow.ellipsis),
              ),
              ButtonSegment(
                value: false,
                icon: const Icon(Icons.repeat_one_rounded),
                label: Text(
                  '${w.rounds}× each exercise',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
            selected: {w.circuit},
            onSelectionChanged: (v) =>
                app.edit(app.current.copyWith(circuit: v.first)),
          ),
        ),
      ],
      gap,
      Material(
        color: ex.bg(context),
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => ExercisesScreen(app)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                badge(ex),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Exercises',
                        style: TextStyle(fontSize: 15, color: muted(context)),
                      ),
                      Text(
                        w.hasNames
                            ? w.exerciseNames
                            : 'Tap to name your stretches',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '${w.count}',
                  style: TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.w700,
                    color: ex.fg(context),
                    fontFeatures: tabular,
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: muted(context)),
              ],
            ),
          ),
        ),
      ),
    ];
  }

  Widget heroCard(
    BuildContext context,
    Workout w, {
    bool compact = false,
  }) => Container(
    padding: EdgeInsets.all(compact ? 24 : 40),
    decoration: BoxDecoration(
      gradient: brandGradient,
      borderRadius: BorderRadius.circular(28),
      boxShadow: [
        BoxShadow(
          color: accent.withValues(alpha: 0.3),
          blurRadius: 30,
          offset: const Offset(0, 12),
        ),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                w.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 18 : 22,
                  fontWeight: FontWeight.w600,
                  color: pine,
                ),
              ),
            ),
            if (compact) ...[
              IconButton(
                tooltip: 'Share link',
                color: pine,
                onPressed: () => shareWorkout(context, w),
                icon: const Icon(Icons.link_rounded),
              ),
              IconButton(
                tooltip: 'Save workout',
                color: pine,
                onPressed: () => askSaveName(context, app),
                icon: const Icon(Icons.bookmark_add_outlined),
              ),
            ],
          ],
        ),
        SizedBox(height: compact ? 8 : 24),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'TOTAL TIME',
              style: TextStyle(fontSize: 13, letterSpacing: 3, color: pine),
            ),
            FittedBox(
              child: Text(
                fmt(w.totalSecs),
                style: TextStyle(
                  fontSize: compact ? 88 : 150,
                  height: 1.05,
                  fontWeight: FontWeight.w800,
                  color: ink,
                  letterSpacing: -3,
                  fontFeatures: tabular,
                ),
              ),
            ),
            Text(
              '${plural(w.count, 'exercise')} · ${plural(w.rounds, 'round')} · ${fmt(w.work)} work / ${fmt(w.rest)} rest',
              style: TextStyle(fontSize: compact ? 14 : 17, color: ink),
            ),
          ],
        ),
        if (!compact) ...[
          const SizedBox(height: 24),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: ink,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 20,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: () => start(context),
                icon: const Icon(
                  Icons.play_arrow_rounded,
                  color: mist,
                  size: 30,
                ),
                label: const Text('Start workout'),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: ink,
                  side: const BorderSide(color: Color(0x66173A35)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 20,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: () => askSaveName(context, app),
                icon: const Icon(Icons.bookmark_add_outlined),
                label: const Text('Save'),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: ink,
                  side: const BorderSide(color: Color(0x66173A35)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 20,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: () => shareWorkout(context, w),
                icon: const Icon(Icons.link_rounded),
                label: const Text('Share'),
              ),
            ],
          ),
        ],
      ],
    ),
  );

  Widget sectionTitle(
    BuildContext context,
    String title, {
    String? sub,
    Widget? trailing,
    double top = 32,
  }) => Padding(
    padding: EdgeInsets.only(top: top, bottom: 12, left: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        if (sub != null) ...[
          const SizedBox(width: 12),
          Text(sub, style: TextStyle(color: muted(context))),
        ],
        const Spacer(),
        ?trailing,
      ],
    ),
  );

  Widget workoutCard(BuildContext context, Workout w) {
    final cs = Theme.of(context).colorScheme;
    final selected = w.sameAs(app.current);
    return Material(
      color: cs.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: selected ? accent : cs.outlineVariant,
          width: selected ? 2 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => app.load(w),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                w.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              SizedBox(
                height: 36,
                child: Text(
                  w.hasNames
                      ? w.exerciseNames
                      : '${plural(w.count, 'exercise')} · ${fmt(w.work)} work / ${fmt(w.rest)} rest',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: muted(context)),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(
                    fmt(w.totalSecs),
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      fontFeatures: tabular,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text('${w.rounds}×', style: TextStyle(color: muted(context))),
                  const Spacer(),
                  IconButton.filled(
                    tooltip: 'Start now',
                    style: IconButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () {
                      app.load(w);
                      start(context);
                    },
                    icon: const Icon(Icons.play_arrow_rounded),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ----------------------------------------------------------------- phone

  Widget phoneLayout(BuildContext context) {
    final w = app.current;
    final quick = [...app.saved, ...presets];
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Row(
              children: [
                logo(size: 36),
                const SizedBox(width: 10),
                const Text(
                  'StretchTime',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Saved & recent',
                  onPressed: () => showWorkouts(context, app),
                  icon: const Icon(Icons.history_rounded),
                ),
                IconButton(
                  tooltip: 'Settings',
                  onPressed: () => openSettings(context),
                  icon: const Icon(Icons.settings_outlined),
                ),
              ],
            ),
            if (app.log.isNotEmpty) ...[
              const SizedBox(height: 8),
              activity(context),
            ],
            const SizedBox(height: 16),
            heroCard(context, w, compact: true),
            sectionTitle(context, 'Customize', top: 28),
            ...settingTiles(context),
            sectionTitle(
              context,
              'Quick start',
              top: 28,
              trailing: TextButton(
                onPressed: () => showWorkouts(context, app),
                child: const Text('See all'),
              ),
            ),
            SizedBox(
              height: 168,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                itemCount: quick.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, i) =>
                    SizedBox(width: 220, child: workoutCard(context, quick[i])),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: startBar(context, w),
    );
  }

  /// Always-visible start button at the bottom of the phone layout.
  Widget startBar(BuildContext context, Workout w) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: brandGradient,
          borderRadius: BorderRadius.circular(32),
          boxShadow: [
            BoxShadow(
              color: accent.withValues(alpha: 0.35),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(32),
            onTap: () => start(context),
            child: SizedBox(
              height: 64,
              child: Row(
                children: [
                  const SizedBox(width: 8),
                  Container(
                    width: 48,
                    height: 48,
                    decoration: const BoxDecoration(
                      color: ink,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: mist,
                      size: 32,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Text(
                    'Start workout',
                    style: TextStyle(
                      color: ink,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    fmt(w.totalSecs),
                    style: const TextStyle(
                      color: ink,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      fontFeatures: tabular,
                    ),
                  ),
                  const SizedBox(width: 22),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  // ------------------------------------------------------------------ wide

  Widget wideLayout(BuildContext context) {
    final w = app.current;
    return Scaffold(
      body: SingleChildScrollView(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(40, 24, 40, 56),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      logo(size: 44),
                      const SizedBox(width: 12),
                      const Text(
                        'StretchTime',
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: () => showWorkouts(context, app),
                        icon: const Icon(Icons.history_rounded),
                        label: const Text('Saved & recent'),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: () => openSettings(context),
                        icon: const Icon(Icons.settings_outlined),
                        label: const Text('Settings'),
                      ),
                    ],
                  ),
                  if (app.log.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    activity(context),
                  ],
                  const SizedBox(height: 32),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(flex: 6, child: heroCard(context, w)),
                        const SizedBox(width: 32),
                        Expanded(
                          flex: 5,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              sectionTitle(context, 'Customize', top: 0),
                              ...settingTiles(context),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (app.saved.isNotEmpty) ...[
                    sectionTitle(
                      context,
                      'Your workouts',
                      sub: 'Click to load, ▶ to start right away',
                      top: 48,
                    ),
                    workoutGrid(context, app.saved),
                  ],
                  sectionTitle(
                    context,
                    'Presets',
                    sub: 'Ready-made routines to get you started',
                    top: 48,
                  ),
                  workoutGrid(context, presets),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget workoutGrid(BuildContext context, List<Workout> list) => LayoutBuilder(
    builder: (context, c) {
      const gap = 16.0;
      final cols = (c.maxWidth / 210).floor().clamp(1, 5);
      final width = (c.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final w in list)
            SizedBox(width: width, child: workoutCard(context, w)),
        ],
      );
    },
  );
}
