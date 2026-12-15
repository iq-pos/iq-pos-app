import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/table_qr_pdf_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Smart Ordering URL Business ID Integration Tests', () {
    test('Table Ordering URL includes dynamic business_id', () {
      final url = SettingsService.buildSmartOrderingUrl(
        baseUrl: 'https://iq-smart-ordering.vercel.app',
        tableId: 9,
        businessId: '988',
      );
      expect(url, equals('https://iq-smart-ordering.vercel.app/?tableId=9&business_id=988'));
    });

    test('Table Ordering URL without business_id produces clean url', () {
      final url = SettingsService.buildSmartOrderingUrl(
        baseUrl: 'https://iq-smart-ordering.vercel.app',
        tableId: 9,
        businessId: null,
      );
      expect(url, equals('https://iq-smart-ordering.vercel.app/?tableId=9'));
    });

    test('Takeaway URL includes dynamic business_id', () {
      final url = SettingsService.buildSmartOrderingUrl(
        baseUrl: 'https://iq-smart-ordering.vercel.app',
        mode: 'takeaway',
        businessId: '988',
      );
      expect(url, equals('https://iq-smart-ordering.vercel.app/?takeaway&business_id=988'));
    });

    test('Takeaway URL with custom baseUrl and trailing slash', () {
      final url = SettingsService.buildSmartOrderingUrl(
        baseUrl: 'http://192.168.1.50:5173///',
        mode: 'takeaway',
        businessId: '777',
      );
      expect(url, equals('http://192.168.1.50:5173/?takeaway&business_id=777'));
    });

    test('Signup URL includes dynamic business_id', () {
      final url = SettingsService.buildSmartOrderingUrl(
        baseUrl: 'https://iq-smart-ordering.vercel.app',
        mode: 'signup',
        businessId: '988',
      );
      expect(url, equals('https://iq-smart-ordering.vercel.app/?signup&business_id=988'));
    });

    test('Signup URL with empty business_id produces clean url without trailing param', () {
      final url = SettingsService.buildSmartOrderingUrl(
        baseUrl: 'https://iq-smart-ordering.vercel.app',
        mode: 'signup',
        businessId: '   ',
      );
      expect(url, equals('https://iq-smart-ordering.vercel.app/?signup'));
    });

    test('TableQrPdfService uses business_id in PDF generation', () async {
      final tables = [
        TableModel(
          id: 5,
          floorId: 1,
          tableName: 'Table 5',
          businessId: '988',
        ),
      ];

      final bytes = await TableQrPdfService.instance.buildPdf(
        tables: tables,
        baseUrl: 'https://iq-smart-ordering.vercel.app',
        businessId: '988',
      );

      expect(bytes, isNotEmpty);
      expect(bytes.length, greaterThan(100));
    });
  });
}
