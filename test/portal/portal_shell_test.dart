import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/l10n/app_localizations.dart';
import 'package:krishi_karobar/portal/shared/portal_destination.dart';
import 'package:krishi_karobar/portal/shared/portal_shell.dart';

Future<void> pumpAt(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(host());
}

Widget host() => MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: PortalShell(
      title: 'Portal',
      destinations: [
        PortalDestination(
          id: 'one',
          icon: Icons.home,
          label: (l) => l.navDashboard,
          builder: (_) => const Text('page-one'),
        ),
        PortalDestination(
          id: 'two',
          icon: Icons.people,
          label: (l) => l.navCustomers,
        ),
        PortalDestination(
          id: 'hidden',
          icon: Icons.lock,
          label: (l) => l.navSecurity,
          builder: (_) => const Text('secret'),
          isAllowed: () => false,
        ),
      ],
    ),
  );

void main() {
  testWidgets('desktop shows a labelled sidebar and no drawer', (tester) async {
    await pumpAt(tester, const Size(1280, 800));

    expect(find.text('Dashboard'), findsWidgets);
    expect(find.text('Customers'), findsOneWidget);
    expect(find.byType(Drawer), findsNothing);
    expect(find.text('page-one'), findsOneWidget);
  });

  testWidgets('hidden destinations are never rendered', (tester) async {
    await pumpAt(tester, const Size(1280, 800));

    expect(find.text('Security'), findsNothing);
    expect(find.text('secret'), findsNothing);
  });

  testWidgets('mobile uses a drawer and opens planned sections honestly', (tester) async {
    await pumpAt(tester, const Size(400, 800));

    expect(find.byIcon(Icons.menu), findsOneWidget);
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Customers'));
    await tester.pumpAndSettle();

    expect(find.text('Planned'), findsOneWidget);
  });
}
