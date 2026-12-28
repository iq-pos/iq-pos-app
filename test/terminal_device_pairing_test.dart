import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/models/location_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/services/device_identity_service.dart';
import 'package:flutter_frontend/services/location_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/widgets/terminal_pairing_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-jwt-token',
      AppConstants.prefUser: jsonEncode({
        'id': 1,
        'business_id': '686',
        'username': 'admin',
        'role': 'Admin',
      }),
    });
    DeviceIdentityService.instance.resetCacheForTests();
    DeviceIdentityService.instance.overrideIdentity = const DeviceIdentity(
      deviceId: 'win-counter-01',
      deviceName: 'Counter PC 1',
    );
    await LocationService.instance.clearLocation(clearPersistent: true);
    await TerminalService.instance.clearTerminal(clearPersistent: true);
  });

  tearDown(() {
    DeviceIdentityService.instance.resetCacheForTests();
    TerminalService.instance.client = http.Client();
  });

  TerminalModel makeTerminal({
    int id = 10,
    int locationId = 2,
    String pairingStatus = 'Unpaired',
    String approvalStatus = 'Approved',
    String? deviceId,
    String? deviceName,
  }) {
    return TerminalModel(
      id: id,
      businessId: '686',
      locationId: locationId,
      locationName: 'Main Branch',
      locationCode: 'MAIN',
      terminalName: 'POS Till $id',
      terminalCode: 'POS-$id',
      terminalType: TerminalModel.typePrimary,
      status: 'Active',
      pairingStatus: pairingStatus,
      approvalStatus: approvalStatus,
      deviceId: deviceId,
      deviceName: deviceName,
    );
  }

  test('TerminalModel preserves pairing and approval fields across JSON', () {
    final original = makeTerminal(
      pairingStatus: 'Paired',
      approvalStatus: 'Pending',
      deviceId: 'android-abc123',
      deviceName: 'Samsung Tab A9',
    ).copyWith(
      pairedAt: '2026-12-23T10:00:00Z',
      approvedBy: 7,
      approvedByName: 'root_admin',
    );

    final restored = TerminalModel.fromJsonString(original.toJsonString());
    expect(restored.isPaired, isTrue);
    expect(restored.isApproved, isFalse);
    expect(restored.isPendingApproval, isTrue);
    expect(restored.isRejectedApproval, isFalse);
    expect(restored.deviceId, 'android-abc123');
    expect(restored.deviceName, 'Samsung Tab A9');
    expect(restored.approvedBy, 7);
    expect(restored.approvedByName, 'root_admin');
  });

  test('DeviceIdentityService returns stable generated identity when unmocked', () async {
    DeviceIdentityService.instance.resetCacheForTests();
    final first = await DeviceIdentityService.instance.getDeviceIdentity();
    DeviceIdentityService.instance.resetCacheForTests();
    final second = await DeviceIdentityService.instance.getDeviceIdentity();

    expect(first.deviceId, isNotEmpty);
    expect(first.deviceName, isNotEmpty);
    expect(second.deviceId, equals(first.deviceId));
  });

  test('checkDevice handles match, conflict, pending, and rejected responses', () async {
    final t = makeTerminal();

    TerminalService.instance.client = MockClient((req) async {
      expect(req.url.path, '/api/terminals/check-device');
      final payload = jsonDecode(req.body) as Map<String, dynamic>;
      expect(payload['device_id'], 'win-counter-01');
      expect(payload['device_name'], 'Counter PC 1');
      return http.Response(
        jsonEncode({
          'success': true,
          'allowed': true,
          'code': 'APPROVED_PAIRED',
          'paired_now': true,
          'terminal': t
              .copyWith(
                pairingStatus: 'Paired',
                deviceId: 'win-counter-01',
                deviceName: 'Counter PC 1',
              )
              .toJson(),
        }),
        200,
      );
    });
    final ok = await TerminalService.instance.checkDevice(terminal: t, locationId: 2);
    expect(ok.isAllowed, isTrue);
    expect(ok.pairedNow, isTrue);
    expect(ok.terminal?.isPaired, isTrue);

    TerminalService.instance.client = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'success': false,
          'allowed': false,
          'code': 'DEVICE_CONFLICT',
          'message': 'This terminal is already paired with another device.',
          'existing_device_id': 'android-other',
          'existing_device_name': 'Sunmi V2 Pro',
        }),
        409,
      );
    });
    final conflict = await TerminalService.instance.checkDevice(terminal: t, locationId: 2);
    expect(conflict.outcome, DeviceCheckOutcome.deviceConflict);
    expect(conflict.existingDeviceName, 'Sunmi V2 Pro');

    TerminalService.instance.client = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'success': false,
          'allowed': false,
          'code': 'APPROVAL_PENDING',
          'message': 'Pending Super Admin approval.',
          'terminal': t.copyWith(approvalStatus: 'Pending').toJson(),
        }),
        403,
      );
    });
    final pending = await TerminalService.instance.checkDevice(terminal: t, locationId: 2);
    expect(pending.outcome, DeviceCheckOutcome.approvalPending);

    // Ensure pending approval was persisted in local cache so Offline Mode blocks it too.
    final cached = await TerminalService.instance.getCachedTerminals(
      businessId: '686',
      locationId: 2,
    );
    expect(cached.single.isPendingApproval, isTrue);

    TerminalService.instance.client = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'success': false,
          'allowed': false,
          'code': 'APPROVAL_REJECTED',
          'message': 'Rejected by Super Admin.',
          'terminal': t.copyWith(approvalStatus: 'Rejected').toJson(),
        }),
        403,
      );
    });
    final rejected = await TerminalService.instance.checkDevice(terminal: t, locationId: 2);
    expect(rejected.outcome, DeviceCheckOutcome.approvalRejected);
  });

  test('pairDevice updates pairing and clearSelectedTerminalPreserveLocation keeps location', () async {
    const loc = LocationModel(
      id: 2,
      businessId: '686',
      name: 'Main Branch',
      locationCode: 'MAIN',
    );
    final t = makeTerminal(
      pairingStatus: 'Paired',
      deviceId: 'android-old',
      deviceName: 'Old Tablet',
    );
    await TerminalService.instance.selectTerminal(t, location: loc);

    await TerminalService.instance.clearSelectedTerminalPreserveLocation();
    expect(TerminalService.instance.current, isNull);
    expect(await TerminalService.instance.getSavedTerminal(businessId: '686'), isNull);
    expect(LocationService.instance.currentLocationId, 2);

    TerminalService.instance.client = MockClient((req) async {
      expect(req.url.path, '/api/terminals/pair-device');
      return http.Response(
        jsonEncode({
          'success': true,
          'allowed': true,
          'code': 'PAIRED',
          'terminal': t
              .copyWith(deviceId: 'win-counter-01', deviceName: 'Counter PC 1')
              .toJson(),
        }),
        200,
      );
    });

    final paired = await TerminalService.instance.pairDevice(terminal: t, locationId: 2);
    expect(paired.isAllowed, isTrue);
    expect(paired.terminal?.deviceName, 'Counter PC 1');
  });

  testWidgets('TerminalPairingDialog shows existing device and supports both actions', (tester) async {
    bool? choice;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                choice = await TerminalPairingDialog.show(
                  context,
                  terminalName: 'Front Counter',
                  existingDeviceName: 'Sunmi T2 Mini',
                  currentDeviceName: 'Counter PC 1',
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Terminal Already Paired'), findsOneWidget);
    expect(find.text('Sunmi T2 Mini'), findsOneWidget);
    expect(find.text('Counter PC 1'), findsOneWidget);

    await tester.tap(find.byKey(const Key('choose_another_terminal_btn')));
    await tester.pumpAndSettle();
    expect(choice, isFalse);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pair_this_device_btn')));
    await tester.pumpAndSettle();
    expect(choice, isTrue);
  });

  testWidgets('TerminalApprovalBlockedDialog displays Pending and Rejected messages', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                ElevatedButton(
                  onPressed: () => TerminalApprovalBlockedDialog.show(
                    context,
                    terminalName: 'Till 3',
                    isRejected: false,
                  ),
                  child: const Text('ShowPending'),
                ),
                ElevatedButton(
                  onPressed: () => TerminalApprovalBlockedDialog.show(
                    context,
                    terminalName: 'Till 4',
                    isRejected: true,
                  ),
                  child: const Text('ShowRejected'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('ShowPending'));
    await tester.pumpAndSettle();
    expect(find.text('Terminal Pending Approval'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('ShowRejected'));
    await tester.pumpAndSettle();
    expect(find.text('Terminal Rejected'), findsOneWidget);
  });
}
