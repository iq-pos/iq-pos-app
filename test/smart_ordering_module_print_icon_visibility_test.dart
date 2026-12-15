import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/widgets/add_customer_dialog.dart';
import 'package:flutter_frontend/widgets/customer_details_dialog.dart';
import 'package:flutter_frontend/widgets/smart_order_qr_dialog.dart';

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  void setSmartOrderingModule(bool enabled, {String? businessId}) {
    final current = BusinessModuleService.instance.currentConfig;
    final effectiveBiz = (businessId != null && businessId.isNotEmpty)
        ? businessId
        : current.businessId;
    BusinessModuleService.instance.configNotifier.value = current.copyWith(
      businessId: effectiveBiz,
      moduleDineIn: true,
      moduleQuickSale: true,
      moduleSmartOrdering: enabled,
    );
  }

  group('Hide Print Icon Based on Smart Ordering Module Availability Tests', () {
    testWidgets('When Smart Ordering is DISABLED, AddCustomerDialog hides Print QR icon', (tester) async {
      setSmartOrderingModule(false);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AddCustomerDialog(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Close button exists
      expect(find.byIcon(Icons.close_rounded), findsOneWidget);

      // Print QR icon should NOT be visible
      expect(find.byTooltip('Print Customer Signup QR Code'), findsNothing);
    });

    testWidgets('When Smart Ordering is ENABLED, AddCustomerDialog shows Print QR icon', (tester) async {
      setSmartOrderingModule(true);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AddCustomerDialog(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Print QR icon SHOULD be visible
      expect(find.byTooltip('Print Customer Signup QR Code'), findsOneWidget);
    });

    testWidgets('When Smart Ordering is DISABLED, CustomerDetailsDialog hides Print QR icon', (tester) async {
      setSmartOrderingModule(false);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CustomerDetailsDialog(
              customerId: 1,
              customerName: 'John Doe',
              customerPhone: '1234567890',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Customer Signup QR Code'), findsNothing);
    });

    testWidgets('When Smart Ordering is ENABLED, CustomerDetailsDialog shows Print QR icon', (tester) async {
      setSmartOrderingModule(true);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CustomerDetailsDialog(
              customerId: 1,
              customerName: 'John Doe',
              customerPhone: '1234567890',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Customer Signup QR Code'), findsOneWidget);
    });

    testWidgets('When Smart Ordering is DISABLED, SmartOrderQrDialog hides Print QR Playcard button', (tester) async {
      setSmartOrderingModule(false);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SmartOrderQrDialog(
              title: 'Table 1 · QR',
              subtitle: 'Ground Floor',
              fetchQr: () async => {'qr_url': 'https://iq-smart-ordering.vercel.app'},
              defaultUrl: 'https://iq-smart-ordering.vercel.app',
              placardTitle: 'Table 1',
              placardSubtitle: 'Ground Floor',
              fileNamePrefix: 'table_1',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Popup is visible and functional
      expect(find.text('Table 1 · QR'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);

      // Print button is HIDDEN
      expect(find.text('Print QR Playcard'), findsNothing);
      expect(find.byIcon(Icons.print_rounded), findsNothing);
    });

    testWidgets('When Smart Ordering is ENABLED, SmartOrderQrDialog displays Print QR Playcard button', (tester) async {
      setSmartOrderingModule(true);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SmartOrderQrDialog(
              title: 'Table 1 · QR',
              subtitle: 'Ground Floor',
              fetchQr: () async => {'qr_url': 'https://iq-smart-ordering.vercel.app'},
              defaultUrl: 'https://iq-smart-ordering.vercel.app',
              placardTitle: 'Table 1',
              placardSubtitle: 'Ground Floor',
              fileNamePrefix: 'table_1',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Print button is VISIBLE
      expect(find.text('Print QR Playcard'), findsOneWidget);
      expect(find.byIcon(Icons.print_rounded), findsOneWidget);
    });
  });
}
