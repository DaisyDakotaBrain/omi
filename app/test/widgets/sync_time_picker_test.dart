import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/tomi_settings_screen.dart';

void main() {
  testWidgets('sync time picker in input mode survives a soft-keyboard squeeze', (tester) async {
    // Live bug (2026-07-22 pendant verify): switching the picker to keyboard
    // input mode red-screened with "BoxConstraints has non-normalized height
    // constraints" — the keyboard's viewInsets shrank the dialog below the
    // Material time picker's fixed 216px minimum height.
    tester.view.viewInsets = const FakeViewPadding(bottom: 1500);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showSyncTimePicker(
                context,
                const TimeOfDay(hour: 22, minute: 0),
                entryMode: TimePickerEntryMode.input,
              ),
              child: const Text('pick'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('pick'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(TimePickerDialog), findsOneWidget);
  });
}
