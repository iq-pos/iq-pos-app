import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/location_model.dart';
import '../models/user_model.dart';
import '../services/account_service.dart';
import '../services/location_service.dart';
import '../utils/geo_helper.dart';
import '../widgets/account_form.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/embedded_google_map.dart';
import 'change_password_screen.dart';

/// The signed-in user's account page.
///
/// Split into three cards so the difference between "yours to change", "ours to
/// manage" and "never shown" is a layout fact rather than something the user
/// has to discover by clicking.
class AccountScreen extends StatefulWidget {
  @visibleForTesting
  final Widget Function(
    double? initialLat,
    double? initialLng,
    void Function(double lat, double lng) onLocationSelected,
  )? mapBuilder;

  const AccountScreen({super.key, this.mapBuilder});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final _formKey = GlobalKey<FormState>();

  final _companyCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _industryCtrl = TextEditingController();

  /// The account as last loaded or saved. Dirty state is measured against
  /// this, so a field edited back to its original value re-disarms Save.
  UserModel? _account;

  bool _isLoading = true;
  bool _isSaving = false;
  bool _isDirty = false;
  String? _loadError;
  ({String message, bool isError})? _feedback;

  // Business Location Map Picker state
  bool _showLocationPanel = false;
  bool _isSavingLocation = false;
  int? _activeLocationId;
  String? _activeLocationName;
  double? _savedLat;
  double? _savedLng;
  double? _pickedLat;
  double? _pickedLng;
  ({String message, bool isError})? _locationFeedback;

  @override
  void initState() {
    super.initState();
    _loadAccount();
  }

  @override
  void dispose() {
    _companyCtrl.dispose();
    _usernameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _industryCtrl.dispose();
    super.dispose();
  }

  // ── Data ──────────────────────────────────────────

  Future<void> _loadAccount() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
      _feedback = null;
    });

    final result = await AccountService.instance.getAccount();
    if (!mounted) return;

    if (result['success'] != true) {
      ApiErrorToaster.showIfStandardFailure(context, result: result);
    }

    UserModel? loadedUser;
    if (result['success'] == true) {
      loadedUser = result['user'] as UserModel;
    }

    setState(() {
      _isLoading = false;
      if (loadedUser != null) {
        _applyAccount(loadedUser);
        if (result['offline'] == true) {
          _feedback = (message: result['message'] as String, isError: true);
        }
      } else {
        _loadError = result['message'] as String;
      }
    });

    if (loadedUser != null) {
      await _loadActiveBusinessLocation(loadedUser);
    }
  }

  Future<void> _loadActiveBusinessLocation(UserModel user) async {
    final currentLoc = LocationService.instance.current;
    final resolvedId = LocationService.instance.currentLocationId ?? user.locationId;

    double? seedLat = currentLoc?.latitude ?? user.locationLatitude;
    double? seedLng = currentLoc?.longitude ?? user.locationLongitude;
    String? seedName = currentLoc?.name ?? user.locationName;

    if (mounted) {
      setState(() {
        _activeLocationId = resolvedId;
        _activeLocationName = seedName;
        if (GeoHelper.isValidLatLng(seedLat, seedLng)) {
          _savedLat = seedLat;
          _savedLng = seedLng;
          _pickedLat ??= seedLat;
          _pickedLng ??= seedLng;
        }
      });
    }

    if (resolvedId != null && resolvedId > 0) {
      final fetched = await LocationService.instance.fetchLocationById(resolvedId);
      if (fetched != null && mounted) {
        setState(() {
          _activeLocationId = fetched.id;
          _activeLocationName = fetched.name;
          if (fetched.hasCoordinates) {
            _savedLat = fetched.latitude;
            _savedLng = fetched.longitude;
            if (!_showLocationPanel) {
              _pickedLat = fetched.latitude;
              _pickedLng = fetched.longitude;
            }
          }
        });
        return;
      }
    }

    if (resolvedId == null || resolvedId <= 0) {
      final listRes = await LocationService.instance.fetchActiveLocations(
        businessId: user.businessId,
      );
      if (listRes.success && listRes.locations.isNotEmpty && mounted) {
        final chosen = LocationService.instance.pickInitialLocation(
              listRes.locations,
              serverDefaultId: listRes.defaultLocationId,
            ) ??
            listRes.locations.first;
        setState(() {
          _activeLocationId = chosen.id;
          _activeLocationName = chosen.name;
          if (chosen.hasCoordinates) {
            _savedLat = chosen.latitude;
            _savedLng = chosen.longitude;
            if (!_showLocationPanel) {
              _pickedLat = chosen.latitude;
              _pickedLng = chosen.longitude;
            }
          }
        });
      }
    }
  }

  /// Seeds the controllers from [user] and treats that as the clean baseline.
  void _applyAccount(UserModel user) {
    _account = user;
    _companyCtrl.text = user.companyName;
    _usernameCtrl.text = user.username;
    _emailCtrl.text = user.email;
    _phoneCtrl.text = user.phone;
    _industryCtrl.text = user.industry;
    _isDirty = false;
  }

  void _recomputeDirty() {
    final user = _account;
    if (user == null) return;

    final dirty = _companyCtrl.text.trim() != user.companyName ||
        _usernameCtrl.text.trim() != user.username ||
        _emailCtrl.text.trim() != user.email ||
        _phoneCtrl.text.trim() != user.phone ||
        _industryCtrl.text.trim() != user.industry;

    if (dirty != _isDirty) setState(() => _isDirty = dirty);
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _isSaving = true;
      _feedback = null;
    });

    final result = await AccountService.instance.updateAccount(
      companyName: _companyCtrl.text.trim(),
      username: _usernameCtrl.text.trim(),
      email: _emailCtrl.text.trim(),
      phone: _phoneCtrl.text.trim(),
      industry: _industryCtrl.text.trim(),
    );

    if (!mounted) return;

    final isStandard = result['success'] != true &&
        ApiErrorToaster.showIfStandardFailure(context, result: result);

    setState(() {
      _isSaving = false;
      if (result['success'] == true) {
        _applyAccount(result['user'] as UserModel);
        _feedback = (
          message: result['message'] as String? ??
              'Account details updated successfully.',
          isError: false,
        );
      } else if (isStandard) {
        _feedback = null;
      } else {
        // The duplicate-username and duplicate-email cases land here — the
        // backend owns uniqueness, so its message is the one worth showing.
        _feedback = (message: result['message'] as String, isError: true);
      }
    });
  }

  Future<void> _openChangePassword() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const ChangePasswordScreen()),
    );

    if (changed == true && mounted) {
      setState(() {
        _feedback = (message: 'Password changed successfully.', isError: false);
      });
    }
  }

  void _toggleLocationPanel() {
    setState(() {
      _showLocationPanel = !_showLocationPanel;
      _locationFeedback = null;
      if (_showLocationPanel && GeoHelper.isValidLatLng(_savedLat, _savedLng)) {
        _pickedLat = _savedLat;
        _pickedLng = _savedLng;
      }
    });
  }

  Future<void> _saveBusinessLocation() async {
    final locId = _activeLocationId;
    if (locId == null || locId <= 0) {
      setState(() {
        _locationFeedback = (
          message: 'No active business location selected.',
          isError: true,
        );
      });
      return;
    }
    if (!GeoHelper.isValidLatLng(_pickedLat, _pickedLng)) {
      setState(() {
        _locationFeedback = (
          message: 'Please search or click on the map to select a valid location.',
          isError: true,
        );
      });
      return;
    }

    setState(() {
      _isSavingLocation = true;
      _locationFeedback = null;
    });

    final res = await LocationService.instance.saveLocationCoordinates(
      locationId: locId,
      latitude: _pickedLat!,
      longitude: _pickedLng!,
    );

    if (!mounted) return;

    setState(() {
      _isSavingLocation = false;
      if (res['success'] == true) {
        final savedModel = res['location'] as LocationModel?;
        _savedLat = savedModel?.latitude ?? _pickedLat;
        _savedLng = savedModel?.longitude ?? _pickedLng;
        if (savedModel != null) {
          _activeLocationName = savedModel.name;
        }
        _locationFeedback = (
          message: res['message']?.toString() ?? 'Business location saved successfully.',
          isError: false,
        );
      } else {
        _locationFeedback = (
          message: res['message']?.toString() ?? 'Failed to save business location.',
          isError: true,
        );
      }
    });
  }

  // ── Validation ────────────────────────────────────

  String? _required(String? value, String field) {
    if (value == null || value.trim().isEmpty) return '$field is required';
    return null;
  }

  String? _validateUsername(String? value) {
    final error = _required(value, 'Username');
    if (error != null) return error;
    if (value!.trim().length < 3) return 'Minimum 3 characters';
    return null;
  }

  String? _validateEmail(String? value) {
    final error = _required(value, 'Email address');
    if (error != null) return error;
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(value!.trim())) {
      return 'Enter a valid email address';
    }
    return null;
  }

  String? _validatePhone(String? value) {
    final error = _required(value, 'Phone number');
    if (error != null) return error;
    if (!RegExp(r'^\+?[0-9][0-9\s\-()]{6,19}$').hasMatch(value!.trim())) {
      return 'Enter a valid phone number';
    }
    return null;
  }

  // ── Build ─────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppConstants.posBackground,
      child: Column(
        children: [
          _buildHeader(),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppConstants.posGreen),
      );
    }

    if (_loadError != null) {
      return _buildLoadError();
    }

    // No max-width clamp: each card spans the full content area, and the
    // fields inside reflow on their own once a card gets wide or narrow.
    final settingsCards = SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(28, 0, _showLocationPanel ? 12 : 28, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildDetailsCard(),
          const SizedBox(height: 24),
          _buildBusinessLocationCard(),
          const SizedBox(height: 24),
          _buildSystemCard(),
          const SizedBox(height: 24),
          _buildSecurityCard(),
        ],
      ),
    );

    if (!_showLocationPanel) {
      return settingsCards;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 900) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 5, child: settingsCards),
              const SizedBox(width: 12),
              Expanded(
                flex: 5,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 0, 28, 28),
                  child: _buildLocationPickerPanel(),
                ),
              ),
            ],
          );
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(28, 0, 28, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildDetailsCard(),
              const SizedBox(height: 24),
              _buildBusinessLocationCard(),
              const SizedBox(height: 24),
              SizedBox(height: 460, child: _buildLocationPickerPanel()),
              const SizedBox(height: 24),
              _buildSystemCard(),
              const SizedBox(height: 24),
              _buildSecurityCard(),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeader() {
    // Sits directly on the page background — no surface, no divider — so the
    // cards below are the only thing carrying elevation.
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 20),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Account',
                  style: GoogleFonts.inter(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posTextDark,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'View and update your account details. Locked fields are managed by the system.',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    color: AppConstants.posTextMedium,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: _isLoading ? null : _loadAccount,
            icon: const Icon(Icons.refresh_rounded, color: Color(0xFF6B7280)),
            tooltip: 'Reload account details',
          ),
        ],
      ),
    );
  }

  Widget _buildLoadError() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off_rounded,
              size: 44, color: AppConstants.posTextLight),
          const SizedBox(height: 14),
          Text(
            _loadError!,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
                fontSize: 14, color: AppConstants.posTextMedium),
          ),
          const SizedBox(height: 18),
          ElevatedButton.icon(
            onPressed: _loadAccount,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text('Try Again',
                style: GoogleFonts.inter(
                    fontSize: 13.5, fontWeight: FontWeight.w700)),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ],
      ),
    );
  }

  // ── Card 1: editable details ──

  Widget _buildDetailsCard() {
    return _card(
      icon: Icons.badge_rounded,
      title: 'Account Information',
      subtitle: 'These details are yours to change.',
      child: Form(
        key: _formKey,
        onChanged: _recomputeDirty,
        child: Column(
          children: [
            _fieldRow(
              AccountTextField(
                label: 'Company Name',
                controller: _companyCtrl,
                icon: Icons.storefront_rounded,
                validator: (v) => _required(v, 'Company name'),
              ),
              AccountTextField(
                label: 'Username',
                controller: _usernameCtrl,
                icon: Icons.person_outline_rounded,
                validator: _validateUsername,
              ),
            ),
            const SizedBox(height: 20),
            _fieldRow(
              AccountTextField(
                label: 'Email Address',
                controller: _emailCtrl,
                icon: Icons.mail_outline_rounded,
                keyboardType: TextInputType.emailAddress,
                validator: _validateEmail,
              ),
              AccountTextField(
                label: 'Phone Number',
                controller: _phoneCtrl,
                icon: Icons.phone_outlined,
                keyboardType: TextInputType.phone,
                validator: _validatePhone,
              ),
            ),
            const SizedBox(height: 20),
            _fieldRow(
              AccountTextField(
                label: 'Industry',
                controller: _industryCtrl,
                icon: Icons.category_outlined,
                validator: (v) => _required(v, 'Industry'),
              ),
              const SizedBox.shrink(),
            ),
          ],
        ),
      ),
      footer: Row(
        children: [
          Expanded(
            child: _feedback == null
                ? Text(
                    _isDirty
                        ? 'You have unsaved changes.'
                        : 'All changes saved.',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: _isDirty
                          ? AppConstants.posOrange
                          : AppConstants.posTextLight,
                    ),
                  )
                : AccountFeedback(
                    message: _feedback!.message,
                    isError: _feedback!.isError,
                  ),
          ),
          const SizedBox(width: 16),
          ElevatedButton(
            onPressed: (!_isDirty || _isSaving) ? null : _save,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              foregroundColor: Colors.white,
              disabledBackgroundColor: const Color(0xFFE5E7EB),
              disabledForegroundColor: AppConstants.posTextLight,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
            child: _isSaving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : Text('Save Changes',
                    style: GoogleFonts.inter(
                        fontSize: 13.5, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  // ── Card 1b: business location ──

  Widget _buildBusinessLocationCard() {
    final user = _account;
    final hasSavedCoords = GeoHelper.isValidLatLng(_savedLat, _savedLng);
    final locLabel = _activeLocationName?.trim().isNotEmpty == true
        ? _activeLocationName!
        : (_activeLocationId != null ? 'Location #$_activeLocationId' : 'Active Branch');

    return _card(
      icon: Icons.location_on_rounded,
      title: 'Business Location',
      subtitle:
          'Pin your restaurant coordinates on Google Maps for Food Delivery orders.',
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: hasSavedCoords ? const Color(0xFFF0FDF4) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: hasSavedCoords ? const Color(0xFFBBF7D0) : AppConstants.posBorderMedium,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    locLabel,
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Business ID: ${user?.businessId ?? '—'} · Location ID: ${_activeLocationId ?? '—'}',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppConstants.posTextMedium,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    hasSavedCoords
                        ? 'Saved Coordinates: ${GeoHelper.formatLatLng(_savedLat!, _savedLng!)}'
                        : 'No restaurant coordinates saved yet.',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: hasSavedCoords
                          ? AppConstants.posGreenDark
                          : AppConstants.posTextMedium,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            ElevatedButton.icon(
              onPressed: _toggleLocationPanel,
              icon: Icon(
                _showLocationPanel
                    ? Icons.close_rounded
                    : (hasSavedCoords
                        ? Icons.edit_location_alt_rounded
                        : Icons.add_location_alt_rounded),
                size: 18,
              ),
              label: Text(
                _showLocationPanel
                    ? 'Close Map'
                    : (hasSavedCoords ? 'Update Location' : 'Add Location'),
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor:
                    _showLocationPanel ? const Color(0xFF334155) : AppConstants.posGreen,
                foregroundColor: Colors.white,
                elevation: 0,
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLocationPickerPanel() {
    final bizId = _account?.businessId ?? '';
    final hasPicked = GeoHelper.isValidLatLng(_pickedLat, _pickedLng);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: accountCardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.pin_drop_rounded,
                  color: AppConstants.posGreenDark,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Select Restaurant Location',
                      style: GoogleFonts.inter(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posTextDark,
                      ),
                    ),
                    Text(
                      'Business: $bizId · ${_activeLocationName ?? 'Location #${_activeLocationId ?? ''}'}',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppConstants.posTextMedium,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => setState(() => _showLocationPanel = false),
                icon: const Icon(Icons.close_rounded, color: AppConstants.posTextMedium),
                tooltip: 'Close Location Map',
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: AppConstants.posBorderMedium),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: widget.mapBuilder != null
                    ? widget.mapBuilder!(
                        _savedLat,
                        _savedLng,
                        (lat, lng) {
                          setState(() {
                            _pickedLat = lat;
                            _pickedLng = lng;
                            _locationFeedback = null;
                          });
                        },
                      )
                    : EmbeddedGoogleMap(
                        mode: EmbeddedMapMode.picker,
                        initialLatitude: _savedLat,
                        initialLongitude: _savedLng,
                        onLocationSelected: (lat, lng) {
                          setState(() {
                            _pickedLat = lat;
                            _pickedLng = lng;
                            _locationFeedback = null;
                          });
                        },
                      ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (_locationFeedback != null) ...[
            AccountFeedback(
              message: _locationFeedback!.message,
              isError: _locationFeedback!.isError,
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  hasPicked
                      ? 'Selected: ${GeoHelper.formatLatLng(_pickedLat!, _pickedLng!)}'
                      : 'Search or click on the map to place the restaurant pin.',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: hasPicked
                        ? AppConstants.posTextDark
                        : AppConstants.posTextMedium,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              ElevatedButton.icon(
                onPressed: (!hasPicked || _isSavingLocation)
                    ? null
                    : _saveBusinessLocation,
                icon: _isSavingLocation
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.save_rounded, size: 17),
                label: Text(
                  _isSavingLocation ? 'Saving...' : 'Save Location',
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConstants.posGreenDark,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: const Color(0xFFE5E7EB),
                  disabledForegroundColor: AppConstants.posTextLight,
                  elevation: 0,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Card 2: read-only, system-managed ──

  Widget _buildSystemCard() {
    final user = _account;

    return _card(
      icon: Icons.verified_user_rounded,
      title: 'System Details',
      subtitle: 'Assigned when your account was created — read only.',
      child: Column(
        children: [
          _fieldRow(
            AccountTextField(
              label: 'Role',
              value: user?.role,
              icon: Icons.shield_outlined,
              isReadOnly: true,
            ),
            AccountTextField(
              label: 'Business ID',
              value: user?.businessId,
              icon: Icons.tag_rounded,
              isReadOnly: true,
            ),
          ),
          const SizedBox(height: 20),
          _fieldRow(
            AccountTextField(
              label: 'Account Created',
              value: _formatCreatedAt(user?.createdAt),
              icon: Icons.event_outlined,
              isReadOnly: true,
            ),
            AccountTextField(
              label: 'User ID',
              value: user == null ? null : '#${user.id}',
              icon: Icons.fingerprint_rounded,
              isReadOnly: true,
            ),
          ),
        ],
      ),
    );
  }

  // ── Card 3: password ──

  Widget _buildSecurityCard() {
    return _card(
      icon: Icons.lock_outline_rounded,
      title: 'Password & Security',
      subtitle: 'Your password is never displayed here.',
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppConstants.posBorderMedium),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Password',
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posTextDark,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '••••••••',
                        style: GoogleFonts.inter(
                          fontSize: 15,
                          letterSpacing: 2,
                          color: AppConstants.posTextLight,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Changing it requires your current password.',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      color: AppConstants.posTextMedium,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            OutlinedButton.icon(
              onPressed: _openChangePassword,
              icon: const Icon(Icons.lock_reset_rounded, size: 18),
              label: Text('Change Password',
                  style: GoogleFonts.inter(
                      fontSize: 13.5, fontWeight: FontWeight.w700)),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppConstants.posGreen,
                side: const BorderSide(color: AppConstants.posGreen, width: 1.5),
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Shared chrome ──

  /// Two fields side by side on wide screens, stacked once the column gets
  /// narrow enough that a half-width input would start truncating.
  Widget _fieldRow(Widget left, Widget right) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 620) {
          return Column(
            children: [
              left,
              if (right is! SizedBox) ...[const SizedBox(height: 20), right],
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: left),
            const SizedBox(width: 20),
            Expanded(child: right),
          ],
        );
      },
    );
  }

  Widget _card({
    required IconData icon,
    required String title,
    required String subtitle,
    required Widget child,
    Widget? footer,
  }) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: accountCardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: AppConstants.posGreen, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posTextDark,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: GoogleFonts.inter(
                          fontSize: 13, color: AppConstants.posTextMedium),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          child,
          if (footer != null) ...[
            const SizedBox(height: 20),
            const Divider(height: 1, color: AppConstants.posBorder),
            const SizedBox(height: 16),
            footer,
          ],
        ],
      ),
    );
  }

  /// MySQL hands back an ISO timestamp; show the date part in a readable form
  /// and fall back to the raw string if it ever arrives in another shape.
  String? _formatCreatedAt(String? raw) {
    if (raw == null || raw.isEmpty) return null;

    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;

    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final local = parsed.toLocal();
    return '${local.day} ${months[local.month - 1]} ${local.year}';
  }
}
