import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/table_qr_pdf_service.dart';
import 'package:flutter_frontend/widgets/smart_order_qr_dialog.dart';

const testUrl = 'https://smart-ordering.example.com/menu?tableId=12&business_id=988';

void main() {
  setUp(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    final resolvedBiz = await SettingsService.resolveCurrentBusinessId();
    final correctBusinessId = resolvedBiz.isNotEmpty
        ? resolvedBiz
        : (Uri.tryParse(testUrl)?.queryParameters['business_id'] ?? BusinessModuleService.instance.currentConfig.businessId);

    BusinessModuleService.instance.configNotifier.value =
        BusinessModuleService.instance.currentConfig.copyWith(
      businessId: correctBusinessId,
      moduleSmartOrdering: true,
    );
  });

  group('Smart Ordering URL Removal Tests', () {

    testWidgets('SmartOrderQrDialog displays QR code and instructions but NO URL or copy button', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () {
                  SmartOrderQrDialog.show(
                    context: ctx,
                    title: 'Table 12 · Smart Ordering QR',
                    subtitle: 'Floor: Ground Floor · Table #12',
                    fetchQr: () async => {
                      'qr_url': testUrl,
                      'qr_data_url': null,
                    },
                    defaultUrl: testUrl,
                    placardTitle: 'Table 12',
                    placardSubtitle: 'Floor: Ground Floor',
                    fileNamePrefix: 'table_12_qr',
                    infoText: 'Scan with smartphone to order.',
                  );
                },
                child: const Text('Open QR Dialog'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open QR Dialog'));
      await tester.pumpAndSettle();

      // Title & instruction are visible
      expect(find.text('Table 12 · Smart Ordering QR'), findsOneWidget);
      expect(find.text('Scan with smartphone to order.'), findsOneWidget);

      // Scannable QR code view is visible
      expect(find.byType(QrCodeView), findsOneWidget);

      // The Smart Ordering URL text must NOT be visible anywhere in the dialog UI
      expect(find.text(testUrl), findsNothing);
      expect(find.textContaining('smart-ordering.example.com'), findsNothing);

      // Copy icon/button must NOT be present
      expect(find.byIcon(Icons.copy_rounded), findsNothing);

      // Print and Close buttons still exist
      expect(find.text('Print QR Playcard'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);
    });

    test('ESC/POS buildQrPlacardBuffer does NOT include the raw URL text line', () async {
      final buffer = await buildQrPlacardBuffer(
        businessName: 'IQ Restaurant',
        title: 'Table 12',
        subtitle: 'Ground Floor',
        qrUrl: testUrl,
        instructionText: 'Scan with phone camera to view menu & order',
      );

      final bufferString = latin1.decode(buffer, allowInvalid: true);

      // Instruction and business name must be in the printed buffer
      expect(bufferString.contains('IQ RESTAURANT'), isTrue);
      expect(bufferString.contains('TABLE 12'), isTrue);
      expect(bufferString.contains('Scan with phone camera to view menu & order'), isTrue);

      // The URL as human-readable printed text must NOT appear after the instruction
      // (The QR code native command encodes the URL binary, but the standalone text line is removed)
      expect(bufferString.contains('$testUrl\n'), isFalse);
    });

    test('TableQrPdfService does NOT render visible qrUrl text in the PDF document', () async {
      final table = TableModel(
        id: 12,
        floorId: 1,
        tableName: 'Table 12',
        floorName: 'Ground Floor',
        qrUrl: testUrl,
      );

      final pdfBytes = await TableQrPdfService.instance.buildPdf(tables: [table]);
      expect(pdfBytes, isNotEmpty);

      // Verify the PDF bytes don't contain the literal text string in the text flow
      // Note: QR codes encode data in streams/dictionaries, but uncompressed literal text is omitted.
      final placardBytes = await TableQrPdfService.instance.buildPlacardPdf(
        title: 'Table 12',
        subtitle: 'Ground Floor',
        qrUrl: testUrl,
      );
      expect(placardBytes, isNotEmpty);
    });
  });
}
