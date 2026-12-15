import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/features/authentication/controllers/admin_login_guard.dart';
import 'package:krishi_karobar/features/authentication/screens/login/widgets/login_type_selector.dart';

Widget _host({
  required LoginType value,
  required ValueChanged<LoginType> onChanged,
  bool enabled = true,
  // Widget tests use a very wide test font, so give the host room.
  double width = 600,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: width,
          child: ULoginTypeSelector(
            value: value,
            onChanged: onChanged,
            enabled: enabled,
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('shows exactly the two options', (tester) async {
    await tester.pumpWidget(_host(value: LoginType.user, onChanged: (_) {}));

    expect(find.text('User Login'), findsOneWidget);
    expect(find.text('Admin Login'), findsOneWidget);
    expect(find.byType(SegmentedButton<LoginType>), findsOneWidget);

    final button = tester.widget<SegmentedButton<LoginType>>(
      find.byType(SegmentedButton<LoginType>),
    );

    expect(button.segments.map((s) => s.value), LoginType.values);
  });

  testWidgets('marks the selected option', (tester) async {
    await tester.pumpWidget(_host(value: LoginType.admin, onChanged: (_) {}));

    final button = tester.widget<SegmentedButton<LoginType>>(
      find.byType(SegmentedButton<LoginType>),
    );

    expect(button.selected, {LoginType.admin});
  });

  testWidgets('tapping Admin Login reports admin', (tester) async {
    LoginType? picked;

    await tester.pumpWidget(
      _host(value: LoginType.user, onChanged: (type) => picked = type),
    );

    await tester.tap(find.text('Admin Login'));
    await tester.pump();

    expect(picked, LoginType.admin);
  });

  testWidgets('tapping User Login reports user', (tester) async {
    LoginType? picked;

    await tester.pumpWidget(
      _host(value: LoginType.admin, onChanged: (type) => picked = type),
    );

    await tester.tap(find.text('User Login'));
    await tester.pump();

    expect(picked, LoginType.user);
  });

  testWidgets('ignores taps while disabled', (tester) async {
    var calls = 0;

    await tester.pumpWidget(
      _host(
        value: LoginType.user,
        enabled: false,
        onChanged: (_) => calls++,
      ),
    );

    await tester.tap(find.text('Admin Login'));
    await tester.pump();

    expect(calls, 0);
  });
}
