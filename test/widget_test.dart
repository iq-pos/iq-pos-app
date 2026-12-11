import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/main.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/login_screen.dart';
import 'package:flutter_frontend/screens/terminal_selection_screen.dart';
import 'package:flutter_frontend/services/print_gate.dart';
import 'package:flutter_frontend/services/receipt_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await TerminalService.instance.clearTerminal();
  });

  testWidgets('an unauthenticated launch lands on login with IQ logo and title',
      (WidgetTester tester) async {
    await tester.pumpWidget(const POSApp(initialRoute: '/login'));
    await tester.pump();

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.title, 'IQ Pos');
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);
  });

  testWidgets('a session without a terminal lands on the picker with IQ logo',
      (WidgetTester tester) async {
    await tester.pumpWidget(const POSApp(initialRoute: '/terminal'));
    await tester.pump();

    expect(find.byType(TerminalSelectionScreen), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Select Your Terminal'), findsOneWidget);
  });

  test('immersive sticky full-screen mode configures correctly', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    expect(
      () => SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      returnsNormally,
    );
  });

  group('PrintGate', () {
    const primary = TerminalModel(
      id: 1,
      businessId: '101',
      terminalName: 'Front Counter',
      terminalCode: 'POS-01',
      terminalType: 'Primary',
      status: 'Active',
    );

    const sub = TerminalModel(
      id: 2,
      businessId: '101',
      terminalName: 'Waiter Tablet A',
      terminalCode: 'MOB-01',
      terminalType: 'Sub',
      status: 'Active',
    );

    const inactive = TerminalModel(
      id: 3,
      businessId: '101',
      terminalName: 'Old Counter',
      terminalCode: 'POS-OLD',
      terminalType: 'Primary',
      status: 'Inactive',
    );

    test('printing is refused when no terminal has been chosen', () {
      expect(PrintGate.allowed, isFalse);
      expect(PrintGate.reason, contains('No terminal is selected'));
    });

    test('the Primary terminal may print', () async {
      await TerminalService.instance.selectTerminal(primary);
      expect(PrintGate.allowed, isTrue);
    });

    test('a Sub terminal may not print directly and explains reason', () async {
      await TerminalService.instance.selectTerminal(sub);
      expect(PrintGate.allowed, isFalse);
      expect(PrintGate.reason, contains('Sub terminal'));
    });

    test('an inactive terminal may not print', () async {
      await TerminalService.instance.selectTerminal(inactive);
      expect(PrintGate.allowed, isFalse);
      expect(PrintGate.reason, contains('Old Counter'));
    });

    test('signing out of a terminal takes printing rights with it', () async {
      await TerminalService.instance.selectTerminal(primary);
      expect(PrintGate.allowed, isTrue);

      await TerminalService.instance.clearTerminal();
      expect(PrintGate.allowed, isFalse);
    });
  });

  group('TerminalModel', () {
    test('classifies types and print rights for Primary and Sub terminals', () {
      final primary = TerminalModel.fromJson(const {
        'id': 1,
        'business_id': '101',
        'terminal_name': 'Front Counter',
        'terminal_code': 'POS-01',
        'terminal_type': 'Primary',
        'status': 'Active',
      });

      expect(primary.isPrimary, isTrue);
      expect(primary.isSub, isFalse);
      expect(primary.canPrint, isTrue);
      expect(primary.isActive, isTrue);

      final sub = TerminalModel.fromJson(const {
        'id': 2,
        'business_id': '101',
        'terminal_name': 'Waiter Station',
        'terminal_code': 'SUB-01',
        'terminal_type': 'Sub',
        'status': 'Active',
      });

      expect(sub.isPrimary, isFalse);
      expect(sub.isSub, isTrue);
      expect(sub.canPrint, isFalse);
      expect(sub.isActive, isTrue);

      final inactive = TerminalModel.fromJson(const {
        'id': 3,
        'business_id': '101',
        'terminal_name': 'Disabled Station',
        'terminal_code': 'SUB-02',
        'terminal_type': 'Sub',
        'status': 'Inactive',
      });

      expect(inactive.isActive, isFalse);
      expect(inactive.canPrint, isFalse);
    });

    test('survives a round trip through storage', () async {
      const original = TerminalModel(
        id: 5,
        businessId: '101',
        terminalName: 'Bar Station',
        terminalCode: 'POS-02',
        terminalType: 'Sub',
        status: 'Active',
      );

      await TerminalService.instance.selectTerminal(original);
      // A fresh read from storage, as a cold app start would do.
      final restored = await TerminalService.instance.loadStoredTerminal();

      expect(restored, isNotNull);
      expect(restored!.terminalName, 'Bar Station');
      expect(restored.canPrint, isFalse);
    });
  });

  group('UserModel', () {
    test('accepts a portal-created staff account with no company profile', () {
      // The Users page creates accounts with only a username, email and
      // password, so these columns come back null. Requiring them here used to
      // crash login for every staff member.
      final staff = UserModel.fromJson(const {
        'id': 12,
        'business_id': '101',
        'username': 'waiter_ravi',
        'email': 'ravi@spice.test',
        'company_name': null,
        'phone': null,
        'industry': null,
        'role': 'Staff',
        'status': 'Active',
      });

      expect(staff.username, 'waiter_ravi');
      expect(staff.companyName, '');
      expect(staff.phone, '');
      expect(staff.isAdmin, isFalse);
    });

    test('still reads a full owner account', () {
      final owner = UserModel.fromJson(const {
        'id': 1,
        'business_id': '101',
        'username': 'santhosh',
        'email': 'admin@spice.test',
        'company_name': 'Spice Garden',
        'phone': '9876500011',
        'industry': 'Restaurant',
        'role': 'Admin',
        'status': 'Active',
      });

      expect(owner.companyName, 'Spice Garden');
      expect(owner.isAdmin, isTrue);
    });
  });

  group('Printing Rules on Primary vs Sub Terminal', () {
    const primary = TerminalModel(
      id: 1,
      businessId: '101',
      terminalName: 'Front Counter',
      terminalCode: 'POS-01',
      terminalType: 'Primary',
      status: 'Active',
    );

    const sub = TerminalModel(
      id: 2,
      businessId: '101',
      terminalName: 'Waiter Tablet A',
      terminalCode: 'MOB-01',
      terminalType: 'Sub',
      status: 'Active',
    );

    test('ReceiptService.canPrintHere is true for Primary and false for Sub terminals', () async {
      await TerminalService.instance.selectTerminal(primary);
      expect(ReceiptService.canPrintHere, isTrue);

      await TerminalService.instance.selectTerminal(sub);
      expect(ReceiptService.canPrintHere, isFalse);

      await TerminalService.instance.clearTerminal();
      expect(ReceiptService.canPrintHere, isFalse);
    });
  });
}
