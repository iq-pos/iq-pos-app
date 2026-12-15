import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/dashboard_screen.dart';
import 'package:flutter_frontend/services/account_service.dart';
import 'package:flutter_frontend/services/analytics_service.dart';
import 'package:flutter_frontend/services/auth_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/coupon_service.dart';
import 'package:flutter_frontend/services/customer_service.dart';
import 'package:flutter_frontend/services/dashboard_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/product_lookup_service.dart';
import 'package:flutter_frontend/services/report_email_service.dart';
import 'package:flutter_frontend/services/report_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/services/today_report_background_service.dart';
import 'package:flutter_frontend/services/upload_service.dart';
import 'package:flutter_frontend/utils/api_error_helper.dart';
import 'package:flutter_frontend/widgets/api_error_dialog.dart';
import 'package:flutter_frontend/widgets/api_error_toaster.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const expectedStandardMsg =
      'Something went wrong. Please try again.';
  const expectedOfflineMsg =
      'Something Went Wrong. Check your Internet Connectivity and try again.';

  final testUser = UserModel(
    id: 1,
    username: 'cashier',
    email: 'cashier@example.com',
    phone: '9999999999',
    companyName: 'Test Kitchen',
    industry: 'Restaurant',
    businessId: '988',
    role: 'admin',
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: testUser.toJsonString(),
    });
    ProductRepository.instance.cache = InMemoryProductCache();
    ProductLookupService.instance.clearCache();
    ProductLookupService.instance.resolveBusinessId = () async => '988';
    TodayReportBackgroundService.instance.reset(notify: false);
    ApiErrorToaster.resetForTest();
  });

  tearDown(() {
    TodayReportBackgroundService.instance.reset(notify: false);
    ApiErrorToaster.resetForTest();
    AccountService.instance.client = http.Client();
    AnalyticsService.instance.client = http.Client();
    AuthService.instance.client = http.Client();
    CashFloatService.instance.client = http.Client();
    CouponService.instance.client = http.Client();
    CustomerService.instance.client = http.Client();
    DashboardService.instance.client = http.Client();
    OrderService.instance.client = http.Client();
    PrinterService.instance.client = http.Client();
    ProductLookupService.instance.client = http.Client();
    ReportService.instance.client = http.Client();
    TerminalService.instance.client = http.Client();
    TodayReportBackgroundService.instance.client = http.Client();
    UploadService.instance.client = http.Client();
  });

  group('ApiErrorHelper standardization', () {
    test('normalizes connectivity exceptions to connectivity string and 5xx/HTML/technical messages to standard string', () {
      expect(ApiErrorHelper.standardErrorMessage, expectedStandardMsg);
      expect(ApiErrorHelper.internetUnavailableMessage, expectedOfflineMsg);

      final sock = ApiErrorHelper.fromException(
        const SocketException('Failed host lookup'),
      );
      expect(sock['success'], isFalse);
      expect(sock['offline'], isTrue);
      expect(sock['isStandardError'], isTrue);
      expect(sock['message'], expectedOfflineMsg);

      final timeout = ApiErrorHelper.fromException(
        TimeoutException('Request timed out'),
      );
      expect(timeout['offline'], isTrue);
      expect(timeout['message'], expectedOfflineMsg);

      final sql500 = ApiErrorHelper.fromHttpResponse(
        http.Response(
          jsonEncode({
            'success': false,
            'message': 'ER_BAD_FIELD_ERROR: Unknown column foo in field list',
          }),
          500,
        ),
      );
      expect(sql500['success'], isFalse);
      expect(sql500['isStandardError'], isTrue);
      expect(sql500['message'], expectedStandardMsg);

      final html502 = ApiErrorHelper.fromHttpResponse(
        http.Response('<html><body>502 Bad Gateway</body></html>', 502),
      );
      expect(html502['isStandardError'], isTrue);
      expect(html502['message'], expectedStandardMsg);
    });

    test('preserves intentional non-technical 4xx business validation messages', () {
      final res401 = ApiErrorHelper.fromHttpResponse(
        http.Response(
          jsonEncode({'success': false, 'message': 'Invalid email or password.'}),
          401,
        ),
      );
      expect(res401['success'], isFalse);
      expect(res401['isStandardError'], isFalse);
      expect(res401['message'], 'Invalid email or password.');

      final res400 = ApiErrorHelper.fromHttpResponse(
        http.Response(
          jsonEncode({'success': false, 'message': 'Please enter a valid phone number.'}),
          400,
        ),
      );
      expect(ApiErrorHelper.isStandardFailureResult(res400), isFalse);
      expect(res400['message'], 'Please enter a valid phone number.');
    });
  });

  group('Standardized service error handling (5xx / network / malformed JSON)', () {
    test('OrderService, CustomerService, CouponService, AuthService, AccountService normalize 5xx and network failures while preserving 4xx', () async {
      // 500 raw SQL failure
      final fail500Client = MockClient((_) async => http.Response(
            jsonEncode({'success': false, 'message': 'SequelizeConnectionRefusedError'}),
            500,
          ));
      OrderService.instance.client = fail500Client;
      CustomerService.instance.client = fail500Client;
      CouponService.instance.client = fail500Client;
      AuthService.instance.client = fail500Client;
      AccountService.instance.client = fail500Client;

      final ordRes = await OrderService.instance.getOrders();
      expect(ordRes['success'], isFalse);
      expect(ordRes['isStandardError'], isTrue);
      expect(ordRes['message'], expectedStandardMsg);

      final custRes = await CustomerService.instance.addCustomer(
        name: 'Asha',
        phone: '9876543210',
      );
      expect(custRes['success'], isFalse);
      expect(custRes['message'], expectedStandardMsg);

      final coupRes = await CouponService.instance.validateCoupon(
        couponCode: 'SAVE10',
        subtotal: 200,
        totalQuantity: 1,
        normalDiscountType: 'None',
        normalDiscountValue: 0,
        taxPercentage: 5,
      );
      expect(coupRes.ok, isFalse);
      expect(coupRes.message, expectedStandardMsg);

      final login500 = await AuthService.instance.login(
        emailOrUsername: 'user@example.com',
        password: 'secret',
      );
      expect(login500['success'], isFalse);
      expect(login500['message'], expectedStandardMsg);

      final pw500 = await AccountService.instance.changePassword(
        currentPassword: 'old',
        newPassword: 'newPassword1',
        confirmPassword: 'newPassword1',
      );
      expect(pw500['success'], isFalse);
      expect(pw500['message'], expectedStandardMsg);

      // Clean 4xx validation preservation
      AuthService.instance.client = MockClient((_) async => http.Response(
            jsonEncode({'success': false, 'message': 'Incorrect password.'}),
            401,
          ));
      final login401 = await AuthService.instance.login(
        emailOrUsername: 'user@example.com',
        password: 'wrong',
      );
      expect(login401['isStandardError'], isFalse);
      expect(login401['message'], 'Incorrect password.');

      CouponService.instance.client = MockClient((_) async => http.Response(
            jsonEncode({
              'success': false,
              'error_code': 'COUPON_EXPIRED',
              'message': 'This coupon expired yesterday.',
            }),
            400,
          ));
      final coup400 = await CouponService.instance.validateCoupon(
        couponCode: 'OLD10',
        subtotal: 200,
        totalQuantity: 1,
        normalDiscountType: 'None',
        normalDiscountValue: 0,
        taxPercentage: 5,
      );
      expect(coup400.ok, isFalse);
      expect(coup400.message, 'This coupon expired yesterday.');

      // Network / SocketException failure
      OrderService.instance.client = MockClient(
        (_) async => throw const SocketException('Connection reset by peer'),
      );
      final netRes = await OrderService.instance.processRefund(
        orderId: 1,
        refundType: 'Full',
        items: const [],
        refundReason: 'Test',
      );
      expect(netRes['success'], isFalse);
      expect(netRes['offline'], isTrue);
      expect(netRes['message'], expectedOfflineMsg);
    });

    test('AnalyticsService, DashboardService, ReportService, CashFloatService, TerminalService, ProductLookupService, UploadService, ReportEmailService, TodayReportBackgroundService, PrinterService return connectivity message on network failures', () async {
      final netClient = MockClient(
        (_) async => throw http.ClientException('XMLHttpRequest error'),
      );
      AnalyticsService.instance.client = netClient;
      DashboardService.instance.client = netClient;
      ReportService.instance.client = netClient;
      CashFloatService.instance.client = netClient;
      TerminalService.instance.client = netClient;
      ProductLookupService.instance.client = netClient;
      UploadService.instance.client = netClient;
      TodayReportBackgroundService.instance.client = netClient;
      PrinterService.instance.client = netClient;

      expect((await AnalyticsService.instance.getAnalytics())['message'], expectedOfflineMsg);
      expect((await ReportService.instance.fetchTodaysReport())['message'], expectedOfflineMsg);
      expect((await CashFloatService.instance.fetchShifts())['message'], expectedOfflineMsg);
      expect((await CashFloatService.instance.fetchDailyConsolidated())['message'], expectedOfflineMsg);
      expect((await TerminalService.instance.fetchTerminals())['message'], expectedOfflineMsg);
      expect((await ProductLookupService.instance.findByBarcode('SKU-404')).error, expectedOfflineMsg);
      expect((await PrinterService.instance.syncLanPrintersWithServer()).error, expectedOfflineMsg);

      // Valid minimal 8-byte PNG header for UploadService
      final uploadErr = await UploadService.instance.uploadBytes(
        const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
        'test.png',
      );
      expect(uploadErr.isSuccess, isFalse);
      expect(uploadErr.error, expectedOfflineMsg);

      await expectLater(
        () => DashboardService.instance.getSummary(),
        throwsA(
          isA<DashboardException>().having(
            (e) => e.message,
            'message',
            expectedOfflineMsg,
          ),
        ),
      );

      final tempPdf = File('${Directory.systemTemp.path}/iq_pos_err_test_${DateTime.now().microsecondsSinceEpoch}.pdf');
      await tempPdf.writeAsBytes(const [0x25, 0x50, 0x44, 0x46]);
      addTearDown(() async {
        if (await tempPdf.exists()) await tempPdf.delete();
      });
      final emailErr = await ReportEmailService.instance.sendReportPdf(
        pdfFile: tempPdf,
        recipientEmail: 'ops@example.com',
        httpClient: netClient,
      );
      expect(emailErr.success, isFalse);
      expect(emailErr.message, expectedOfflineMsg);

      final bgStarted = await TodayReportBackgroundService.instance.startGeneration(
        startDate: DateTime(2026, 11, 1),
        endDate: DateTime(2026, 11, 15),
      );
      expect(bgStarted, isFalse);
      expect(TodayReportBackgroundService.instance.errorMessage, expectedOfflineMsg);
    });
  });

  group('ApiErrorToaster left-side slider UI & deduplication', () {
    testWidgets('slides in from left edge with exact message, closes on button click, and avoids duplicate overlapping toasters', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  // Trigger multiple rapid concurrent connectivity errors
                  ApiErrorToaster.show(context, isOffline: true);
                  ApiErrorToaster.show(
                    context,
                    message: ApiErrorHelper.internetUnavailableMessage,
                    isOffline: true,
                  );
                  ApiErrorToaster.showIfStandardFailure(
                    context,
                    result: ApiErrorHelper.fromException(
                      const SocketException('Connection refused'),
                    ),
                  );
                },
                child: const Text('Trigger Burst'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Trigger Burst'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // Exactly one left-side slider toaster renders
      expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('api_error_toaster')),
          matching: find.text(expectedOfflineMsg),
        ),
        findsOneWidget,
      );

      // Verify SlideTransition animates along X from left edge
      final slideTransition = tester.widget<SlideTransition>(
        find
            .ancestor(
              of: find.byKey(const Key('api_error_toaster')),
              matching: find.byType(SlideTransition),
            )
            .first,
      );
      expect(slideTransition.position.value.dx, closeTo(0.0, 0.01));

      // Positioned anchored on the left side
      final positioned = tester.widget<Positioned>(
        find
            .ancestor(
              of: find.byKey(const Key('api_error_toaster')),
              matching: find.byType(Positioned),
            )
            .first,
      );
      expect(positioned.left, 16);

      // Close via X button
      await tester.tap(find.byKey(const Key('api_error_toaster_close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('api_error_toaster')), findsNothing);
    });

    testWidgets('showApiErrorPopupFromResult uses left-side toaster for 5xx/offline and keeps AlertDialog for clean 4xx validation', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  ElevatedButton(
                    onPressed: () => showApiErrorPopupFromResult(
                      context,
                      ApiErrorHelper.fromHttpResponse(
                        http.Response('{"success":false,"message":"ER_SQL"}', 500),
                      ),
                    ),
                    child: const Text('Show 500'),
                  ),
                  ElevatedButton(
                    onPressed: () => showApiErrorPopupFromResult(
                      context,
                      ApiErrorHelper.fromHttpResponse(
                        http.Response(
                          '{"success":false,"message":"Category name already exists."}',
                          409,
                        ),
                      ),
                    ),
                    child: const Text('Show 409'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      // 500 -> left-side slider toaster, no AlertDialog
      await tester.tap(find.text('Show 500'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('api_error_toaster')),
          matching: find.text(expectedStandardMsg),
        ),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsNothing);

      await tester.tap(find.byKey(const Key('api_error_toaster_close')));
      await tester.pumpAndSettle();

      // 409 -> AlertDialog preserves intentional validation message
      await tester.tap(find.text('Show 409'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('api_error_toaster')), findsNothing);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Category name already exists.'), findsOneWidget);
    });

    testWidgets('DashboardScreen concurrent 5-endpoint failure shows only 1 deduplicated left-side toaster', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      DashboardService.instance.client = MockClient(
        (_) async => http.Response('{"success":false,"message":"SQL error"}', 500),
      );

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DashboardScreen())));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('api_error_toaster')),
          matching: find.text(expectedStandardMsg),
        ),
        findsOneWidget,
      );
    });
  });
}
