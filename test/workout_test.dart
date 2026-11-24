import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stretch_time/postures.dart';
import 'package:stretch_time/workout.dart';

Duration s(num secs) => Duration(milliseconds: (secs * 1000).round());

void main() {
  // 30/15, 10 ex, 3 rounds, 10 reset, run as a circuit (the default)
  final hiit = presets.last;

  test('plan matches the reference screenshot total', () {
    expect(fmt(hiit.totalSecs), '22:05');
    expect(buildPlan(hiit).last.phase, Phase.work); // no trailing rest/reset
    expect(buildPlan(hiit.copyWith(rest: 0, reset: 0)).length, 30);
    expect(buildPlan(hiit, ready: 5).first.phase, Phase.ready);
  });

  test('per-exercise order runs each exercise for all rounds first', () {
    final w = presets.last
        .withCount(2)
        .copyWith(circuit: false); // 30/15, 3 rounds
    final work = buildPlan(w).where((p) => p.phase == Phase.work);
    expect(
      [for (final p in work) (p.exercise, p.round)],
      [
        (0, 1), (0, 2), (0, 3), (1, 1), (1, 2), (1, 3), //
      ],
    );
    // Rest between every set, no Round Reset: 6×30 + 5×15.
    expect(w.totalSecs, 255);
    expect(buildPlan(w).any((p) => p.phase == Phase.reset), isFalse);
    // Same exercise list as a circuit: 0,1,0,1,0,1.
    final circ = buildPlan(w.copyWith(circuit: true))
        .where((p) => p.phase == Phase.work);
    expect([for (final p in circ) p.exercise], [0, 1, 0, 1, 0, 1]);
  });

  test('order survives save/load; old data defaults to circuit', () {
    final each = hiit.copyWith(circuit: false);
    expect(Workout.fromJson(each.toJson()).circuit, isFalse);
    expect(Workout.fromJson(each.toJson()..remove('circuit')).circuit, isTrue);
    expect(each.sameAs(hiit), isFalse);
  });

  test('rest segment points at the next exercise', () {
    // The first stretch is both-sides: left, right, then the rest.
    final p = buildPlan(presets.first);
    expect(p[2].phase, Phase.rest);
    expect(p[2].exercise, 1);
  });

  test('engine counts down, catches up, pauses, skips, goes back', () {
    final e = TimerEngine(buildPlan(hiit), s(0));
    expect(e.secondsLeft(s(0.1)), 30);
    expect(e.totalLeft(s(0)), 1325);

    // App was asleep for 35s: lands 5s into the first rest.
    expect(e.update(s(35)), isTrue);
    expect(e.current.phase, Phase.rest);
    expect(e.secondsLeft(s(35)), 10);

    e.pause(s(35));
    expect(e.update(s(500)), isFalse);
    expect(e.secondsLeft(s(500)), 10);
    e.resume(s(500));
    expect(e.secondsLeft(s(501)), 9);

    e.skip(s(501));
    expect(e.current.phase, Phase.work);
    expect(e.current.exercise, 1);

    e.back(s(501.5)); // within 2s -> previous segment, full length
    expect(e.current.phase, Phase.rest);
    expect(e.secondsLeft(s(501.5)), 15);

    e.update(s(100000));
    expect(e.done, isTrue);
    expect(e.totalLeft(s(100000)), 0);
  });

  test('withCount keeps names and pads with blanks', () {
    final w = presets.first.withCount(10);
    expect(w.exercises[0], 'Neck stretch');
    expect(w.exerciseName(9), 'Exercise 10');
    expect(w.withCount(2).exercises, ['Neck stretch', 'Shoulder rolls']);
  });

  test('streak counts back from today, or from yesterday', () {
    final today = DateTime(2026, 3, 2); // crosses into February
    final log = {
      for (final d in ['2026-02-27', '2026-02-28', '2026-03-01']) d: 60,
    };
    expect(streak(log, today), 3); // today not done yet
    expect(streak({...log, '2026-03-02': 60}, today), 4);
    expect(streak(log, DateTime(2026, 3, 3)), 0); // missed yesterday
    expect(weekSecs({...log, '2026-02-23': 60}, today), 180); // 8 days ago
  });

  test('time spent skips Get Ready, skipped time and pauses', () {
    const w = Workout(
      work: 30,
      rest: 10,
      exercises: ['', ''],
      rounds: 1,
      reset: 0,
    );
    final e = TimerEngine(buildPlan(w, ready: 5), Duration.zero);
    expect(e.spentSecs(s(3)), 0); // still in Get Ready
    e.update(s(25));
    expect(e.spentSecs(s(25)), 20);
    e.pause(s(25));
    expect(e.spentSecs(s(100)), 20); // paused time doesn't count
    e.resume(s(100));
    e.skip(s(105)); // 25s of work skipped
    expect(e.spentSecs(s(105)), 25);
    e.skip(s(106)); // rest: 1s done, 9s skipped
    e.back(s(116)); // 10s in, restart: those 10s still count
    expect(e.spentSecs(s(116)), 36);
    e.update(s(146));
    expect(e.done, isTrue);
    expect(e.spentSecs(s(146)), 66);
    // Skipping straight through credits nothing.
    final f = TimerEngine(buildPlan(w, ready: 5), Duration.zero);
    while (!f.done) {
      f.skip(Duration.zero);
    }
    expect(f.spentSecs(Duration.zero), 0);
  });

  test('every named preset exercise has form tips', () {
    for (final w in presets) {
      for (final name in w.exercises.where((e) => e.isNotEmpty)) {
        expect(tipsFor(name), isNotNull, reason: name);
      }
    }
    expect(slug(" Child's pose "), 'childs-pose');
  });

  test('posture images are found by exercise name', () {
    assetPaths = {'assets/postures/quad-stretch.png'};
    expect(postureImage('Quad stretch'), 'assets/postures/quad-stretch.png');
    expect(postureImage('Butterfly'), isNull);
  });

  test('a both-sides stretch runs left then right with no rest between', () {
    const w = Workout(
      work: 30,
      rest: 10,
      exercises: ['Quad stretch', 'Butterfly'],
      sided: [true, false],
      rounds: 2,
      reset: 20,
    );
    final p = buildPlan(w);
    expect(
      [for (final s in p) (s.phase, s.exercise, s.side)],
      [
        (Phase.work, 0, 1), (Phase.work, 0, 2), (Phase.rest, 1, 0), //
        (Phase.work, 1, 0), (Phase.reset, 0, 0),
        (Phase.work, 0, 1), (Phase.work, 0, 2), (Phase.rest, 1, 0),
        (Phase.work, 1, 0),
      ],
    );
    expect(w.totalSecs, 6 * 30 + 2 * 10 + 20);
    final each = buildPlan(w.copyWith(circuit: false))
        .where((s) => s.phase == Phase.work);
    expect(
      [for (final s in each) (s.exercise, s.round, s.side)],
      [(0, 1, 1), (0, 1, 2), (0, 2, 1), (0, 2, 2), (1, 1, 0), (1, 2, 0)],
    );
  });

  test('sided survives save/load, resizing, and old data', () {
    const w = Workout(
      work: 30,
      rest: 10,
      exercises: ['a', 'b'],
      sided: [false, true],
      rounds: 1,
      reset: 0,
    );
    expect(Workout.fromJson(w.toJson()).isSided(1), isTrue);
    expect(Workout.fromJson(w.toJson()..remove('sided')).isSided(1), isFalse);
    expect(w.withCount(3).sided, [false, true, false]);
    expect(w.withCount(1).sided, [false]);
    expect(w.sameAs(w.copyWith(sided: [false, false])), isFalse);
    expect(w.sameAs(w.copyWith(sided: [false, true])), isTrue);
  });

  test('presets mark exactly the one-sided stretches', () {
    const expected = {
      'Neck stretch', 'Neck tilt', 'Side bend', 'Quad stretch',
      'Hip flexor lunge', 'Triceps stretch', 'Wrist stretch', 'Seated twist',
      'Hamstring stretch', 'Pigeon pose', 'Calf stretch', 'Supine twist', //
    };
    for (final w in presets) {
      for (var i = 0; i < w.count; i++) {
        expect(
          w.isSided(i),
          expected.contains(w.exercises[i]),
          reason: '${w.name}: ${w.exercises[i]}',
        );
      }
    }
  });

  test('next reminder is today if still ahead and not done, else tomorrow', () {
    final morning = DateTime(2026, 2, 28, 7);
    expect(nextReminder(morning, 480, false), DateTime(2026, 2, 28, 8));
    expect(nextReminder(morning, 480, true), DateTime(2026, 3, 1, 8));
    expect(
      nextReminder(DateTime(2026, 2, 28, 21), 480, false),
      DateTime(2026, 3, 1, 8),
    );
    expect(
      nextReminder(DateTime(2026, 2, 28, 8), 480, false),
      DateTime(2026, 3, 1, 8),
    );
    expect(
      nextReminder(morning, 23 * 60 + 45, false),
      DateTime(2026, 2, 28, 23, 45),
    );
  });

  test('a share code round-trips; broken or out-of-range ones throw', () {
    final w = presets.first;
    final back = fromShareCode(shareCode(w));
    expect(back.sameAs(w), isTrue);
    expect(back.name, w.name);
    expect(shareCode(w), isNot(contains('=')));
    expect(() => fromShareCode('not a workout'), throwsA(anything));
    expect(
      () => fromShareCode(shareCode(w.copyWith(rounds: 1000000))),
      throwsFormatException,
    );
  });

  test('suggested names all have tips and a posture picture', () {
    for (final n in libraryNames) {
      expect(tipsFor(n), isNotNull, reason: n);
      expect(
        File('assets/postures/${slug(n)}.png').existsSync(),
        isTrue,
        reason: n,
      );
    }
    expect(libraryNames, contains("Child's pose"));
  });
}
