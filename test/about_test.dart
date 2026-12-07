import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:commstat_go/about_screen.dart';

void main() {
  testWidgets('the about page shows the version it is given', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AboutScreen(version: Future.value('Version 9.9.9 (build 99)')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Version 9.9.9 (build 99)'), findsOneWidget);
    expect(find.text('CommStat Go'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Open source licenses'), 300);
    expect(find.text('Open source licenses'), findsOneWidget);
  });
}
