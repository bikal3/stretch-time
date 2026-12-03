import 'dart:async';
import 'dart:math';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'app_state.dart';
import 'postures.dart';
import 'reminder.dart'
    show endTimerNotification, isAndroid, showTimerNotification;
import 'sheets.dart' show isWide, showPostureInfo, tabular;
import 'web_cues.dart' if (dart.library.js_interop) 'web_cues_web.dart';
import 'workout.dart';

const phaseColors = {
  Phase.ready: Color(0xFF34404A),
  Phase.work: Color(0xFF2F6B5E),
  Phase.rest: Color(0xFF55618C),
  Phase.reset: Color(0xFF866F48),
};
const phaseLabels = {
  Phase.ready: 'Get Ready',
  Phase.work: 'Work',
  Phase.rest: 'Rest',
  Phase.reset: 'Round Reset',
};
const sideLabels = ['', ' · Left', ' · Right']; // by Segment.side

/// Brighter phase colors for the dark lock-screen card.
const liveColors = {
  Phase.ready: 0xFFFFFFFF,
  Phase.work: 0xFF8FD3BC,
  Phase.rest: 0xFFAEB9E6,
  Phase.reset: 0xFFE3C98A,
};

/// The iOS Live Activity (lock screen + Dynamic Island), see AppDelegate.swift.
const liveActivity = MethodChannel('stretch_time/live_activity');

/// The Apple Health workout that runs alongside the timer, see AppDelegate.swift.
const healthWorkout = MethodChannel('stretch_time/workout');
final isIOS = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// Beeps, speech and haptics, each gated by its setting.
class Cues {
  final Settings s;
  final _tts = FlutterTts();
  final _beep = AudioPlayer(),
      _gong = AudioPlayer(),
      _keepAlive = AudioPlayer();

  Cues(this.s) {
    // Mix with (and duck) the user's music instead of stopping it.
    AudioPlayer.global.setAudioContext(
      AudioContextConfig(focus: AudioContextConfigFocus.mixWithOthers).build(),
    );
    _tts.setSpeechRate(kIsWeb ? 1.0 : 0.5);
    if (isIOS) {
      _tts.setIosAudioCategory(IosTextToSpeechAudioCategory.playback, [
        IosTextToSpeechAudioCategoryOptions.mixWithOthers,
        IosTextToSpeechAudioCategoryOptions.duckOthers,
      ]);
    }
    if (isIOS || isAndroid) {
      // A backgrounded app gets suspended, which would silence the cues while
      // the phone is locked. Looping silence keeps it running for the length
      // of the workout: iOS via the `audio` background mode in Info.plist;
      // Android via a partial wake lock (stayAwake), plus the foreground
      // service showLive starts so the app isn't frozen.
      if (isAndroid) {
        _keepAlive.setAudioContext(
          AudioContextConfig(
            focus: AudioContextConfigFocus.mixWithOthers,
            stayAwake: true,
          ).build(),
        );
      }
      _keepAlive.setReleaseMode(ReleaseMode.loop);
      _keepAlive.play(AssetSource('silence.wav'));
    }
  }

  /// Workout over: let the app suspend again once in the background.
  void finished() => _keepAlive.stop();

  void _say(String text) => kIsWeb ? webSay(text) : _tts.speak(text);

  void _sound(AudioPlayer player, String asset) =>
      kIsWeb ? webSound(asset) : player.play(AssetSource(asset));

  void countdown(int n) {
    if (s.voice) {
      _say('$n');
    } else if (s.sound) {
      _sound(_beep, 'beep.wav');
    }
    if (s.vibration) HapticFeedback.lightImpact();
  }

  void phase(String speech) {
    if (s.sound) _sound(_gong, 'gong.wav');
    if (s.voice) _say(speech);
    if (s.vibration) HapticFeedback.heavyImpact();
  }

  void dispose() {
    _tts.stop();
    if (kIsWeb) webHush();
    _beep.dispose();
    _gong.dispose();
    _keepAlive.dispose();
  }
}

class RunScreen extends StatefulWidget {
  final AppState app;
  const RunScreen(this.app, {super.key});

  @override
  State<RunScreen> createState() => _RunScreenState();
}

class _RunScreenState extends State<RunScreen> {
  late final Workout w = widget.app.current;
  late final Settings settings = widget.app.settings;
  late final Cues cues = Cues(settings);
  late final TimerEngine engine;
  late final Timer ticker;
  int? lastSecond;

  // ponytail: wall clock, so time keeps passing while the phone sleeps;
  // a manual clock change mid-workout would jump the timer.
  Duration get now =>
      Duration(microseconds: DateTime.now().microsecondsSinceEpoch);

  @override
  void initState() {
    super.initState();
    // After the frame: notifying the app's listeners mid-build is an error.
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.app.recordRun());
    engine = TimerEngine(buildPlan(w, ready: settings.readySecs), now);
    if (settings.keepAwake) WakelockPlus.enable();
    if (isIOS) healthWorkout.invokeMethod('start');
    ticker = Timer.periodic(const Duration(milliseconds: 100), (_) => tick());
    announce();
  }

  @override
  void dispose() {
    ticker.cancel();
    cues.dispose();
    WakelockPlus.disable();
    // Already ended when done; ending again could hit the workout and card
    // that "Again" has started by the time this screen is disposed.
    if (isIOS && !engine.done) {
      liveActivity.invokeMethod('end');
      healthWorkout.invokeMethod('end', false);
    }
    if (!engine.done) endTimerNotification();
    super.dispose();
  }

  String speechFor(Segment seg) => switch (seg.phase) {
    Phase.ready => 'Get ready. First, ${w.exerciseName(0)}',
    Phase.work => switch (seg.side) {
      2 => 'Switch sides',
      1 => '${w.hasNames ? w.exerciseName(seg.exercise) : 'Work'}, left side',
      _ => w.hasNames ? w.exerciseName(seg.exercise) : 'Work',
    },
    Phase.rest => 'Rest. Next, ${w.exerciseName(seg.exercise)}',
    Phase.reset => 'Round reset. Round ${seg.round} next',
  };

  void announce() {
    if (engine.done) {
      cues.phase('Workout complete. Great job!');
    } else {
      cues.phase(speechFor(engine.current));
    }
    showLive();
  }

  /// Sent on phase changes and pause/skip; the system counts down in between.
  /// iOS: the Live Activity. Android: the countdown notification.
  void showLive() {
    if (!isIOS && !isAndroid) return;
    if (engine.done) {
      if (isIOS) liveActivity.invokeMethod('end');
      endTimerNotification();
      return;
    }
    final t = now, seg = engine.current;
    final end = DateTime.now().add(Duration(milliseconds: engine.msLeft(t)));
    final name = w.exerciseName(seg.exercise);
    final title = seg.phase == Phase.work
        ? name + sideLabels[seg.side]
        : 'Next: $name';
    final detail =
        'Round ${seg.round}/${w.rounds} · Exercise ${seg.exercise + 1}/${w.count}';
    if (isAndroid) {
      showTimerNotification(
        '${phaseLabels[seg.phase]} · $title',
        engine.paused ? 'Paused · ${fmt(engine.secondsLeft(t))} left' : detail,
        engine.paused ? null : end.millisecondsSinceEpoch,
      );
      return;
    }
    liveActivity.invokeMethod('update', {
      'phase': phaseLabels[seg.phase],
      'title': title,
      'detail': detail,
      'color': liveColors[seg.phase],
      'start': end.subtract(Duration(seconds: seg.secs)).millisecondsSinceEpoch,
      'end': end.millisecondsSinceEpoch,
      if (engine.paused) 'pausedSecs': engine.secondsLeft(t),
    });
  }

  void tick() {
    final t = now;
    if (engine.update(t)) {
      lastSecond = null;
      announce();
    }
    // Outside the branch above: skipping the last segment finishes the
    // workout inside engine.skip, so update() here reports no change.
    if (engine.done && ticker.isActive) {
      ticker.cancel();
      cues.finished();
      widget.app.logRun(engine.spentSecs(now));
      if (isIOS) healthWorkout.invokeMethod('end', true);
    }
    final left = engine.secondsLeft(t);
    if (left == lastSecond) return; // repaint only when the display changes
    if (lastSecond != null && left <= 3 && left > 0 && !engine.paused) {
      cues.countdown(left);
    }
    setState(() => lastSecond = left);
  }

  void act(void Function(Duration) f) {
    f(now);
    lastSecond = null;
    tick();
    showLive();
    if (isIOS) healthWorkout.invokeMethod(engine.paused ? 'pause' : 'resume');
    setState(() {});
  }

  Future<void> confirmStop() async {
    if (engine.done) {
      Navigator.pop(context);
      return;
    }
    final wasPaused = engine.paused;
    act(engine.pause);
    final stop = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('End workout?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Keep going'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('End'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (stop == true) {
      // Credit the time actually done; 0 while still in Get Ready.
      final secs = engine.spentSecs(now);
      if (secs > 0) widget.app.logRun(secs);
      Navigator.pop(context);
      return;
    }
    if (!wasPaused) act(engine.resume);
  }

  @override
  Widget build(BuildContext context) {
    final t = now;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) => didPop ? null : confirmStop(),
      // Keyboard control for the web/desktop.
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.space): togglePause,
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              act(engine.skip),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              act(engine.back),
          const SingleActivator(LogicalKeyboardKey.escape): confirmStop,
        },
        child: Focus(
          autofocus: true,
          child: engine.done ? doneView() : runView(t),
        ),
      ),
    );
  }

  void togglePause() {
    if (engine.done) {
      Navigator.pop(context);
    } else {
      act(engine.paused ? engine.resume : engine.pause);
    }
  }

  Widget runView(Duration t) {
    final seg = engine.current;
    final total = engine.plan.fold(0, (s, p) => s + p.secs);
    final next = switch (seg.phase) {
      Phase.work => null,
      _ => 'Next: ${w.exerciseName(seg.exercise)}',
    };
    // Rest and Get Ready preview the next exercise.
    final name = w.exerciseName(seg.exercise);
    final image = postureImage(w.exercises[seg.exercise]);
    final tips = tipsFor(w.exercises[seg.exercise]);
    final figure = image == null ? null : postureCard(image);
    final clock = ringClock(t);
    final wide = isWide(context);
    // During work, the next exercise (or side) coming up.
    final upNext = seg.phase == Phase.work
        ? engine.plan
              .skip(engine.index + 1)
              .where((s) => s.phase == Phase.work)
              .firstOrNull
        : null;
    final base = phaseColors[seg.phase]!;

    return Scaffold(
      body: AnimatedContainer(
        duration: const Duration(milliseconds: 600),
        curve: Curves.easeInOut,
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -0.2),
            radius: 1.1,
            colors: [Color.lerp(base, Colors.white, 0.14)!, base],
          ),
        ),
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: Colors.white),
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1000),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          IconButton(
                            iconSize: 30,
                            color: Colors.white,
                            tooltip: 'End workout',
                            onPressed: confirmStop,
                            icon: const Icon(Icons.close),
                          ),
                          const Spacer(),
                          if (tips != null)
                            IconButton(
                              iconSize: 28,
                              color: Colors.white,
                              tooltip: 'Form tips',
                              onPressed: () =>
                                  showPostureInfo(context, name, tips),
                              icon: const Icon(Icons.info_outline_rounded),
                            ),
                          if (seg.phase != Phase.ready)
                            Text(
                              'Round ${seg.round}/${w.rounds}',
                              style: const TextStyle(fontSize: 18),
                            ),
                        ],
                      ),
                      const Spacer(),
                      Text(
                        phaseLabels[seg.phase]!.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 20,
                          letterSpacing: 4,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (seg.phase == Phase.work)
                        Text(
                          w.exerciseName(seg.exercise) + sideLabels[seg.side],
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 34,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      if (figure != null && !wide)
                        Flexible(
                          flex: 3,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: figure,
                          ),
                        ),
                      // Flexible bounds the height so the clock fills big windows without overflowing.
                      Flexible(
                        flex: 4,
                        child: figure != null && wide
                            ? Row(
                                children: [
                                  Expanded(child: clock),
                                  const SizedBox(width: 32),
                                  figure,
                                ],
                              )
                            : clock,
                      ),
                      if (seg.phase == Phase.work)
                        Text(
                          'Exercise ${seg.exercise + 1} of ${w.count}',
                          style: const TextStyle(fontSize: 18),
                        ),
                      if (upNext != null)
                        Text(
                          'Up next: ${w.exerciseName(upNext.exercise)}${sideLabels[upNext.side]}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 16,
                            color: Colors.white70,
                          ),
                        ),
                      if (next != null)
                        Text(next, style: const TextStyle(fontSize: 22)),
                      const Spacer(),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: 1 - engine.totalLeft(t) / total,
                          minHeight: 8,
                          color: Colors.white,
                          backgroundColor: Colors.black26,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${fmt(engine.totalLeft(t))} remaining',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontFeatures: tabular,
                        ),
                      ),
                      const SizedBox(height: 28),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          roundButton(
                            Icons.skip_previous_rounded,
                            'Back',
                            () => act(engine.back),
                          ),
                          roundButton(
                            engine.paused
                                ? Icons.play_arrow_rounded
                                : Icons.pause_rounded,
                            engine.paused ? 'Resume' : 'Pause',
                            togglePause,
                            big: true,
                          ),
                          roundButton(
                            Icons.skip_next_rounded,
                            'Skip',
                            () => act(engine.skip),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (wide)
                        const Text(
                          'Space  pause / resume   ·   ← →  back / skip   ·   Esc  end',
                          style: TextStyle(color: Colors.white54),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The countdown inside a ring that drains over the current segment.
  Widget ringClock(Duration t) {
    final seg = engine.current;
    final paused = engine.paused;
    // Aim where the ring will be at the next tick, and animate there over a
    // second, so it sweeps smoothly although we repaint once per second.
    final target = paused
        ? engine.msLeft(t) / (seg.secs * 1000)
        : max(0, engine.secondsLeft(t) - 1) / seg.secs;
    // Center loosens a tight parent (the wide layout's Expanded), which
    // would otherwise stretch the square and push the digits past the ring.
    return Center(
      child: AspectRatio(
        aspectRatio: 1,
        child: Stack(
          fit: StackFit.expand,
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(end: target.clamp(0, 1).toDouble()),
              duration: const Duration(seconds: 1),
              builder: (_, v, _) =>
                  CustomPaint(painter: RingPainter(v, dim: paused)),
            ),
            FractionallySizedBox(
              widthFactor: 0.68,
              child: FittedBox(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      fmt(engine.secondsLeft(t)),
                      style: const TextStyle(
                        fontSize: 150,
                        height: 1.1,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -4,
                        fontFeatures: tabular,
                      ),
                    ),
                    // Always laid out, so pausing doesn't resize the clock.
                    Opacity(
                      opacity: paused ? 1 : 0,
                      child: const Text(
                        'PAUSED',
                        style: TextStyle(
                          fontSize: 26,
                          letterSpacing: 8,
                          fontWeight: FontWeight.w600,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The posture image on a white card, so any artwork background fits.
  Widget postureCard(String path) => AspectRatio(
    aspectRatio: 1,
    child: Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Image.asset(path, fit: BoxFit.contain),
    ),
  );

  Widget roundButton(
    IconData icon,
    String label,
    VoidCallback onTap, {
    bool big = false,
  }) => Material(
    color: big ? Colors.black45 : Colors.black26,
    shape: const CircleBorder(),
    child: IconButton(
      tooltip: label,
      onPressed: onTap,
      iconSize: big ? 56 : 34,
      padding: EdgeInsets.all(big ? 20 : 14),
      icon: Icon(icon, color: Colors.white),
    ),
  );

  Widget doneView() => Scaffold(
    body: DefaultTextStyle.merge(
      style: const TextStyle(color: Colors.white),
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF5A9A8B), Color(0xFF2F6B5E)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.emoji_events_rounded,
                    size: 96,
                    color: Colors.white,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Workout complete!',
                    style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${fmt(w.totalSecs)} · ${plural(w.count, 'exercise')} · ${plural(w.rounds, 'round')}',
                    style: const TextStyle(fontSize: 18),
                  ),
                  if (streak(widget.app.log, DateTime.now()) case final d
                      when d > 1) ...[
                    const SizedBox(height: 8),
                    Text(
                      '🔥 $d-day streak',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                  const SizedBox(height: 40),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 16,
                          ),
                        ),
                        onPressed: () => Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(
                            builder: (_) => RunScreen(widget.app),
                          ),
                        ),
                        icon: const Icon(Icons.replay),
                        label: const Text('Again'),
                      ),
                      const SizedBox(width: 12),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 32,
                            vertical: 16,
                          ),
                        ),
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Done'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// A track with the remaining [fraction] drawn clockwise from the top,
/// and a dot on its leading edge.
class RingPainter extends CustomPainter {
  final double fraction;
  final bool dim;
  const RingPainter(this.fraction, {this.dim = false});

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.shortestSide * 0.035;
    final r = size.shortestSide / 2 - stroke;
    final c = size.center(Offset.zero);
    final rect = Rect.fromCircle(center: c, radius: r);
    final color = Colors.white.withValues(alpha: dim ? 0.45 : 1);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = Colors.black.withValues(alpha: 0.18),
    );
    if (fraction <= 0) return;
    final sweep = 2 * pi * fraction;
    canvas.drawArc(
      rect,
      -pi / 2,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
    final end = c + Offset(cos(sweep - pi / 2), sin(sweep - pi / 2)) * r;
    canvas.drawCircle(end, stroke * 0.95, Paint()..color = color);
  }

  @override
  bool shouldRepaint(RingPainter old) =>
      old.fraction != fraction || old.dim != dim;
}
