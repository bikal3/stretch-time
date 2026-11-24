import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stretch_time/app_state.dart';
import 'package:stretch_time/sheets.dart';
import 'package:stretch_time/workout.dart';

Future<AppState> fresh() async {
  SharedPreferences.setMockInitialValues({});
  return AppState(await SharedPreferences.getInstance());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a backup restores everything; a bad one changes nothing', () async {
    final a = await fresh();
    a.load(presets.first);
    a.saveAs('Mine');
    a.logRun(300);
    a.updateSettings(a.settings.copyWith(themeMode: 'dark', readySecs: 10));
    final text = a.backup();

    final b = await fresh();
    b.restore(text);
    expect(b.backup(), text);
    expect(b.saved.single.name, 'Mine');
    expect(b.settings.themeMode, 'dark');

    for (final bad in [
      'nope',
      '{}',
      text.replaceFirst('"dark"', '"neon"'),
      text.replaceFirst('"rounds":1', '"rounds":100000'),
    ]) {
      expect(() => b.restore(bad), throwsA(anything), reason: bad);
      expect(b.backup(), text, reason: bad);
    }
  });

  testWidgets('typing part of a name suggests the built-in stretch', (
    tester,
  ) async {
    final app = await fresh();
    app.load(presets.last); // unnamed exercises
    await tester.pumpWidget(MaterialApp(home: ExercisesScreen(app)));
    await tester.enterText(find.byType(TextField).first, 'hams');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hamstring stretch'));
    await tester.pumpAndSettle();
    expect(app.current.exercises.first, 'Hamstring stretch');
  });
}
