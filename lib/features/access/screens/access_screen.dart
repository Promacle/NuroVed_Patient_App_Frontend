import 'package:flutter/material.dart';
import 'package:nuroved_patient/core/localization/app_localizations_extension.dart';
import 'package:nuroved_patient/core/models/care_access_grant.dart';
import 'package:nuroved_patient/core/theme/app_colors.dart';

import '../widgets/access_widgets.dart';
import '../../profile/controllers/profile_controller.dart';
import 'hospital_details_screen.dart';

class AccessScreen extends StatefulWidget {
  const AccessScreen({super.key});

  @override
  State<AccessScreen> createState() => _AccessScreenState();
}

class _AccessScreenState extends State<AccessScreen> {
  int _selectedTab = 0;
  int? _expandedIndex;

  // Session-granted access items (in addition to ProfileController.instance.caregiverGrant)
  final List<Map<String, String>> _sessionHospitals = [];

  // Selection states for "Grant New Access"
  String _selectedHospital = "Select Hospital";
  String _selectedDuration = "Permanent Access";
  final List<String> _selectedData = [
    "Only Health Timeline",
    "Only Medical Records",
  ];
  String _selectedType = "Edit & View";
  bool _isGranting = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final safeBottom = MediaQuery.of(context).padding.bottom;
    final isNarrow = MediaQuery.of(context).size.width < 360;
    final horizontalPadding = isNarrow ? 12.0 : 20.0;
    // Dynamic bottom clearance so content and CTAs never get covered by floating bottom navigation
    final dynamicBottomPadding = 84.0 + safeBottom + 24.0;

    return Scaffold(
      backgroundColor: AppColors.kMainBg,
      body: ListenableBuilder(
        listenable: ProfileController.instance,
        builder: (context, _) {
          return SingleChildScrollView(
            child: Column(
              children: [
                _buildHeader(context),
                Padding(
                  padding: EdgeInsets.fromLTRB(horizontalPadding, 20, horizontalPadding, dynamicBottomPadding),
                  child: Column(
                    children: [
                      _buildTabToggle(l10n),
                      const SizedBox(height: 24),
                      if (_selectedTab == 0) ...[
                        _buildSecurityBanner(l10n),
                        const SizedBox(height: 20),
                        _buildGrantAccessCard(l10n),
                        const SizedBox(height: 24),
                        _buildManageAccessSection(l10n),
                      ] else ...[
                        _buildAccessRequestView(l10n),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 60, 20, 30),
      decoration: const BoxDecoration(
        color: AppColors.kTopBg,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Tooltip(
            message: l10n.commonBack,
            child: Semantics(
              button: true,
              label: l10n.commonBack,
              child: GestureDetector(
                onTap: () => Navigator.pop(context),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: const BoxDecoration(
                    color: Color(0xFF769E93),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.arrow_back,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.accessTitle,
                  style: const TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF2C4E4E),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  l10n.accessSubtitle,
                  style: const TextStyle(
                    color: AppColors.textGrey,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabToggle(dynamic l10n) {
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: const Color(0xFFE2E2E2),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(
        children: [
          _ToggleItem(
            label: l10n.accessManageTab,
            isSelected: _selectedTab == 0,
            onTap: () => setState(() => _selectedTab = 0),
          ),
          _ToggleItem(
            label: l10n.accessRequestTab,
            isSelected: _selectedTab == 1,
            onTap: () => setState(() => _selectedTab = 1),
          ),
        ],
      ),
    );
  }

  Widget _buildSecurityBanner(dynamic l10n) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F6F4),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFD2E4DD)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFE8F4F0),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.shield_outlined,
              color: AppColors.primaryTeal,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.accessSecurityShieldBadge,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: Color(0xFF2C4E4E),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  l10n.accessEnforcedSecurity,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textGrey,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _formatDataShared(dynamic l10n, List<String> data) {
    if (data.isEmpty) return l10n.accessFullProfile;
    return data.map((d) {
      if (d == "Only Health Timeline") return l10n.accessHealthTimelineOnly;
      if (d == "Only Medical Records") return l10n.accessMedicalRecordsOnly;
      if (d == "Only Profile Page") return l10n.accessProfilePageOnly;
      return d;
    }).join(", ");
  }

  Widget _buildGrantAccessCard(dynamic l10n) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.kTopBg.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.black.withValues(alpha: 0.05)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.accessGrantNewTitle,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: Color(0xFF2C4E4E),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            l10n.accessGrantNewSubtitle,
            style: const TextStyle(color: AppColors.textGrey, fontSize: 13),
          ),
          const SizedBox(height: 20),
          AccessExpansionTile(
            icon: Icons.local_hospital_outlined,
            title: _selectedHospital == "Select Hospital"
                ? l10n.accessSelectHospital
                : _selectedHospital,
            subtitle: l10n.accessChooseHospitalSubtitle,
            isExpanded: _expandedIndex == 0,
            onTap: () =>
                setState(() => _expandedIndex = _expandedIndex == 0 ? null : 0),
            expandedContent: _buildHospitalDropdown(),
          ),
          AccessExpansionTile(
            icon: Icons.access_time_rounded,
            title: l10n.accessDurationTitle,
            subtitle: _selectedDuration == "Permanent Access"
                ? l10n.accessPermanent
                : _selectedDuration,
            isExpanded: _expandedIndex == 1,
            onTap: () =>
                setState(() => _expandedIndex = _expandedIndex == 1 ? null : 1),
            expandedContent: Column(
              children: [
                SelectionPill(
                  label: l10n.accessPermanent,
                  isSelected: _selectedDuration == "Permanent Access",
                  onTap: () => setState(() {
                    _selectedDuration = "Permanent Access";
                    _expandedIndex = null;
                  }),
                ),
                SelectionPill(
                  label: l10n.accessUntilDay,
                  isSelected: _selectedDuration != "Permanent Access",
                  onTap: () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: DateTime.now(),
                      firstDate: DateTime.now(),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                    );
                    if (date != null) {
                      setState(() {
                        _selectedDuration =
                            "${date.day}/${date.month}/${date.year}";
                        _expandedIndex = null;
                      });
                    }
                  },
                ),
              ],
            ),
          ),
          AccessExpansionTile(
            icon: Icons.folder_shared_outlined,
            title: l10n.accessDataToShare,
            subtitle: _formatDataShared(l10n, _selectedData),
            isExpanded: _expandedIndex == 2,
            onTap: () =>
                setState(() => _expandedIndex = _expandedIndex == 2 ? null : 2),
            expandedContent: Column(
              children: [
                SelectionPill(
                  label: l10n.accessFullProfile,
                  isSelected: _selectedData.isEmpty,
                  onTap: () => setState(() => _selectedData.clear()),
                ),
                SelectionPill(
                  label: l10n.accessHealthTimelineOnly,
                  isSelected: _selectedData.contains("Only Health Timeline"),
                  onTap: () => setState(() {
                    _selectedData.contains("Only Health Timeline")
                        ? _selectedData.remove("Only Health Timeline")
                        : _selectedData.add("Only Health Timeline");
                  }),
                ),
                SelectionPill(
                  label: l10n.accessMedicalRecordsOnly,
                  isSelected: _selectedData.contains("Only Medical Records"),
                  onTap: () => setState(() {
                    _selectedData.contains("Only Medical Records")
                        ? _selectedData.remove("Only Medical Records")
                        : _selectedData.add("Only Medical Records");
                  }),
                ),
                SelectionPill(
                  label: l10n.accessProfilePageOnly,
                  isSelected: _selectedData.contains("Only Profile Page"),
                  onTap: () => setState(() {
                    _selectedData.contains("Only Profile Page")
                        ? _selectedData.remove("Only Profile Page")
                        : _selectedData.add("Only Profile Page");
                  }),
                ),
              ],
            ),
          ),
          AccessExpansionTile(
            icon: Icons.admin_panel_settings_outlined,
            title: l10n.accessTypeTitle,
            subtitle: _selectedType == "Edit & View"
                ? l10n.accessEditAndView
                : l10n.accessViewOnly,
            isExpanded: _expandedIndex == 3,
            onTap: () =>
                setState(() => _expandedIndex = _expandedIndex == 3 ? null : 3),
            isLast: true,
            expandedContent: Column(
              children: [
                SelectionPill(
                  label: l10n.accessViewOnly,
                  isSelected: _selectedType == "View Only",
                  onTap: () => setState(() {
                    _selectedType = "View Only";
                    _expandedIndex = null;
                  }),
                ),
                SelectionPill(
                  label: l10n.accessEditAndView,
                  isSelected: _selectedType == "Edit & View",
                  onTap: () => setState(() {
                    _selectedType = "Edit & View";
                    _expandedIndex = null;
                  }),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: ElevatedButton(
              onPressed: _isGranting ? null : () => _handleGrantAccess(l10n),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.kPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                elevation: 0,
              ),
              child: _isGranting
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      l10n.accessReviewAndGrant,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _handleGrantAccess(dynamic l10n) async {
    setState(() => _isGranting = true);
    final hospitalName = _selectedHospital == "Select Hospital"
        ? "Caregiver"
        : _selectedHospital;

    final List<String> scopes = [];
    if (_selectedData.isEmpty || _selectedData.contains("Only Profile Page")) {
      scopes.add("full_profile");
    }
    if (_selectedData.contains("Only Health Timeline")) {
      scopes.add("health_timeline");
    }
    if (_selectedData.contains("Only Medical Records")) {
      scopes.add("medical_records");
    }
    if (scopes.isEmpty) {
      scopes.add("medical_records");
    }

    final result = await ProfileController.instance.inviteCaregiver(
      email: "${hospitalName.toLowerCase().replaceAll(' ', '')}@example.com",
      name: hospitalName,
      scopes: scopes,
      accessType: _selectedType == "Edit & View" ? "view_and_edit" : "view_only",
      purpose: "Delegated caregiver access",
    );

    if (!mounted) return;
    setState(() {
      _isGranting = false;
      _selectedHospital = "Select Hospital";
      _sessionHospitals.insert(0, {
        "name": hospitalName,
        "type": _selectedType,
        "data": _selectedData.isEmpty
            ? "Full Profile"
            : _selectedData.join(", "),
        "expiry": _selectedDuration == "Permanent Access"
            ? "Never"
            : _selectedDuration,
      });
      _expandedIndex = null;
    });

    if (result.isSuccess) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n.accessGrantedSuccess),
          backgroundColor: AppColors.navyGreen,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            l10n.accessFailedToGrant(
              result.failureOrNull?.message ?? 'Grant failed',
            ),
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  Widget _buildHospitalDropdown() {
    final hospitals = [
      {"name": "Apollo Hospitals", "location": "Navrangpura, Ahmedabad"},
      {"name": "Zydus Hospital", "location": "Sola Road, Ahmedabad"},
    ];
    return Column(
      children: hospitals
          .map(
            (h) => Material(
              color: Colors.transparent,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  h['name']!,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF2C4E4E),
                  ),
                ),
                subtitle: Text(
                  h['location']!,
                  style: const TextStyle(fontSize: 12),
                ),
                trailing: const Icon(
                  Icons.add_circle_outline,
                  color: AppColors.kPrimary,
                ),
                onTap: () => setState(() {
                  _selectedHospital = h['name']!;
                  _expandedIndex = null;
                }),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _buildManageAccessSection(dynamic l10n) {
    final grant = ProfileController.instance.caregiverGrant;
    final hasActiveGrant = grant != null && grant.status != 'revoked';
    final hasSessionGrants = _sessionHospitals.isNotEmpty;
    final isNarrow = MediaQuery.of(context).size.width < 360;

    return Container(
      padding: EdgeInsets.all(isNarrow ? 12.0 : 20.0),
      decoration: BoxDecoration(
        color: AppColors.kTopBg.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.black.withValues(alpha: 0.05)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.accessActiveHospitals,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF2C4E4E),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l10n.accessActiveHospitalsSubtitle,
                      style: const TextStyle(
                        color: AppColors.textGrey,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          if (!hasActiveGrant && !hasSessionGrants)
            _buildEmptyState(l10n)
          else ...[
            if (hasActiveGrant)
              _buildStructuredGrantCard(grant, l10n),
            ..._sessionHospitals
                .where((h) => grant == null || h['name'] != grant.granteeName)
                .map((hospital) => _buildSessionHospitalCard(hospital, l10n)),
          ],
        ],
      ),
    );
  }

  Widget _buildEmptyState(dynamic l10n) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: AppColors.primaryTeal.withValues(alpha: 0.15),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: const BoxDecoration(
              color: Color(0xFFE8F4F0),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.verified_user_outlined,
              color: AppColors.primaryTeal,
              size: 30,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            l10n.accessPrivacyHeadline,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: Color(0xFF2C4E4E),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            l10n.accessEmptyStateDesc,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13,
              color: AppColors.textGrey,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F6F4),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFD2E4DD)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.lock_outline,
                  size: 14,
                  color: AppColors.primaryTeal,
                ),
                const SizedBox(width: 6),
                Text(
                  l10n.accessNoActiveSessions,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primaryTeal,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStructuredGrantCard(CareAccessGrant grant, dynamic l10n) {
    final patientName = ProfileController.instance.activeProfileName;
    final isNarrow = MediaQuery.of(context).size.width < 360;

    final isHospital = grant.granteeName.toLowerCase().contains('hospital') ||
        grant.granteeName.toLowerCase().contains('clinic');
    final roleBadge = isHospital
        ? l10n.accessHealthcareProvider
        : l10n.accessDelegatedCaregiver;

    final isPermanent = grant.expiresAt.difference(grant.createdAt).inDays > 3650;
    final expiryText = isPermanent
        ? l10n.accessPermanent
        : "${grant.expiresAt.day}/${grant.expiresAt.month}/${grant.expiresAt.year}";

    final accessTypeText = grant.canEdit()
        ? l10n.accessEditAndView
        : l10n.accessViewOnly;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.black.withValues(alpha: 0.05)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Padding(
        padding: EdgeInsets.all(isNarrow ? 12.0 : 16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Row: Grantee identity, patient attribution & status
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE8F4F0),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    isHospital ? Icons.business : Icons.person_outline,
                    color: const Color(0xFF2C4E4E),
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        grant.granteeName,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: Color(0xFF2C4E4E),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 4,
                        runSpacing: 2,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF1F6F4),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              roleBadge,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primaryTeal,
                              ),
                            ),
                          ),
                          Text(
                            l10n.accessSharedForPatient(patientName),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.textGrey,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                AccessStatusBadge(status: grant.status),
              ],
            ),
            const SizedBox(height: 14),
            // Permission Chips
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                PermissionChip(
                  label: l10n.accessScopeMedicalRecords,
                  icon: Icons.description_outlined,
                  isAllowed: grant.hasScope('medical_records'),
                ),
                PermissionChip(
                  label: l10n.accessScopeTimeline,
                  icon: Icons.timeline_outlined,
                  isAllowed: grant.hasScope('health_timeline'),
                ),
                PermissionChip(
                  label: l10n.accessScopeMedications,
                  icon: Icons.medication_outlined,
                  isAllowed: grant.hasScope('medications'),
                ),
                PermissionChip(
                  label: l10n.accessScopeProfile,
                  icon: Icons.person_outline,
                  isAllowed: grant.hasScope('full_profile'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // Metadata: Level & Duration
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 4,
                children: [
                  const Icon(
                    Icons.lock_clock_outlined,
                    size: 14,
                    color: Color(0xFF64748B),
                  ),
                  Text(
                    accessTypeText,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF334155),
                    ),
                  ),
                  const Text(
                    "•",
                    style: TextStyle(color: Color(0xFF94A3B8)),
                  ),
                  Text(
                    expiryText,
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            // Actions: Details, Edit & Revoke
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF2C4E4E),
                      side: const BorderSide(color: Color(0xFFCBDCD5)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    icon: const Icon(Icons.info_outline, size: 16),
                    label: Text(
                      l10n.accessDetailsViewAction,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => HospitalDetailsScreen(
                          grant: grant,
                          hospitalName: grant.granteeName,
                          accessType: grant.accessType,
                          dataShared: grant.scopes.join(", "),
                          expiry: expiryText,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: l10n.accessEditPermissions,
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFFF1F6F4),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(
                    Icons.edit_outlined,
                    size: 18,
                    color: AppColors.primaryTeal,
                  ),
                  onPressed: () => _showEditPermissionsSheet(grant, l10n),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: l10n.accessRevokeAction,
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFFFDF2F2),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(
                    Icons.cancel_outlined,
                    size: 18,
                    color: Colors.redAccent,
                  ),
                  onPressed: () => _confirmRevokeGrant(grant, l10n),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSessionHospitalCard(Map<String, String> hospital, dynamic l10n) {
    final patientName = ProfileController.instance.activeProfileName;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.black.withValues(alpha: 0.05)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE8F4F0),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.business,
                    color: Color(0xFF2C4E4E),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        hospital['name']!,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: Color(0xFF2C4E4E),
                        ),
                      ),
                      Text(
                        l10n.accessSharedForPatient(patientName),
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textGrey,
                        ),
                      ),
                    ],
                  ),
                ),
                const AccessStatusBadge(status: 'active'),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                "${hospital['data']} • ${hospital['type']} • ${hospital['expiry'] ?? 'Never'}",
                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF2C4E4E),
                      side: const BorderSide(color: Color(0xFFCBDCD5)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => HospitalDetailsScreen(
                          hospitalName: hospital['name']!,
                          accessType: hospital['type']!,
                          dataShared: hospital['data']!,
                          expiry: hospital['expiry'] ?? "Never",
                        ),
                      ),
                    ),
                    child: Text(
                      l10n.accessDetailsViewAction,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: l10n.accessRevokeAction,
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFFFDF2F2),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(
                    Icons.cancel_outlined,
                    size: 18,
                    color: Colors.redAccent,
                  ),
                  onPressed: () => _confirmRevokeHospital(hospital, l10n),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showEditPermissionsSheet(CareAccessGrant grant, dynamic l10n) {
    final Set<String> selectedScopes = Set<String>.from(grant.scopes);
    bool isSaving = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          return Material(
            color: Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                24,
                20,
                24,
                MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.black12,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        l10n.accessEditPermissions,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF2C4E4E),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(sheetContext),
                    ),
                  ],
                ),
                Text(
                  grant.granteeName,
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textGrey,
                  ),
                ),
                const SizedBox(height: 16),
                ...[
                  {
                    'scope': 'medical_records',
                    'label': l10n.accessScopeMedicalRecords,
                    'icon': Icons.description_outlined,
                  },
                  {
                    'scope': 'health_timeline',
                    'label': l10n.accessScopeTimeline,
                    'icon': Icons.timeline_outlined,
                  },
                  {
                    'scope': 'medications',
                    'label': l10n.accessScopeMedications,
                    'icon': Icons.medication_outlined,
                  },
                  {
                    'scope': 'full_profile',
                    'label': l10n.accessScopeProfile,
                    'icon': Icons.person_outline,
                  },
                ].map((item) {
                  final scope = item['scope'] as String;
                  final label = item['label'] as String;
                  final icon = item['icon'] as IconData;
                  final isChecked = selectedScopes.contains(scope);
                  return CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    activeColor: AppColors.primaryTeal,
                    secondary: Icon(icon, color: AppColors.primaryTeal, size: 20),
                    title: Text(
                      label,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                        color: Color(0xFF2C4E4E),
                      ),
                    ),
                    value: isChecked,
                    onChanged: (val) {
                      setSheetState(() {
                        if (val == true) {
                          selectedScopes.add(scope);
                        } else {
                          selectedScopes.remove(scope);
                        }
                      });
                    },
                  );
                }),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.kPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    onPressed: isSaving
                        ? null
                        : () async {
                            setSheetState(() => isSaving = true);
                            final res = await ProfileController.instance
                                .updateCaregiverScopes(
                              grant.id,
                              selectedScopes.toList(),
                            );
                            if (!context.mounted) return;
                            Navigator.pop(sheetContext);
                            if (res.isSuccess) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(l10n.accessPermissionsUpdated),
                                  backgroundColor: AppColors.navyGreen,
                                ),
                              );
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    l10n.accessFailedToUpdate(
                                      res.failureOrNull?.message ?? 'Update failed',
                                    ),
                                  ),
                                  backgroundColor: Colors.redAccent,
                                ),
                              );
                            }
                          },
                    child: isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            l10n.accessSavePermissions,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
      ),
    );
  }

  void _confirmRevokeGrant(CareAccessGrant grant, dynamic l10n) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.accessRevokeTitle),
        content: Text(
          l10n.accessRevokeConfirmMessage(grant.granteeName),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.commonCancel),
          ),
          TextButton(
            onPressed: () async {
              final res = await ProfileController.instance.revokeCaregiver(grant.id);
              if (!mounted) return;
              setState(() {
                _sessionHospitals.removeWhere((h) => h['name'] == grant.granteeName);
              });
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
              if (res.isSuccess) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(l10n.accessRevokedSnackbar(grant.granteeName)),
                    backgroundColor: AppColors.navyGreen,
                  ),
                );
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      l10n.accessFailedToRevoke(
                        res.failureOrNull?.message ?? 'Revoke failed',
                      ),
                    ),
                    backgroundColor: Colors.redAccent,
                  ),
                );
              }
            },
            child: Text(
              l10n.accessRevokeConfirm,
              style: const TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );
  }

  void _confirmRevokeHospital(Map<String, String> hospital, dynamic l10n) {
    final name = hospital['name'] ?? 'Healthcare Provider';
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.accessRevokeTitle),
        content: Text(
          l10n.accessRevokeConfirmMessage(name),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.commonCancel),
          ),
          TextButton(
            onPressed: () async {
              final grant = ProfileController.instance.caregiverGrant;
              if (grant != null && grant.granteeName == name) {
                await ProfileController.instance.revokeCaregiver(grant.id);
              }
              if (!mounted) return;
              setState(() {
                _sessionHospitals.remove(hospital);
              });
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(l10n.accessRevokedSnackbar(name)),
                  backgroundColor: AppColors.navyGreen,
                ),
              );
            },
            child: Text(
              l10n.accessRevokeConfirm,
              style: const TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );
  }

  // --- ACCESS REQUEST TAB METHODS ---

  Widget _buildAccessRequestView(dynamic l10n) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.kTopBg.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.black.withValues(alpha: 0.05)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.accessHospitalRequestTitle,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: Color(0xFF2C4E4E),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            l10n.accessHospitalRequestSubtitle,
            style: const TextStyle(color: AppColors.textGrey, fontSize: 13),
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFD2E4DD)),
            ),
            child: Column(
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: const BoxDecoration(
                    color: Color(0xFFE8F4F0),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.verified_user_outlined,
                    color: AppColors.primaryTeal,
                    size: 32,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  l10n.accessClinicianComingSoon,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF2C4E4E),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  l10n.accessClinicianNotice,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textGrey,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F6F4),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFD2E4DD)),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.security,
                        size: 16,
                        color: AppColors.primaryTeal,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l10n.accessEnforcedSecurity,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppColors.primaryTeal,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF7CB9A8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                      elevation: 0,
                    ),
                    onPressed: () => setState(() => _selectedTab = 0),
                    child: Text(
                      l10n.accessGoToManage,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ToggleItem extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  const _ToggleItem({
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: isSelected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(25),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.1),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : null,
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                color: isSelected ? Colors.black : Colors.black54,
                fontSize: 16,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
