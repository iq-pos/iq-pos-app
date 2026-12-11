import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_frontend/screens/pdf_viewer_screen.dart';
import 'package:flutter_frontend/screens/reports_folder_screen.dart';
import 'package:flutter_frontend/services/report_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('reports_screen_test_');
    ReportStorageService.rootOverride = tempDir.path;
  });

  tearDown(() {
    ReportStorageService.rootOverride = null;
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('ReportsFolderScreen shows empty state and has NO manual refresh button', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: ReportsFolderScreen(),
      ),
    );
    await tester.pump();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();

    // Verify Title
    expect(find.text('IQPOS Reports'), findsOneWidget);

    // Verify Empty State message
    expect(find.text('No reports available'), findsOneWidget);

    // Verify that there is NO Refresh button (Icons.refresh or Icons.replay or text 'Refresh')
    expect(find.byIcon(Icons.refresh), findsNothing);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
    expect(find.byIcon(Icons.replay_rounded), findsNothing);
    expect(find.text('Refresh'), findsNothing);
  });

  testWidgets('PdfViewerScreen has a prominent Back to POS button in top-left', (tester) async {
    var backToPosCalled = false;

    // Create a dummy file for the test
    final dummyFile = File('${tempDir.path}/dummy.pdf')..writeAsStringSync('dummy pdf content');

    await tester.pumpWidget(
      MaterialApp(
        home: PdfViewerScreen(
          filePath: dummyFile.path,
          title: 'Dummy Report.pdf',
          onBackToPos: () {
            backToPosCalled = true;
          },
        ),
      ),
    );
    await tester.pump();

    // Verify Back to POS button is present
    expect(find.text('Back to POS'), findsOneWidget);

    // Tap Back to POS button
    await tester.tap(find.text('Back to POS'));
    await tester.pump();

    expect(backToPosCalled, isTrue);
  });
}
