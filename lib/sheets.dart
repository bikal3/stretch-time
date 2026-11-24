import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_state.dart';
import 'postures.dart';
import 'reminder.dart';
import 'run_screen.dart';
import 'workout.dart';

const tabular = [FontFeature.tabularFigures()];

/// − / + button: tap steps once, hold repeats.
class RepeatButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback onStep;
  const RepeatButton(this.icon, this.label, this.onStep, {super.key});

  @override
  State<RepeatButton> createState() => _RepeatButtonState();
}

class _RepeatButtonState extends State<RepeatButton> {
  Timer? _timer;

  void _stop() => _timer?.cancel();

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onLongPressStart: (_) => _timer = Timer.periodic(
      const Duration(milliseconds: 80),
      (_) => widget.onStep(),
    ),
    onLongPressEnd: (_) => _stop(),
    onLongPressCancel: _stop,
    child: IconButton.filledTonal(
      tooltip: widget.label,
      iconSize: 36,
      padding: const EdgeInsets.all(14),
      onPressed: widget.onStep,
      icon: Icon(widget.icon),
    ),
  );
}

/// Desktop-width window: dialogs instead of bottom sheets, centered pages.
bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 900;

/// Bottom sheet on phones, centered dialog on wide screens.
void showPanel(
  BuildContext context, {
  required WidgetBuilder builder,
  bool tall = false,
}) {
  if (isWide(context)) {
    showDialog(
      context: context,
      builder: (c) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.only(top: 24),
            child: tall
                ? SizedBox(
                    height: MediaQuery.sizeOf(c).height * 0.75,
                    child: builder(c),
                  )
                : builder(c),
          ),
        ),
      ),
    );
  } else {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: tall,
      builder: (c) => tall
          ? FractionallySizedBox(heightFactor: 0.85, child: builder(c))
          : builder(c),
    );
  }
}

/// Centers and width-limits a page body on wide screens.
Widget pageBody(Widget child) => Center(
  child: ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 720),
    child: child,
  ),
);

/// Bottom sheet that edits one number live: hold-to-repeat −/+ and quick picks.
void showValueEditor(
  BuildContext context, {
  required String title,
  required int value,
  required int min,
  required int max,
  required int step,
  required bool isTime,
  required List<int> quick,
  required Color color,
  required ValueChanged<int> onChanged,
}) {
  showPanel(
    context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        void set(int v) {
          v = v.clamp(min, max);
          if (v == value) return;
          setState(() => value = v);
          onChanged(v);
        }

        // Snap to the step grid so 32 +5 -> 35, not 37.
        void stepBy(int dir) => set(
          dir > 0
              ? (value ~/ step) * step + step
              : ((value + step - 1) ~/ step) * step - step,
        );

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    RepeatButton(Icons.remove, 'Decrease', () => stepBy(-1)),
                    Text(
                      isTime ? fmt(value) : '$value',
                      style: TextStyle(
                        fontSize: 56,
                        fontWeight: FontWeight.w700,
                        color: color,
                        fontFeatures: tabular,
                      ),
                    ),
                    RepeatButton(Icons.add, 'Increase', () => stepBy(1)),
                  ],
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final q in quick)
                      ChoiceChip(
                        label: Text(
                          isTime
                              ? (q < 60
                                    ? '${q}s'
                                    : q % 60 == 0
                                    ? '${q ~/ 60}m'
                                    : fmt(q))
                              : '$q',
                        ),
                        selected: q == value,
                        onSelected: (_) => set(q),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Done'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

void showWorkouts(BuildContext context, AppState app) {
  showPanel(
    context,
    tall: true,
    // Own messenger, so the Undo snackbar shows in the panel, not behind it.
    builder: (context) => ScaffoldMessenger(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: DefaultTabController(
          length: 3,
          initialIndex: app.saved.isEmpty ? 0 : 1,
          child: ListenableBuilder(
            listenable: app,
            builder: (context, _) {
              Widget tile(Workout w, {VoidCallback? onDelete}) {
                final t = ListTile(
                  title: Text(w.title),
                  subtitle: Text(w.summary),
                  onTap: () {
                    app.load(w);
                    Navigator.pop(context);
                  },
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        fmt(w.totalSecs),
                        style: const TextStyle(fontFeatures: tabular),
                      ),
                      IconButton(
                        tooltip: 'Start now',
                        icon: const Icon(
                          Icons.play_circle_fill_rounded,
                          size: 34,
                        ),
                        onPressed: () {
                          final nav = Navigator.of(context);
                          app.load(w);
                          nav.pop();
                          nav.push(
                            MaterialPageRoute(builder: (_) => RunScreen(app)),
                          );
                        },
                      ),
                      // Swiping is awkward with a mouse.
                      if (onDelete != null && isWide(context))
                        IconButton(
                          tooltip: 'Delete',
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: onDelete,
                        ),
                    ],
                  ),
                );
                if (onDelete == null) return t;
                return Dismissible(
                  key: ObjectKey(w),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    color: Colors.red.shade700,
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 24),
                    child: const Icon(Icons.delete),
                  ),
                  onDismissed: (_) => onDelete(),
                  child: t,
                );
              }

              Widget empty(String msg) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    msg,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              );

              return Column(
                children: [
                  const TabBar(
                    tabs: [
                      Tab(text: 'Presets'),
                      Tab(text: 'Saved'),
                      Tab(text: 'Recent'),
                    ],
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        ListView(children: [for (final w in presets) tile(w)]),
                        ListView(
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(16),
                              child: FilledButton.icon(
                                onPressed: () => askSaveName(context, app),
                                icon: const Icon(Icons.bookmark_add_outlined),
                                label: const Text('Save current workout'),
                              ),
                            ),
                            if (app.saved.isEmpty)
                              empty(
                                'Nothing saved yet.\nSet up a workout, then save it here.',
                              ),
                            for (final w in app.saved)
                              tile(
                                w,
                                onDelete: () {
                                  final undo = app.deleteSaved(w);
                                  ScaffoldMessenger.of(context)
                                    ..clearSnackBars()
                                    ..showSnackBar(
                                      SnackBar(
                                        content: Text('Deleted ${w.title}'),
                                        persist:
                                            false, // hide after a few seconds
                                        action: SnackBarAction(
                                          label: 'Undo',
                                          onPressed: undo,
                                        ),
                                      ),
                                    );
                                },
                              ),
                            if (app.saved.isNotEmpty && !isWide(context))
                              Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                  'Swipe left to delete',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        app.recent.isEmpty
                            ? empty('Workouts you run show up here.')
                            : ListView(
                                children: [for (final w in app.recent) tile(w)],
                              ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
}

Future<void> askSaveName(BuildContext context, AppState app) async {
  final ctrl = TextEditingController(text: app.current.name);
  final name = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Save workout'),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(hintText: 'e.g. Morning Stretch'),
        onSubmitted: (v) => Navigator.pop(c, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, ctrl.text),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  ctrl.dispose();
  if (name != null && name.trim().isNotEmpty) app.saveAs(name.trim());
}

/// A link to the web app that opens with this workout loaded.
Uri shareLink(Workout w) =>
    (kIsWeb ? Uri.base : Uri.parse('https://stretch-time.bikal3.com.np/'))
        .removeFragment()
        .replace(queryParameters: {'w': shareCode(w)});

Future<void> shareWorkout(BuildContext context, Workout w) async {
  await Clipboard.setData(ClipboardData(text: '${shareLink(w)}'));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text('Link copied. Whoever opens it gets this workout.'),
    ),
  );
}

Future<void> askRestore(BuildContext context, AppState app) async {
  final ctrl = TextEditingController();
  final text = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Restore from backup'),
      content: SizedBox(
        width: 400,
        child: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 6,
          decoration: const InputDecoration(
            hintText: 'Paste a backup here',
            helperText: 'Replaces your workouts, history and settings',
            border: OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, ctrl.text),
          child: const Text('Restore'),
        ),
      ],
    ),
  );
  ctrl.dispose();
  if (text == null || text.trim().isEmpty || !context.mounted) return;
  var ok = true;
  try {
    app.restore(text.trim());
  } catch (_) {
    ok = false;
  }
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        ok
            ? 'Backup restored'
            : "That isn't a StretchTime backup; nothing changed",
      ),
    ),
  );
}

class ExercisesScreen extends StatefulWidget {
  final AppState app;
  const ExercisesScreen(this.app, {super.key});

  @override
  State<ExercisesScreen> createState() => _ExercisesScreenState();
}

class _ExercisesScreenState extends State<ExercisesScreen> {
  late final List<TextEditingController> ctrls = [
    for (final e in widget.app.current.exercises)
      TextEditingController(text: e),
  ];

  @override
  void dispose() {
    for (final c in ctrls) {
      c.dispose();
    }
    super.dispose();
  }

  late final List<bool> sided = [
    for (var i = 0; i < widget.app.current.count; i++)
      widget.app.current.isSided(i),
  ];

  void save() => widget.app.edit(
    widget.app.current.copyWith(
      exercises: [for (final c in ctrls) c.text],
      sided: [...sided],
    ),
  );

  void add() {
    if (ctrls.length >= 99) return;
    setState(() {
      ctrls.add(TextEditingController());
      sided.add(false);
    });
    save();
  }

  void remove(int i) {
    if (ctrls.length <= 1) return;
    final c = ctrls.removeAt(i);
    sided.removeAt(i);
    setState(() {});
    // The TextField still holds it until this frame rebuilds.
    WidgetsBinding.instance.addPostFrameCallback((_) => c.dispose());
    save();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Exercises (${ctrls.length})')),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: add,
      icon: const Icon(Icons.add),
      label: const Text('Add exercise'),
    ),
    body: pageBody(
      Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Name each stretch so the timer can show and say it. Pick a suggestion for its picture and tips. Tap ⇄ for both sides. Hold and drag to reorder.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                RepeatButton(
                  Icons.remove,
                  'Fewer',
                  () => remove(ctrls.length - 1),
                ),
                const SizedBox(width: 8),
                RepeatButton(Icons.add, 'More', add),
              ],
            ),
          ),
          Expanded(
            child: ReorderableListView.builder(
              padding: const EdgeInsets.only(bottom: 96),
              itemCount: ctrls.length,
              onReorderItem: (from, to) {
                setState(() {
                  ctrls.insert(to, ctrls.removeAt(from));
                  sided.insert(to, sided.removeAt(from));
                });
                save();
              },
              itemBuilder: (context, i) => ListTile(
                key: ObjectKey(ctrls[i]),
                leading: CircleAvatar(child: Text('${i + 1}')),
                title: _NameField(ctrls[i], 'Exercise ${i + 1}', save),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Both sides',
                      isSelected: sided[i],
                      color: sided[i]
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).disabledColor,
                      onPressed: () {
                        setState(() => sided[i] = !sided[i]);
                        save();
                      },
                      icon: const Icon(Icons.swap_horiz),
                    ),
                    IconButton(
                      tooltip: 'Remove',
                      onPressed: ctrls.length > 1 ? () => remove(i) : null,
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Exercise name box that suggests the built-in stretches as you type.
class _NameField extends StatefulWidget {
  final TextEditingController controller;
  final String hint;
  final VoidCallback onChanged;
  const _NameField(this.controller, this.hint, this.onChanged);

  @override
  State<_NameField> createState() => _NameFieldState();
}

class _NameFieldState extends State<_NameField> {
  final focus = FocusNode();

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawAutocomplete<String>(
    textEditingController: widget.controller,
    focusNode: focus,
    optionsBuilder: (v) {
      final q = v.text.trim().toLowerCase();
      if (q.isEmpty) return const [];
      return libraryNames.where((n) {
        final l = n.toLowerCase();
        return l.contains(q) && l != q;
      });
    },
    onSelected: (_) => widget.onChanged(),
    fieldViewBuilder: (context, controller, focusNode, submit) => TextField(
      controller: controller,
      focusNode: focusNode,
      textCapitalization: TextCapitalization.sentences,
      decoration: InputDecoration(
        hintText: widget.hint,
        border: InputBorder.none,
      ),
      onChanged: (_) => widget.onChanged(),
      onSubmitted: (_) => submit(),
    ),
    optionsViewBuilder: (context, select, options) {
      final highlighted = AutocompleteHighlightedOption.of(context);
      final list = options.toList();
      return Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240, maxWidth: 320),
            child: ListView(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              children: [
                for (var i = 0; i < list.length; i++)
                  ListTile(
                    selected: i == highlighted,
                    title: Text(list[i]),
                    onTap: () => select(list[i]),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class SettingsScreen extends StatelessWidget {
  final AppState app;
  const SettingsScreen(this.app, {super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Settings'),
      leading: kIsWeb ? const CloseButton() : null,
    ),
    body: pageBody(
      ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          final s = app.settings;
          void set(Settings v) => app.updateSettings(v);

          Widget toggle(
            IconData icon,
            String title,
            String sub,
            bool value,
            ValueChanged<bool> onChanged,
          ) => SwitchListTile(
            secondary: Icon(icon),
            title: Text(title),
            subtitle: Text(sub),
            value: value,
            onChanged: onChanged,
          );

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              _group(context, 'Appearance', [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(
                          value: 'system',
                          icon: Icon(Icons.brightness_auto_outlined),
                          label: Text('System'),
                        ),
                        ButtonSegment(
                          value: 'light',
                          icon: Icon(Icons.light_mode_outlined),
                          label: Text('Light'),
                        ),
                        ButtonSegment(
                          value: 'dark',
                          icon: Icon(Icons.dark_mode_outlined),
                          label: Text('Dark'),
                        ),
                      ],
                      selected: {s.themeMode},
                      onSelectionChanged: (v) =>
                          set(s.copyWith(themeMode: v.first)),
                    ),
                  ),
                ),
              ]),
              _group(context, 'Cues', [
                toggle(
                  Icons.record_voice_over_outlined,
                  'Voice announcements',
                  'Says the stretch name, "Rest" and counts down 3, 2, 1',
                  s.voice,
                  (v) => set(s.copyWith(voice: v)),
                ),
                toggle(
                  Icons.volume_up_outlined,
                  'Sounds',
                  'Beeps at phase changes and countdown',
                  s.sound,
                  (v) => set(s.copyWith(sound: v)),
                ),
                toggle(
                  Icons.vibration,
                  'Vibration',
                  'On phones that support it',
                  s.vibration,
                  (v) => set(s.copyWith(vibration: v)),
                ),
              ]),
              _group(context, 'Workout', [
                toggle(
                  Icons.screen_lock_portrait_outlined,
                  'Keep screen on',
                  'While a workout is running',
                  s.keepAwake,
                  (v) => set(s.copyWith(keepAwake: v)),
                ),
                const ListTile(
                  leading: Icon(Icons.timer_outlined),
                  title: Text('Get ready countdown'),
                  subtitle: Text(
                    'Time to get into position before the first exercise',
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<int>(
                      segments: [
                        for (final v in [0, 3, 5, 10])
                          ButtonSegment(
                            value: v,
                            label: Text(v == 0 ? 'Off' : '${v}s'),
                          ),
                      ],
                      selected: {s.readySecs},
                      onSelectionChanged: (v) =>
                          set(s.copyWith(readySecs: v.first)),
                    ),
                  ),
                ),
              ]),
              if (remindersSupported)
                _group(context, 'Reminder', [
                  toggle(
                    Icons.notifications_outlined,
                    'Daily reminder',
                    'Skipped on days you have already stretched',
                    s.reminder,
                    (v) async {
                      if (v && !await requestReminderPermission()) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Notifications are turned off for StretchTime in system settings',
                            ),
                          ),
                        );
                        return;
                      }
                      set(app.settings.copyWith(reminder: v));
                    },
                  ),
                  if (s.reminder)
                    ListTile(
                      leading: const Icon(Icons.schedule),
                      title: const Text('Remind me at'),
                      trailing: Text(
                        TimeOfDay(
                          hour: s.reminderMins ~/ 60,
                          minute: s.reminderMins % 60,
                        ).format(context),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      onTap: () async {
                        final t = await showTimePicker(
                          context: context,
                          initialTime: TimeOfDay(
                            hour: s.reminderMins ~/ 60,
                            minute: s.reminderMins % 60,
                          ),
                        );
                        if (t == null) return;
                        set(
                          app.settings.copyWith(
                            reminderMins: t.hour * 60 + t.minute,
                          ),
                        );
                      },
                    ),
                ]),
              _group(context, 'Data', [
                ListTile(
                  leading: const Icon(Icons.copy_all_outlined),
                  title: const Text('Copy backup'),
                  subtitle: const Text(
                    'Workouts, history and settings, to paste into a note',
                  ),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: app.backup()));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Backup copied')),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.settings_backup_restore),
                  title: const Text('Restore from backup'),
                  subtitle: const Text('Paste a backup you copied earlier'),
                  onTap: () => askRestore(context, app),
                ),
              ]),
            ],
          );
        },
      ),
    ),
  );

  Widget _group(BuildContext context, String title, List<Widget> children) =>
      Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 8, bottom: 8),
              child: Text(
                title.toUpperCase(),
                style: TextStyle(
                  fontSize: 13,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
            Card.filled(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(children: children),
            ),
          ],
        ),
      );
}

/// Posture image (when bundled) and form tips for one exercise.
void showPostureInfo(BuildContext context, String name, List<String> tips) {
  final image = postureImage(name);
  showPanel(
    context,
    builder: (context) {
      // Scrolls on short phones, where the sheet is capped below full height.
      return SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 16),
                if (image != null) ...[
                  // White behind line art, so it shows in dark mode too.
                  Container(
                    height: 240,
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Image.asset(image, fit: BoxFit.contain),
                  ),
                  const SizedBox(height: 16),
                ],
                for (final tip in tips)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      '•  $tip',
                      style: const TextStyle(fontSize: 16),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
