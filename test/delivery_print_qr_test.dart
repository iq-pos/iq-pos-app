import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/widgets/smart_order_qr_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    BusinessModuleService.instance.resetToDefault();
  });

  tearDown(() {
    BusinessModuleService.instance.resetToDefault();
  });

  test('rasterizeQrToEscPos produces valid centered GS v 0 1-bit bitmap for 58mm and 80mm', () {
    const url = 'https://smart-ordering.iqpos.in/?delivery=&business_id=686&location_id=1';

    for (final paper in [PaperSize.mm58, PaperSize.mm80]) {
      final bytes = rasterizeQrToEscPos(url, paperSize: paper);
      expect(bytes.length, greaterThan(100));
      // GS v 0 0 header
      expect(bytes.sublist(0, 4), equals([0x1d, 0x76, 0x30, 0x00]));
      final widthBytes = bytes[4] + (bytes[5] << 8);
      final height = bytes[6] + (bytes[7] << 8);
      final maxDots = paper == PaperSize.mm58 ? 352 : 384;
      expect(widthBytes * 8, lessThanOrEqualTo(maxDots + 8));
      expect(height, greaterThan(120));
      // Exact payload size: 8-byte header + bitmap + trailing newline
      expect(bytes.length, equals(8 + widthBytes * height + 1));
      // First row is inside the white quiet zone (all zero bytes)
      expect(bytes.sublist(8, 8 + widthBytes).every((b) => b == 0), isTrue);
      // Center of bitmap must contain dark QR modules
      final midOffset = 8 + (height ~/ 2) * widthBytes;
      expect(bytes.sublist(midOffset, midOffset + widthBytes).any((b) => b != 0), isTrue);
    }
  });

  test('buildQrPlacardBuffer emits GS v 0 rasterized QR when qrImageBytes is null', () async {
    const url = 'https://smart-ordering.iqpos.in/?delivery=&business_id=686&location_id=1';
    final buffer = await buildQrPlacardBuffer(
      businessName: 'Demo Cafe',
      title: 'FOOD DELIVERY',
      subtitle: 'Scan with your phone camera to order delivery',
      qrUrl: url,
      paperSize: PaperSize.mm80,
      placardType: 'SMART ORDERING DELIVERY PLACARD',
    );
    final text = latin1.decode(buffer, allowInvalid: true);
    expect(text, contains('DEMO CAFE'));
    expect(text, contains('FOOD DELIVERY'));
    // Must contain GS v 0 0 raster image command
    final hasRaster = _containsSequence(buffer, const [0x1d, 0x76, 0x30, 0x00]);
    expect(hasRaster, isTrue);
  });

  test('buildQrPlacardBuffer falls back to rasterized QR when qrImageBytes cannot decode', () async {
    const url = 'https://smart-ordering.iqpos.in/?delivery=&business_id=686&location_id=1';
    final buffer = await buildQrPlacardBuffer(
      businessName: 'Demo Cafe',
      title: 'FOOD DELIVERY',
      subtitle: 'Scan to order',
      qrUrl: url,
      qrImageBytes: Uint8List.fromList([1, 2, 3, 4]), // invalid PNG bytes
      paperSize: PaperSize.mm80,
    );
    final hasRaster = _containsSequence(buffer, const [0x1d, 0x76, 0x30, 0x00]);
    expect(hasRaster, isTrue);
  });

  testWidgets('SmartOrderQrDialog shows Print QR Playcard when requireSmartOrderingModule is false', (tester) async {
    BusinessModuleService.instance.setMockConfig(
      const BusinessModuleConfig(businessId: '686', moduleSmartOrdering: false),
    );
    const deliveryUrl = 'https://smart-ordering.iqpos.in/?delivery=&business_id=686&location_id=2';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SmartOrderQrDialog(
            title: 'Food Delivery · Smart Ordering QR',
            subtitle: 'Scan to open the Food Delivery ordering website',
            fetchQr: () async => {
              'success': true,
              'qr_url': 'https://old.example/wrong',
              'qr_data_url': 'data:image/png;base64,AAAA',
            },
            defaultUrl: deliveryUrl,
            forcedUrl: deliveryUrl,
            placardTitle: 'FOOD DELIVERY',
            placardSubtitle: 'Scan with your phone camera to order delivery',
            fileNamePrefix: 'food-delivery-qr',
            requireSmartOrderingModule: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(QrCodeView), findsOneWidget);
    final qr = tester.widget<QrCodeView>(find.byType(QrCodeView));
    expect(qr.data, equals(deliveryUrl));
    expect(find.text('Print QR Playcard'), findsOneWidget);
  });
}

bool _containsSequence(Uint8List haystack, List<int> needle) {
  for (var i = 0; i <= haystack.length - needle.length; i++) {
    var ok = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return true;
  }
  return false;
}
