import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../data/business_details_sqlite.dart';
import '../data/user_sqlite.dart';
import '../models/business_module_config.dart';
import '../models/location_model.dart';
import '../models/terminal_model.dart';
import '../models/user_model.dart';
import '../services/app_mode_controller.dart';
import '../services/auth_service.dart';
import '../services/business_module_service.dart';
import '../services/cash_float_service.dart';
import '../services/device_identity_service.dart';
import '../services/location_service.dart';
import '../services/session.dart';
import '../services/settings_service.dart';
import '../services/terminal_service.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/app_dropdown.dart';
import '../widgets/cash_float/open_shift_dialog.dart';
import '../widgets/cash_float/register_closed_dialog.dart';
import '../widgets/license_expired_dialog.dart';
import '../widgets/offline_mode_dialog.dart';
import '../widgets/terminal_pairing_dialog.dart';

/// Sits between sign-in and the POS: the cashier says which station this
/// device is before any order can be rung up.
///
/// The choice is not cosmetic. Picking the Primary terminal enables live order
/// auto-printing for orders coming from external devices (pos_subterminal_app and
/// Smart Ordering); picking a Sub terminal allows direct printing of local orders
/// while preventing external auto-printing duplicates. That is why there is no "skip"
/// — an unidentified device would be able to place orders that no report could
/// attribute.
class TerminalSelectionScreen extends StatefulWidget {
  const TerminalSelectionScreen({super.key});

  @override
  State<TerminalSelectionScreen> createState() =>
      _TerminalSelectionScreenState();
}

class _TerminalSelectionScreenState extends State<TerminalSelectionScreen> {
  List<LocationModel> _locations = [];
  LocationModel? _selectedLocation;
  bool _locationsSupported = false;
  bool _noAuthorizedLocations = false;

  List<TerminalModel> _terminals = [];
  UserModel? _user;
  bool _isLoading = true;
  bool _isLoadingTerminals = false;
  bool _isSelecting = false;
  String? _error;
  String? _offlineFallbackNotice;
  String? _startupNotice;
  int? _pendingId;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _startupNotice = TerminalService.instance.consumeStartupNotice();
    final launchConflict = TerminalService.instance.consumePendingPairingConflict();
    _load();
    if (launchConflict != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _handleLaunchPairingConflict(launchConflict);
      });
    }
  }

  Future<void> _handleLaunchPairingConflict(
    PendingPairingConflict conflict,
  ) async {
    final identity = await DeviceIdentityService.instance.getDeviceIdentity();
    if (!mounted) return;
    final shouldPair = await TerminalPairingDialog.show(
      context,
      terminalName: conflict.terminal.terminalName,
      existingDeviceName: conflict.existingDeviceName,
      currentDeviceName: identity.deviceName,
    );
    if (!mounted) return;
    if (!shouldPair) {
      await TerminalService.instance.clearSelectedTerminalPreserveLocation();
      return;
    }
    setState(() {
      _isSelecting = true;
      _pendingId = conflict.terminal.id;
    });
    final pairRes = await TerminalService.instance.pairDevice(
      terminal: conflict.terminal,
      locationId: conflict.location?.id ?? _selectedLocation?.id,
    );
    if (!mounted) return;
    if (!pairRes.isAllowed) {
      setState(() {
        _isSelecting = false;
        _pendingId = null;
      });
      if (pairRes.outcome == DeviceCheckOutcome.approvalPending ||
          pairRes.outcome == DeviceCheckOutcome.approvalRejected) {
        await TerminalApprovalBlockedDialog.show(
          context,
          terminalName: conflict.terminal.terminalName,
          isRejected: pairRes.outcome == DeviceCheckOutcome.approvalRejected,
          message: pairRes.message,
        );
      } else {
        ApiErrorToaster.show(context, message: pairRes.message);
      }
      return;
    }
    await _select(pairRes.terminal ?? conflict.terminal, skipDeviceCheck: true);
  }

  Future<({
    List<LocationModel> locations,
    LocationModel? initialLocation,
    List<TerminalModel> cachedTerminals,
  })> _loadCachedLocationsAndTerminals(UserModel? user) async {
    final bizId = user?.businessId;
    final storedLoc = await LocationService.instance.loadStoredLocation() ??
        await LocationService.instance.loadSavedLocation(businessId: bizId);
    final cachedTerm = await TerminalService.instance.getSavedTerminal(
      businessId: bizId,
    );
    final allCached = await TerminalService.instance.getCachedTerminals(
      businessId: bizId,
    );

    final locById = <int, LocationModel>{};
    for (final loc in user?.allowedLocations ?? const <LocationModel>[]) {
      if (loc.isActive && loc.id > 0) locById[loc.id] = loc;
    }
    if (storedLoc != null && storedLoc.id > 0) {
      locById.putIfAbsent(storedLoc.id, () => storedLoc);
    }
    for (final t in [?cachedTerm, ...allCached]) {
      final tLocId = t.locationId;
      if (tLocId != null && tLocId > 0) {
        locById.putIfAbsent(
          tLocId,
          () => LocationModel(
            id: tLocId,
            businessId: t.businessId,
            name: t.locationName ?? 'Location #$tLocId',
            locationCode: t.locationCode ?? '',
          ),
        );
      }
    }

    final locs = locById.values.toList();
    final preferredLocId = cachedTerm?.locationId ?? storedLoc?.id;
    final initialLoc = LocationService.instance.pickInitialLocation(
          locs,
          preferredLocationId: preferredLocId,
        ) ??
        storedLoc;

    return (
      locations: locs,
      initialLocation: initialLoc,
      cachedTerminals: allCached,
    );
  }

  Future<void> _load() async {
    final gen = ++_loadGeneration;
    setState(() {
      _isLoading = true;
      _isLoadingTerminals = false;
      _noAuthorizedLocations = false;
      _error = null;
      _offlineFallbackNotice = null;
    });

    final user = await AuthService.instance.getStoredUser();
    final savedTerm = await TerminalService.instance.getSavedTerminal(
      businessId: user?.businessId,
    );

    // Strict Offline Mode isolation: never call locations API when Offline Mode is active.
    final locResult = await LocationService.instance.fetchActiveLocations(
      businessId: user?.businessId,
      bypassOfflineGuard: !AppModeController.instance.isOfflineMode,
    );

    if (!mounted || gen != _loadGeneration) return;

    if (locResult.unauthorized) {
      final cached = await _loadCachedLocationsAndTerminals(user);
      if (!mounted || gen != _loadGeneration) return;
      if (AppModeController.instance.isOfflineMode &&
          cached.cachedTerminals.isNotEmpty) {
        var terms = cached.cachedTerminals.where((t) {
          if (cached.initialLocation == null ||
              cached.initialLocation!.id <= 0) {
            return true;
          }
          return t.locationId == null ||
              t.locationId == cached.initialLocation!.id;
        }).toList();
        if (terms.isEmpty) terms = cached.cachedTerminals;
        setState(() {
          _user = user;
          _locationsSupported = cached.locations.isNotEmpty;
          _locations = cached.locations;
          _selectedLocation = cached.initialLocation;
          _isLoading = false;
          _isLoadingTerminals = false;
          _terminals = terms;
          _error = null;
          _offlineFallbackNotice =
              'Could not verify live locations. Showing locally cached terminals.';
        });
        unawaited(
          _syncModuleConfigForLocation(
            businessId: user?.businessId,
            locationId: cached.initialLocation?.id,
            gen: gen,
          ),
        );
        return;
      }

      setState(() {
        _user = user;
        _isLoading = false;
        _locations = [];
        _selectedLocation = null;
        _locationsSupported = true;
        _error = locResult.message ??
            'You are not authorized to access locations for this business.';
      });
      return;
    }

    List<LocationModel> resolvedLocs = locResult.locations;
    bool resolvedSupported = locResult.supported;
    LocationModel? initialLoc;

    if (locResult.success && locResult.locations.isNotEmpty) {
      initialLoc = LocationService.instance.pickInitialLocation(
        locResult.locations,
        preferredLocationId: AppModeController.instance.isOfflineMode
            ? savedTerm?.locationId
            : null,
        serverDefaultId: locResult.defaultLocationId,
      );
    } else if (locResult.supported &&
        locResult.success &&
        locResult.locations.isEmpty) {
      setState(() {
        _user = user;
        _locationsSupported = true;
        _locations = [];
        _selectedLocation = null;
        _noAuthorizedLocations = true;
        _terminals = [];
        _isLoading = false;
      });
      return;
    } else {
      // Network error or legacy server without /api/locations: fall back to cached locations.
      final cached = await _loadCachedLocationsAndTerminals(user);
      if (!mounted || gen != _loadGeneration) return;
      if (cached.locations.isNotEmpty) {
        resolvedLocs = cached.locations;
        resolvedSupported = true;
        initialLoc = cached.initialLocation;
      } else {
        initialLoc = LocationService.instance.pickInitialLocation(
          locResult.locations,
          preferredLocationId: savedTerm?.locationId,
          serverDefaultId: locResult.defaultLocationId,
        );
      }
    }

    setState(() {
      _user = user;
      _locationsSupported = resolvedSupported;
      _locations = resolvedLocs;
      _selectedLocation = initialLoc;
      _isLoading = false;
      _isLoadingTerminals = true;
    });

    unawaited(
      _syncModuleConfigForLocation(
        businessId: user?.businessId,
        locationId: initialLoc?.id,
        gen: gen,
      ),
    );

    await _fetchTerminalsForSelectedLocation(gen: gen);
  }

  Future<void> _syncModuleConfigForLocation({
    required String? businessId,
    required int? locationId,
    required int gen,
  }) async {
    final bizId = (businessId ?? '').trim();
    if (bizId.isEmpty) return;
    final locId = locationId ?? 0;
    final localConfig =
        await BusinessDetailsSqlite.instance.getBusinessDetails(
              bizId,
              locationId: locId,
            ) ??
            (locId > 0
                ? await BusinessDetailsSqlite.instance.getBusinessDetails(
                    bizId,
                    locationId: 0,
                  )
                : null);
    if (!mounted || gen != _loadGeneration) return;
    if (localConfig != null) {
      BusinessModuleService.instance.configNotifier.value = localConfig;
    }
    if (!AppModeController.instance.isOfflineMode) {
      unawaited(
        BusinessModuleService.instance.refreshFromBackend(
          bizId,
          locationId: locationId,
        ),
      );
    }
  }

  Future<void> _fetchTerminalsForSelectedLocation({required int gen}) async {
    // Strict Offline Mode isolation: never call terminals API when Offline Mode is active.
    final result = await TerminalService.instance.fetchTerminals(
      locationId: _selectedLocation?.id,
      bypassOfflineGuard: !AppModeController.instance.isOfflineMode,
    );

    if (!mounted || gen != _loadGeneration) return;
    if (result['success'] == true) {
      setState(() {
        _isLoadingTerminals = false;
        _terminals = (result['terminals'] as List).cast<TerminalModel>();
        _error = null;
        _offlineFallbackNotice = null;
      });
      return;
    }

    // API failed: fall back to locally cached terminals so the page stays usable.
    var cachedTerms = await TerminalService.instance.getCachedTerminals(
      businessId: _user?.businessId,
      locationId: _selectedLocation?.id,
    );
    if (cachedTerms.isEmpty) {
      cachedTerms = await TerminalService.instance.getCachedTerminals(
        businessId: _user?.businessId,
      );
    }

    if (!mounted || gen != _loadGeneration) return;
    setState(() {
      _isLoadingTerminals = false;
      if (cachedTerms.isNotEmpty) {
        _terminals = cachedTerms;
        _error = null;
        _offlineFallbackNotice =
            'Could not reach the server. Showing locally cached terminals.';
      } else {
        _terminals = [];
        _offlineFallbackNotice = null;
        _error = result['message'] as String? ??
            'No cached terminal available for Offline Mode. Connect to the internet once in Online Mode.';
      }
    });
  }

  Future<void> _onLocationChanged(LocationModel nextLocation) async {
    if (_isSelecting || nextLocation.id == _selectedLocation?.id) return;
    final gen = ++_loadGeneration;
    setState(() {
      _selectedLocation = nextLocation;
      _terminals = [];
      _isLoadingTerminals = true;
      _error = null;
    });
    unawaited(
      _syncModuleConfigForLocation(
        businessId: _user?.businessId,
        locationId: nextLocation.id,
        gen: gen,
      ),
    );
    await _fetchTerminalsForSelectedLocation(gen: gen);
  }

  Future<void> _select(
    TerminalModel terminal, {
    bool skipDeviceCheck = false,
  }) async {
    final effectiveLocation = _selectedLocation ??
        ((terminal.locationId != null && terminal.locationId! > 0)
            ? LocationModel(
                id: terminal.locationId!,
                businessId: terminal.businessId,
                name: terminal.locationName ?? 'Location #${terminal.locationId}',
                locationCode: terminal.locationCode ?? '',
              )
            : null);

    // Block Pending and Rejected terminals locally, including in Offline Mode.
    if (!terminal.isApproved) {
      await TerminalApprovalBlockedDialog.show(
        context,
        terminalName: terminal.terminalName,
        isRejected: terminal.isRejectedApproval,
      );
      return;
    }

    setState(() {
      _isSelecting = true;
      _pendingId = terminal.id;
    });

    TerminalModel validatedTerminal = terminal;

    // Situation 2 — Terminal Selection: validate device pairing & approval on click.
    if (!skipDeviceCheck && !AppModeController.instance.isOfflineMode) {
      final checkRes = await TerminalService.instance.checkDevice(
        terminal: terminal,
        locationId: effectiveLocation?.id,
      );
      if (!mounted) return;

      if (checkRes.outcome == DeviceCheckOutcome.approvalPending ||
          checkRes.outcome == DeviceCheckOutcome.approvalRejected) {
        if (checkRes.terminal != null) {
          setState(() {
            _terminals = _terminals
                .map((t) => t.id == checkRes.terminal!.id ? checkRes.terminal! : t)
                .toList();
          });
        }
        setState(() {
          _isSelecting = false;
          _pendingId = null;
        });
        await TerminalApprovalBlockedDialog.show(
          context,
          terminalName: terminal.terminalName,
          isRejected: checkRes.outcome == DeviceCheckOutcome.approvalRejected,
          message: checkRes.message,
        );
        return;
      }

      if (checkRes.outcome == DeviceCheckOutcome.deviceConflict) {
        final identity =
            await DeviceIdentityService.instance.getDeviceIdentity();
        if (!mounted) return;
        setState(() {
          _isSelecting = false;
          _pendingId = null;
        });
        final shouldPair = await TerminalPairingDialog.show(
          context,
          terminalName: terminal.terminalName,
          existingDeviceName:
              checkRes.existingDeviceName ?? 'Another Device',
          currentDeviceName: identity.deviceName,
        );
        if (!mounted) return;
        if (!shouldPair) {
          await TerminalService.instance.clearSelectedTerminalPreserveLocation();
          return;
        }
        setState(() {
          _isSelecting = true;
          _pendingId = terminal.id;
        });
        final pairRes = await TerminalService.instance.pairDevice(
          terminal: terminal,
          locationId: effectiveLocation?.id,
        );
        if (!mounted) return;
        if (!pairRes.isAllowed) {
          setState(() {
            _isSelecting = false;
            _pendingId = null;
          });
          if (pairRes.outcome == DeviceCheckOutcome.approvalPending ||
              pairRes.outcome == DeviceCheckOutcome.approvalRejected) {
            await TerminalApprovalBlockedDialog.show(
              context,
              terminalName: terminal.terminalName,
              isRejected: pairRes.outcome == DeviceCheckOutcome.approvalRejected,
              message: pairRes.message,
            );
          } else {
            ApiErrorToaster.show(context, message: pairRes.message);
          }
          return;
        }
        validatedTerminal = pairRes.terminal ?? terminal;
      } else if (checkRes.outcome == DeviceCheckOutcome.allowed) {
        validatedTerminal = checkRes.terminal ?? terminal;
      } else if (checkRes.outcome == DeviceCheckOutcome.inactive ||
          checkRes.outcome == DeviceCheckOutcome.locationMismatch ||
          checkRes.outcome == DeviceCheckOutcome.notFound ||
          checkRes.outcome == DeviceCheckOutcome.unauthorized ||
          checkRes.outcome == DeviceCheckOutcome.error ||
          checkRes.outcome == DeviceCheckOutcome.networkError) {
        setState(() {
          _isSelecting = false;
          _pendingId = null;
        });
        if (!ApiErrorToaster.showIfStandardFailure(
          context,
          message: checkRes.message,
        )) {
          ApiErrorToaster.show(context, message: checkRes.message);
        }
        return;
      }

      if (validatedTerminal != terminal) {
        setState(() {
          _terminals = _terminals
              .map((t) => t.id == validatedTerminal.id ? validatedTerminal : t)
              .toList();
        });
      }
    }

    // Check Cash Register status BEFORE finalizing terminal session / sockets.
    // Primary Terminal requires an active (or newly opened) Cash Register before
    // allowing access to /main.
    final cashStatus = await CashFloatService.instance.checkStatus(
      terminalId: validatedTerminal.id,
      locationId: effectiveLocation?.id,
    );
    if (!mounted) return;

    if (!cashStatus.requestSucceeded) {
      setState(() {
        _isSelecting = false;
        _pendingId = null;
      });
      if (!ApiErrorToaster.showIfStandardFailure(
        context,
        message: cashStatus.errorMessage,
      )) {
        ApiErrorToaster.show(context);
      }
      return;
    }

    if (terminal.isSub &&
        !cashStatus.isOpen &&
        !AppModeController.instance.isOfflineMode) {
      await TerminalService.instance.clearTerminal();
      if (!mounted) return;
      setState(() {
        _isSelecting = false;
        _pendingId = null;
      });
      final branchMsg = effectiveLocation != null && effectiveLocation.name.isNotEmpty
          ? 'The Cash Register for ${effectiveLocation.name} is currently closed. Please ask a Primary Terminal in that branch to open the register first.'
          : null;
      await RegisterClosedDialog.show(context, customMessage: branchMsg);
      return;
    }

    final resolvedBizId = terminal.businessId.isNotEmpty
        ? terminal.businessId
        : (_user?.businessId ?? '');

    // Load the selected location's independent license & POS module config before opening /main
    if (effectiveLocation != null &&
        effectiveLocation.id > 0 &&
        resolvedBizId.isNotEmpty) {
      BusinessModuleConfig? locModuleConfig;
      if (!AppModeController.instance.isOfflineMode) {
        try {
          locModuleConfig = await BusinessModuleService.instance
              .refreshFromBackend(
                resolvedBizId,
                locationId: effectiveLocation.id,
              )
              .timeout(const Duration(seconds: 6));
        } catch (_) {}
      }

      final localLocDetails = locModuleConfig ??
          await BusinessDetailsSqlite.instance.getBusinessDetails(
            resolvedBizId,
            locationId: effectiveLocation.id,
          ) ??
          await BusinessDetailsSqlite.instance.getBusinessDetails(
            resolvedBizId,
            locationId: 0,
          );
      final locExpDate =
          localLocDetails?.expirationDate ?? effectiveLocation.expirationDate;
      final isLocExpired = (localLocDetails?.isLicenseExpired == true) ||
          AuthService.instance.isLicenseExpired(locExpDate);

      if (isLocExpired) {
        if (!mounted) return;
        setState(() {
          _isSelecting = false;
          _pendingId = null;
        });
        final serverChallenge = AppModeController.instance.isOfflineMode
            ? null
            : await AuthService.instance
                .validateLocationLicense(effectiveLocation.id);
        if (!mounted) return;
        final baseBizName =
            localLocDetails?.companyName.trim().isNotEmpty == true
                ? localLocDetails!.companyName.trim()
                : (_user?.companyName ?? '');
        await LicenseExpiredDialog.show(
          context,
          response: serverChallenge ??
              {
                'expiration_date': locExpDate,
                'business_name': baseBizName.isNotEmpty
                    ? '$baseBizName (${effectiveLocation.name})'
                    : effectiveLocation.name,
                'customer_id': _user?.customerId,
                'location_id': effectiveLocation.id,
                'location_name': effectiveLocation.name,
                'can_renew': _user?.isAdmin == true,
                'renewal_status': effectiveLocation.renewalStatus,
              },
        );
        return;
      }
    }

    var didSwitchBranch = false;
    if (effectiveLocation != null && effectiveLocation.id > 0 && resolvedBizId.isNotEmpty) {
      didSwitchBranch = await switchLocationCacheIfNeeded(
        businessId: resolvedBizId,
        newLocationId: effectiveLocation.id,
        isDefaultLocation: effectiveLocation.isDefault,
      );
    }

    await TerminalService.instance.selectTerminal(
      validatedTerminal,
      location: effectiveLocation,
    );
    if (!mounted) return;

    if (terminal.isPrimary && !cashStatus.isOpen) {
      setState(() {
        _isSelecting = false;
        _pendingId = null;
      });
      final opened =
          await OpenShiftDialog.show(context, barrierDismissible: false);
      if (opened != true || !CashFloatService.instance.isOpen.value) {
        // User canceled or failed to open the Cash Register: roll back terminal
        // selection and block login into the POS app.
        await TerminalService.instance.clearTerminal();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Cash Register must be opened before logging into the POS.',
              style: GoogleFonts.inter(fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            backgroundColor: AppConstants.posOrange,
          ),
        );
        return;
      }
      if (!mounted) return;
      setState(() {
        _isSelecting = true;
        _pendingId = terminal.id;
      });
    }

    // Ensure active location's module flags & settings stay synced cleanly
    if (resolvedBizId.isNotEmpty && !AppModeController.instance.isOfflineMode) {
      unawaited(
        BusinessModuleService.instance.refreshFromBackend(
          resolvedBizId,
          locationId: effectiveLocation?.id,
        ),
      );
      if (didSwitchBranch) {
        unawaited(SettingsService.instance.syncSettings());
      }
    }

    // Persist the newly active user (`is_active = 1`) once terminal selection
    // completes, automatically deactivating any previously active user (`is_active = 0`).
    await AuthService.instance.markCurrentUserActive();

    // Start terminal runtime services and load existing products and images
    // from SQLite/local storage without triggering Product/Image API syncs.
    await startActiveTerminalServices();

    if (!mounted) return;
    Navigator.of(context).pushReplacementNamed('/main');
  }

  Future<void> _logout() async {
    await signOut();
    final hasUsers = await UserSqlite.instance.hasUsers();
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil(
      hasUsers ? '/user-selection' : '/login',
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6FAF7),
      body: Stack(
        children: [
          const Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _TerminalSelectionBackgroundPainter(),
              ),
            ),
          ),
          SafeArea(
            child: Stack(
              children: [
                Column(
                  children: [
                    _buildFixedHeader(context),
                    Expanded(
                      child: _buildScrollableTerminalArea(context),
                    ),
                    _buildFixedFooter(),
                  ],
                ),
                ValueListenableBuilder<BusinessModuleConfig>(
                  valueListenable: BusinessModuleService.instance.configNotifier,
                  builder: (context, moduleConfig, _) {
                    if (!moduleConfig.isOnlineModeEnabled) {
                      return const SizedBox.shrink();
                    }
                    return Positioned(
                      top: 10,
                      right: 16,
                      child: PosModeSwitchPill(
                        showLabel: MediaQuery.sizeOf(context).width >= 520,
                        onSwitchedToOffline: _load,
                        onSwitchedToOnline: _load,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFixedHeader(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).height < 640;
    final showLocationSelector =
        (_locationsSupported || _locations.isNotEmpty) &&
            !_noAuthorizedLocations &&
            !_isLoading;

    return Padding(
      padding: EdgeInsets.fromLTRB(24, compact ? 14 : 26, 24, compact ? 8 : 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: compact ? 50 : 66,
            height: compact ? 50 : 66,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: AppConstants.posGreen.withValues(alpha: 0.45),
                width: 1.4,
              ),
              boxShadow: [
                BoxShadow(
                  color: AppConstants.posGreen.withValues(alpha: 0.22),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Image.asset(
              'assets/images/iq_logo_transparent_corners.png',
              fit: BoxFit.contain,
            ),
          ),
          SizedBox(height: compact ? 10 : 16),
          Text(
            'Select Your Terminal',
            style: GoogleFonts.inter(
              fontSize: compact ? 23 : 29,
              fontWeight: FontWeight.w800,
              color: const Color(0xFF111827),
              letterSpacing: -0.6,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 5),
          Text(
            'Choose the station this device is running as',
            style: GoogleFonts.inter(
              fontSize: compact ? 13.5 : 14.5,
              color: const Color(0xFF6B7280),
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            textAlign: TextAlign.center,
          ),
          if (showLocationSelector) ...[
            SizedBox(height: compact ? 10 : 16),
            _buildLocationSelector(compact: compact),
          ],
        ],
      ),
    );
  }

  Widget _buildLocationSelector({required bool compact}) {
    final items = _locations
        .map(
          (loc) => AppDropdownItem<LocationModel>(
            value: loc,
            label: loc.displayLabel,
            trailing: loc.isDefault ? 'Default' : null,
          ),
        )
        .toList();

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 400),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 5),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    'Business Location',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF374151),
                      letterSpacing: 0.2,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                if (_locations.length > 1) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '${_locations.length} active locations',
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: const Color(0xFF6B7280),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ],
              ],
            ),
          ),
          AppDropdown<LocationModel>(
            key: const Key('terminal_location_dropdown'),
            value: _selectedLocation,
            items: items,
            onChanged: _onLocationChanged,
            hint: 'Select business location',
            icon: Icons.storefront_rounded,
            height: compact ? 42 : 46,
            searchable: _locations.length > 5,
            searchHint: 'Search locations...',
            emptyText: 'No locations match',
            enabled: !_isSelecting && _locations.length > 1,
          ),
        ],
      ),
    );
  }

  Widget _buildScrollableTerminalArea(BuildContext context) {
    return LayoutBuilder(
      builder: (context, viewportConstraints) {
        return ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: SingleChildScrollView(
            key: const Key('terminal_list_scroll_view'),
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (viewportConstraints.maxHeight - 28)
                    .clamp(0.0, double.infinity),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 860),
                  child: _buildBody(),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBody() {
    if (_isLoading || _isLoadingTerminals) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 60),
        child: CircularProgressIndicator(color: AppConstants.posGreen),
      );
    }

    if (_error != null) {
      return _buildMessageCard(
        icon: Icons.wifi_off_rounded,
        color: AppConstants.posRed,
        title: 'Could not load terminals',
        message: _error!,
        actionLabel: 'Try Again',
        onAction: _load,
      );
    }

    if (_noAuthorizedLocations) {
      return _buildMessageCard(
        icon: Icons.location_off_rounded,
        color: AppConstants.posOrange,
        title: 'No authorized locations',
        message:
            'No active branch locations are assigned to your account. Please ask an administrator '
            'to assign at least one active location, then reload.',
        actionLabel: 'Reload',
        onAction: _load,
      );
    }

    if (_terminals.isEmpty) {
      final locLabel = _selectedLocation != null
          ? 'for ${_selectedLocation!.name}'
          : 'for this business';
      return _buildMessageCard(
        icon: Icons.desktop_access_disabled_rounded,
        color: AppConstants.posOrange,
        title: 'No active terminals',
        message:
            'No terminals have been set up $locLabel yet. Select another location above '
            'or add them in the Terminal Management portal, then reload this page.',
        actionLabel: 'Reload',
        onAction: () => _fetchTerminalsForSelectedLocation(gen: ++_loadGeneration),
      );
    }

    final terminalGrid = LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth < 560 ? 1 : 2;
        return Wrap(
          spacing: 18,
          runSpacing: 18,
          alignment: WrapAlignment.center,
          children: _terminals.map((terminal) {
            final width = columns == 1
                ? constraints.maxWidth
                : (constraints.maxWidth - 18) / 2;
            return SizedBox(
              width: width,
              child: _buildTerminalCard(terminal),
            );
          }).toList(),
        );
      },
    );

    if (_startupNotice == null && _offlineFallbackNotice == null) {
      return terminalGrid;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_startupNotice != null) ...[
          _buildStartupNoticeBanner(_startupNotice!),
          const SizedBox(height: 16),
        ],
        if (_offlineFallbackNotice != null) ...[
          _buildOfflineFallbackBanner(_offlineFallbackNotice!),
          const SizedBox(height: 16),
        ],
        terminalGrid,
      ],
    );
  }

  Widget _buildOfflineFallbackBanner(String notice) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Row(
        children: [
          const Icon(Icons.wifi_off_rounded, color: Color(0xFFD97706), size: 19),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              notice,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: const Color(0xFF92400E),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            key: const Key('terminal_selection_try_again_btn'),
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: Text(
              'Try Again',
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF92400E),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStartupNoticeBanner(String notice) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline_rounded, color: Color(0xFFD97706), size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              notice,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: const Color(0xFF92400E),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          IconButton(
            onPressed: () => setState(() => _startupNotice = null),
            icon: const Icon(Icons.close_rounded, size: 18, color: Color(0xFF92400E)),
            tooltip: 'Dismiss',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          ),
        ],
      ),
    );
  }

  Widget _buildTerminalCard(TerminalModel terminal) {
    final isPrimary = terminal.isPrimary;
    const primaryGreen = AppConstants.posGreen;
    const subViolet = Color(0xFF6366F1);
    final accent = isPrimary ? primaryGreen : subViolet;
    final iconBg = isPrimary
        ? const Color(0xFFDCFCE7)
        : const Color(0xFFF3F0FF);
    final iconColor = isPrimary ? const Color(0xFF16A34A) : subViolet;
    final isPending = _isSelecting && _pendingId == terminal.id;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        // Guarded rather than hidden: a second tap while the first is still
        // saving would push two routes onto the navigator.
        onTap: _isSelecting ? null : () => _select(terminal),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isPending
                  ? accent
                  : (isPrimary ? primaryGreen : const Color(0xFFE5E7EB)),
              width: isPending ? 2 : (isPrimary ? 1.5 : 1),
            ),
            boxShadow: [
              BoxShadow(
                color: isPrimary
                    ? primaryGreen.withValues(alpha: 0.12)
                    : Colors.black.withValues(alpha: 0.05),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _TerminalCardCornerWavePainter(
                      color: accent,
                      isPrimary: isPrimary,
                    ),
                  ),
                ),
              ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                child: Row(
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: iconBg,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        isPrimary
                            ? Icons.point_of_sale_rounded
                            : Icons.tablet_mac_rounded,
                        color: iconColor,
                        size: 27,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            terminal.terminalName,
                            style: GoogleFonts.inter(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF111827),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              _buildTypeChip(terminal.terminalType),
                              if (!terminal.isApproved) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: terminal.isRejectedApproval
                                        ? const Color(0xFFFEE2E2)
                                        : const Color(0xFFFEF3C7),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: terminal.isRejectedApproval
                                          ? const Color(0xFFFCA5A5)
                                          : const Color(0xFFFCD34D),
                                    ),
                                  ),
                                  child: Text(
                                    terminal.isRejectedApproval
                                        ? 'Rejected'
                                        : 'Pending',
                                    style: GoogleFonts.inter(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: terminal.isRejectedApproval
                                          ? const Color(0xFFB91C1C)
                                          : const Color(0xFFB45309),
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ),
                              ],
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  terminal.terminalCode,
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    color: const Color(0xFF4B5563),
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            isPrimary
                                ? 'Printing, kitchen tickets and live order alerts'
                                : 'Order entry station with direct receipt and kitchen printing',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: const Color(0xFF6B7280),
                              height: 1.35,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isPrimary
                            ? const Color(0xFFDCFCE7)
                            : const Color(0xFFF3F4F6),
                      ),
                      child: Center(
                        child: isPending
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: accent,
                                ),
                              )
                            : Icon(
                                Icons.chevron_right_rounded,
                                size: 20,
                                color: isPrimary
                                    ? const Color(0xFF16A34A)
                                    : const Color(0xFF374151),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTypeChip(String type) {
    final isPrimary = type == TerminalModel.typePrimary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: isPrimary ? AppConstants.posGreen : const Color(0xFFEDE9FE),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        isPrimary ? 'Primary' : 'Sub',
        style: GoogleFonts.inter(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: isPrimary ? Colors.white : const Color(0xFF6366F1),
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }

  Widget _buildMessageCard({
    required IconData icon,
    required Color color,
    required String title,
    required String message,
    required String actionLabel,
    required VoidCallback onAction,
  }) {
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: AppConstants.posSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 40, color: color),
          const SizedBox(height: 14),
          Text(
            title,
            style: GoogleFonts.inter(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 13.5,
              color: AppConstants.posTextMedium,
              height: 1.5,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 20),
          ElevatedButton.icon(
            onPressed: onAction,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text(actionLabel),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFixedFooter() {
    // Without this the screen is a dead end for anyone who signed in as the
    // wrong user — there is nothing else to navigate to from here.
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 22),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 6,
        children: [
          Text(
            _user == null ? 'Signed in' : 'Signed in as ${_user!.username}',
            style: GoogleFonts.inter(
              fontSize: 13.5,
              color: const Color(0xFF4B5563),
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          Container(
            width: 1,
            height: 15,
            color: const Color(0xFFD1D5DB),
          ),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: _logout,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.logout_rounded,
                    size: 16,
                    color: Color(0xFF16A34A),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Sign out',
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF16A34A),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Paints the soft mint background wash and sweeping green corner curves.
class _TerminalSelectionBackgroundPainter extends CustomPainter {
  const _TerminalSelectionBackgroundPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final basePaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xFFEFF9F1),
          Color(0xFFFCFDFC),
          Color(0xFFEAF7EE),
        ],
        stops: [0.0, 0.5, 1.0],
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), basePaint);

    // Top-left soft outer glow wave
    final topOuter = Path()
      ..moveTo(0, 0)
      ..lineTo(w * 0.28, 0)
      ..cubicTo(w * 0.18, h * 0.16, w * 0.08, h * 0.14, 0, h * 0.34)
      ..close();
    canvas.drawPath(
      topOuter,
      Paint()
        ..color = const Color(0xFF4ADE80).withValues(alpha: 0.20)
        ..style = PaintingStyle.fill,
    );

    // Top-left vivid lime-green accent wave
    final topInner = Path()
      ..moveTo(0, 0)
      ..lineTo(w * 0.16, 0)
      ..cubicTo(w * 0.10, h * 0.10, w * 0.04, h * 0.10, 0, h * 0.20)
      ..close();
    canvas.drawPath(
      topInner,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF84EA4A), Color(0xFF33BA37)],
        ).createShader(Rect.fromLTWH(0, 0, w * 0.2, h * 0.25)),
    );

    // Bottom-right soft outer glow wave
    final bottomOuter = Path()
      ..moveTo(w * 0.56, h)
      ..cubicTo(w * 0.72, h * 0.90, w * 0.85, h * 0.82, w, h * 0.62)
      ..lineTo(w, h)
      ..close();
    canvas.drawPath(
      bottomOuter,
      Paint()
        ..color = const Color(0xFF4ADE80).withValues(alpha: 0.22)
        ..style = PaintingStyle.fill,
    );

    // Bottom-right vivid sweeping green wave
    final bottomInner = Path()
      ..moveTo(w * 0.66, h)
      ..cubicTo(w * 0.78, h * 0.92, w * 0.90, h * 0.86, w, h * 0.72)
      ..lineTo(w, h)
      ..close();
    canvas.drawPath(
      bottomInner,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
          colors: [Color(0xFF82E949), Color(0xFF2CB83A)],
        ).createShader(Rect.fromLTWH(w * 0.6, h * 0.68, w * 0.4, h * 0.32)),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Paints the subtle translucent corner wave inside each terminal card.
class _TerminalCardCornerWavePainter extends CustomPainter {
  final Color color;
  final bool isPrimary;

  const _TerminalCardCornerWavePainter({
    required this.color,
    required this.isPrimary,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final outer = Path()
      ..moveTo(w * 0.58, h)
      ..cubicTo(w * 0.74, h * 0.92, w * 0.87, h * 0.84, w, h * 0.66)
      ..lineTo(w, h)
      ..close();
    canvas.drawPath(
      outer,
      Paint()
        ..color = color.withValues(alpha: isPrimary ? 0.14 : 0.10)
        ..style = PaintingStyle.fill,
    );

    final inner = Path()
      ..moveTo(w * 0.72, h)
      ..cubicTo(w * 0.83, h * 0.94, w * 0.92, h * 0.88, w, h * 0.76)
      ..lineTo(w, h)
      ..close();
    canvas.drawPath(
      inner,
      Paint()
        ..color = color.withValues(alpha: isPrimary ? 0.34 : 0.22)
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(covariant _TerminalCardCornerWavePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.isPrimary != isPrimary;
}
