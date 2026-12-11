import 'package:flutter/material.dart';
import 'package:flutter_frontend/services/report_generation_service.dart';
import 'package:flutter_frontend/widgets/report_top_notification.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ReportGenerationService State Tests', () {
    test('initial state is idle and not busy', () {
      final service = ReportGenerationService.instance;
      service.cancel();

      expect(service.status, 'IDLE');
      expect(service.progress, 0);
      expect(service.isBusy, isFalse);
      expect(service.displayProgressText, 'Generate Report');
      expect(service.activeJobId, isNull);
    });

    test('cancel resets state to idle', () {
      final service = ReportGenerationService.instance;
      service.cancel();

      expect(service.isBusy, isFalse);
      expect(service.displayProgressText, 'Generate Report');
    });
  });

  group('ReportTopNotification Banner Widget Tests', () {
    testWidgets('displays View Report and Open Folder action buttons', (tester) async {
      var viewReportClicked = false;
      var openFolderClicked = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return ElevatedButton(
                  onPressed: () {
                    ReportTopNotification.show(
                      context: context,
                      fileName: 'Analytics Report - September 7 - 2026-09-13 19-15-30.pdf',
                      filePath: '/dummy/path/Analytics Report.pdf',
                      onViewReport: () {
                        viewReportClicked = true;
                      },
                      onOpenFolder: () {
                        openFolderClicked = true;
                      },
                    );
                  },
                  child: const Text('Trigger Notification'),
                );
              },
            ),
          ),
        ),
      );

      // Tap button to show overlay
      await tester.tap(find.text('Trigger Notification'));
      await tester.pumpAndSettle();

      // Verify Banner Title and Location
      expect(find.text('Report Generated & Saved Successfully'), findsOneWidget);
      expect(find.text('Analytics Report/'), findsOneWidget);

      // Verify Filename text
      expect(
        find.text('Analytics Report - September 7 - 2026-09-13 19-15-30.pdf'),
        findsOneWidget,
      );

      // Verify Action Buttons
      expect(find.text('View Report'), findsOneWidget);
      expect(find.text('Open Folder'), findsOneWidget);

      // Tap View Report
      await tester.tap(find.text('View Report'));
      await tester.pump();
      expect(viewReportClicked, isTrue);

      // Tap Open Folder (re-trigger notification first)
      await tester.tap(find.text('Trigger Notification'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Folder'));
      await tester.pump();
      expect(openFolderClicked, isTrue);

      // Clean up notification
      ReportTopNotification.dismiss();
      await tester.pumpAndSettle();
    });
  });
}
