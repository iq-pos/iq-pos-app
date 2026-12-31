import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../data/user_sqlite.dart';
import '../models/user_model.dart';
import '../services/auth_service.dart';
import '../services/session.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  UserModel? _user;
  bool _isLoading = true;

  late AnimationController _animController;
  late Animation<double> _fadeAnim;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _fadeAnim =
        CurvedAnimation(parent: _animController, curve: Curves.easeOut);
    _loadUser();
  }

  Future<void> _loadUser() async {
    final user = await AuthService.instance.getStoredUser();
    if (mounted) {
      setState(() {
        _user = user;
        _isLoading = false;
      });
      _animController.forward();
    }
  }

  Future<void> _handleLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppConstants.surfaceDark,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Sign Out',
          style: GoogleFonts.inter(
              color: AppConstants.textPrimary, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        content: Text(
          'Are you sure you want to sign out?',
          style: GoogleFonts.inter(color: AppConstants.textSecondary).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel',
                style: GoogleFonts.inter(color: AppConstants.textSecondary).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Sign Out',
                style: GoogleFonts.inter(
                    color: AppConstants.error, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await signOut();
      final hasUsers = await UserSqlite.instance.hasUsers();
      if (!mounted) return;
      Navigator.of(context).pushNamedAndRemoveUntil(
        hasUsers ? '/user-selection' : '/login',
        (_) => false,
      );
    }
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppConstants.backgroundDark,
      body: Container(
        decoration: const BoxDecoration(
          gradient: AppConstants.backgroundGradient,
        ),
        child: SafeArea(
          child: _isLoading
              ? const Center(
                  child: CircularProgressIndicator(
                    color: AppConstants.primary,
                    strokeWidth: 2.5,
                  ),
                )
              : FadeTransition(
                  opacity: _fadeAnim,
                  child: Column(
                    children: [
                      _buildTopBar(),
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildWelcomeBanner(),
                              const SizedBox(height: 24),
                              _buildStatsRow(),
                              const SizedBox(height: 24),
                              _buildUserInfoCard(),
                              const SizedBox(height: 24),
                              _buildQuickActionsGrid(),
                              const SizedBox(height: 24),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              gradient: AppConstants.primaryGradient,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.point_of_sale_rounded,
                color: Colors.white, size: 22),
          ),
          const SizedBox(width: 12),
          Text(
            'POS Dashboard',
            style: GoogleFonts.inter(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: AppConstants.textPrimary,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const Spacer(),
          IconButton(
            onPressed: _handleLogout,
            icon: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppConstants.surfaceDark,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppConstants.borderColor),
              ),
              child: const Icon(Icons.logout_rounded,
                  color: AppConstants.textSecondary, size: 18),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWelcomeBanner() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: AppConstants.primaryGradient,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AppConstants.primary.withOpacity(0.3),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Welcome back,',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    color: Colors.white70,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 4),
                Text(
                  _user?.username ?? 'User',
                  style: GoogleFonts.inter(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '${_user?.role ?? 'Admin'} • ID: ${_user?.businessId ?? '---'}',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.15),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Center(
              child: Text(
                (_user?.username ?? 'U').substring(0, 1).toUpperCase(),
                style: GoogleFonts.inter(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatsRow() {
    return Row(
      children: [
        Expanded(
            child: _buildStatCard(
                'Total Sales', '₹0.00', Icons.trending_up_rounded,
                AppConstants.accent)),
        const SizedBox(width: 12),
        Expanded(
            child: _buildStatCard(
                'Orders', '0', Icons.receipt_long_rounded,
                AppConstants.primary)),
        const SizedBox(width: 12),
        Expanded(
            child: _buildStatCard(
                'Products', '0', Icons.inventory_2_rounded,
                const Color(0xFFF59E0B))),
      ],
    );
  }

  Widget _buildStatCard(
      String label, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppConstants.surfaceDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppConstants.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: color.withOpacity(0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: GoogleFonts.inter(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: AppConstants.textPrimary,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 11,
              color: AppConstants.textSecondary,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }

  Widget _buildUserInfoCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppConstants.surfaceDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppConstants.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Account Information',
            style: GoogleFonts.inter(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppConstants.textPrimary,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 16),
          _infoRow(Icons.business_rounded, 'Company', _user?.companyName ?? '—'),
          _divider(),
          _infoRow(Icons.tag_rounded, 'Business ID', _user?.businessId ?? '—'),
          _divider(),
          _infoRow(Icons.email_outlined, 'Email', _user?.email ?? '—'),
          _divider(),
          _infoRow(Icons.phone_outlined, 'Phone', _user?.phone ?? '—'),
          _divider(),
          _infoRow(Icons.category_outlined, 'Industry', _user?.industry ?? '—'),
          _divider(),
          _infoRow(Icons.shield_outlined, 'Role', _user?.role ?? '—',
              valueColor: AppConstants.accent),
        ],
      ),
    );
  }

  Widget _infoRow(IconData icon, String label, String value,
      {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, color: AppConstants.textHint, size: 16),
          const SizedBox(width: 10),
          SizedBox(
            width: 80,
            child: Text(
              label,
              style: GoogleFonts.inter(
                  color: AppConstants.textSecondary, fontSize: 13).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: GoogleFonts.inter(
                color: valueColor ?? AppConstants.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
    );
  }

  Widget _divider() => Divider(
        color: AppConstants.borderColor.withOpacity(0.5),
        height: 1,
      );

  Widget _buildQuickActionsGrid() {
    final actions = [
      _ActionItem('New Sale', Icons.add_shopping_cart_rounded,
          AppConstants.primaryGradient),
      _ActionItem(
          'Inventory', Icons.inventory_2_rounded, AppConstants.accentGradient),
      _ActionItem('Reports', Icons.bar_chart_rounded, const LinearGradient(
          colors: [Color(0xFFF59E0B), Color(0xFFEF4444)])),
      _ActionItem('Settings', Icons.settings_rounded, const LinearGradient(
          colors: [Color(0xFF64748B), Color(0xFF475569)])),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Quick Actions',
          style: GoogleFonts.inter(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppConstants.textPrimary,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 12),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: 1.6,
          ),
          itemCount: actions.length,
          itemBuilder: (_, i) => _buildActionCard(actions[i]),
        ),
      ],
    );
  }

  Widget _buildActionCard(_ActionItem item) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {},
        child: Container(
          decoration: BoxDecoration(
            color: AppConstants.surfaceDark,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppConstants.borderColor),
          ),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  gradient: item.gradient,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(item.icon, color: Colors.white, size: 18),
              ),
              Text(
                item.label,
                style: GoogleFonts.inter(
                  color: AppConstants.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionItem {
  final String label;
  final IconData icon;
  final LinearGradient gradient;
  const _ActionItem(this.label, this.icon, this.gradient);
}
