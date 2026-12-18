import 'package:flutter/material.dart';
import 'package:nuroved_patient/core/localization/app_localizations_extension.dart';
import 'package:nuroved_patient/core/models/care_access_grant.dart';
import 'package:nuroved_patient/core/theme/app_colors.dart';
import '../../profile/controllers/profile_controller.dart';
import '../widgets/access_widgets.dart';

class HospitalDetailsScreen extends StatefulWidget {
  final String hospitalName;
  final String accessType;
  final String dataShared;
  final String expiry;
  final CareAccessGrant? grant;

  const HospitalDetailsScreen({
    super.key,
    required this.hospitalName,
    required this.accessType,
    required this.dataShared,
    required this.expiry,
    this.grant,
  });

  @override
  State<HospitalDetailsScreen> createState() => _HospitalDetailsScreenState();
}

class _HospitalDetailsScreenState extends State<HospitalDetailsScreen> {
  late CareAccessGrant? _grant;
  late List<String> _currentScopes;
  late String _accessType;
  bool _isRevoking = false;

  @override
  void initState() {
    super.initState();
    _grant = widget.grant ?? ProfileController.instance.caregiverGrant;
    _accessType = _grant?.accessType ?? widget.accessType;

    if (_grant != null && _grant!.scopes.isNotEmpty) {
      _currentScopes = List<String>.from(_grant!.scopes);
    } else {
      _currentScopes = _parseScopesFromDataShared(widget.dataShared);
    }
  }

  List<String> _parseScopesFromDataShared(String dataShared) {
    final lower = dataShared.toLowerCase();
    if (lower.contains('full profile') || lower.isEmpty) {
      return ['full_profile', 'medical_records', 'health_timeline', 'medications'];
    }
    final List<String> scopes = [];
    if (lower.contains('timeline')) scopes.add('health_timeline');
    if (lower.contains('records')) scopes.add('medical_records');
    if (lower.contains('medication')) scopes.add('medications');
    if (scopes.isEmpty) scopes.add('medical_records');
    return scopes;
  }

  bool _hasScope(String scope) {
    if (_currentScopes.contains('full_profile')) return true;
    return _currentScopes.contains(scope);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final patientName = ProfileController.instance.profile.name.isNotEmpty
        ? ProfileController.instance.profile.name
        : 'Patient';

    final isRevoked = _grant?.status == 'revoked';

    return Scaffold(
      backgroundColor: AppColors.kMainBg,
      body: Column(
        children: [
          _buildHeader(context),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
              child: Column(
                children: [
                  _buildSummaryCard(l10n, patientName, isRevoked),
                  const SizedBox(height: 20),
                  _buildPermissionsCard(l10n, isRevoked),
                  const SizedBox(height: 20),
                  _buildAuditLog(l10n),
                  const SizedBox(height: 24),
                  if (!isRevoked)
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.redAccent,
                          side: const BorderSide(color: Colors.redAccent),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        icon: _isRevoking
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.redAccent,
                                ),
                              )
                            : const Icon(Icons.cancel_outlined),
                        label: Text(
                          l10n.accessRevokeAction,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        onPressed: _isRevoking ? null : () => _confirmRevoke(l10n),
                      ),
                    ),
                  const SizedBox(height: 40),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 60, 20, 24),
      decoration: const BoxDecoration(
        color: AppColors.kTopBg,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(36)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Tooltip(
            message: context.l10n.commonBack,
            child: Semantics(
              button: true,
              label: context.l10n.commonBack,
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
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.hospitalName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF2C4E4E),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  context.l10n.accessHospitalDetailsTitle,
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

  Widget _buildSummaryCard(dynamic l10n, String patientName, bool isRevoked) {
    final status = isRevoked ? 'revoked' : (_grant?.status ?? 'active');

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.black.withValues(alpha: 0.05)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F4F0),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(
                  Icons.local_hospital_rounded,
                  color: AppColors.primaryTeal,
                  size: 28,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.hospitalName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                        color: Color(0xFF2C4E4E),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l10n.accessHealthcareProvider,
                      style: const TextStyle(
                        color: AppColors.textGrey,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              AccessStatusBadge(status: status),
            ],
          ),
          const Divider(height: 28, color: Color(0xFFF1F5F9)),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.accessSharedForPatient(patientName),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF334155),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _accessType == 'view_and_edit'
                        ? l10n.accessEditAndView
                        : l10n.accessViewOnly,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.primaryTeal,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    l10n.hospitalDetailsExpiringIn,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.textGrey,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.expiry == 'Never'
                        ? l10n.accessExpiryNever
                        : widget.expiry,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF2C4E4E),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionsCard(dynamic l10n, bool isRevoked) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.black.withValues(alpha: 0.05)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                l10n.accessPermissions,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF2C4E4E),
                ),
              ),
              if (!isRevoked && _grant != null)
                TextButton.icon(
                  onPressed: () => _openEditPermissionsSheet(context, l10n),
                  icon: const Icon(Icons.tune_rounded, size: 16, color: AppColors.primaryTeal),
                  label: Text(
                    l10n.accessEditPermissions,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: AppColors.primaryTeal,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          _buildPermissionRow(
            icon: Icons.article_outlined,
            title: l10n.accessScopeMedicalRecords,
            isAllowed: !isRevoked && _hasScope('medical_records'),
            l10n: l10n,
          ),
          _buildPermissionRow(
            icon: Icons.timeline_rounded,
            title: l10n.accessScopeTimeline,
            isAllowed: !isRevoked && _hasScope('health_timeline'),
            l10n: l10n,
          ),
          _buildPermissionRow(
            icon: Icons.medication_outlined,
            title: l10n.accessScopeMedications,
            isAllowed: !isRevoked && _hasScope('medications'),
            l10n: l10n,
          ),
          _buildPermissionRow(
            icon: Icons.badge_outlined,
            title: l10n.accessScopeProfile,
            isAllowed: !isRevoked && _hasScope('full_profile'),
            isLast: true,
            l10n: l10n,
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionRow({
    required IconData icon,
    required String title,
    required bool isAllowed,
    required dynamic l10n,
    bool isLast = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: isLast
            ? null
            : const Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 20,
            color: isAllowed ? AppColors.primaryTeal : const Color(0xFF94A3B8),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: isAllowed ? const Color(0xFF1E293B) : const Color(0xFF94A3B8),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: isAllowed ? const Color(0xFFE8F4F0) : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              isAllowed ? l10n.accessAllowed : l10n.accessRestricted,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: isAllowed ? AppColors.primaryTeal : const Color(0xFF64748B),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAuditLog(dynamic l10n) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.black.withValues(alpha: 0.05)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.hospitalDetailsActivityLog,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: Color(0xFF2C4E4E),
            ),
          ),
          Text(
            l10n.hospitalDetailsRecentActions,
            style: const TextStyle(color: AppColors.textGrey, fontSize: 12),
          ),
          const SizedBox(height: 16),
          _buildTimelineItem(
            icon: Icons.article_outlined,
            title: l10n.hospitalDetailsViewedRecord,
            subtitle: l10n.hospitalDetailsActionSubtitle(widget.hospitalName, "Today, 10:30"),
            isFirst: true,
          ),
          _buildTimelineItem(
            icon: Icons.article_outlined,
            title: l10n.hospitalDetailsAddedRecord,
            subtitle: l10n.hospitalDetailsActionSubtitle(widget.hospitalName, "Today, 9:10"),
          ),
          _buildTimelineItem(
            icon: Icons.calendar_today_outlined,
            title: l10n.hospitalDetailsAddedVisits,
            subtitle: l10n.hospitalDetailsActionSubtitle(widget.hospitalName, "Yesterday, 10:30"),
            isLast: true,
          ),
        ],
      ),
    );
  }

  Widget _buildTimelineItem({
    required IconData icon,
    required String title,
    required String subtitle,
    bool isFirst = false,
    bool isLast = false,
  }) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: const BoxDecoration(
                  color: AppColors.primaryTeal,
                  shape: BoxShape.circle,
                ),
              ),
              if (!isLast)
                Expanded(
                  child: Container(
                    width: 2,
                    color: const Color(0xFFCBDCD5),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE8F4F0),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, color: AppColors.primaryTeal, size: 18),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            color: Color(0xFF2C4E4E),
                          ),
                        ),
                        Text(
                          subtitle,
                          style: const TextStyle(
                            color: AppColors.textGrey,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openEditPermissionsSheet(BuildContext context, dynamic l10n) {
    final Set<String> draftScopes = Set<String>.from(_currentScopes);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (bCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          return Container(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 36),
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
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
                      color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  l10n.accessEditPermissions,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF2C4E4E),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  l10n.accessDataToShare,
                  style: const TextStyle(color: AppColors.textGrey, fontSize: 13),
                ),
                const SizedBox(height: 16),
                _buildToggleRow(
                  label: l10n.accessScopeMedicalRecords,
                  isSelected: draftScopes.contains('medical_records'),
                  onChanged: (val) {
                    setSheetState(() {
                      val ? draftScopes.add('medical_records') : draftScopes.remove('medical_records');
                    });
                  },
                ),
                _buildToggleRow(
                  label: l10n.accessScopeTimeline,
                  isSelected: draftScopes.contains('health_timeline'),
                  onChanged: (val) {
                    setSheetState(() {
                      val ? draftScopes.add('health_timeline') : draftScopes.remove('health_timeline');
                    });
                  },
                ),
                _buildToggleRow(
                  label: l10n.accessScopeMedications,
                  isSelected: draftScopes.contains('medications'),
                  onChanged: (val) {
                    setSheetState(() {
                      val ? draftScopes.add('medications') : draftScopes.remove('medications');
                    });
                  },
                ),
                _buildToggleRow(
                  label: l10n.accessScopeProfile,
                  isSelected: draftScopes.contains('full_profile'),
                  onChanged: (val) {
                    setSheetState(() {
                      val ? draftScopes.add('full_profile') : draftScopes.remove('full_profile');
                    });
                  },
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryTeal,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                      elevation: 0,
                    ),
                    onPressed: draftScopes.isEmpty
                        ? null
                        : () async {
                            final grantId = _grant?.id;
                            if (grantId != null) {
                              final updateRes = await ProfileController.instance
                                  .updateCaregiverScopes(grantId, draftScopes.toList());
                              if (updateRes.isSuccess) {
                                setState(() {
                                  _currentScopes = draftScopes.toList();
                                  _grant = updateRes.dataOrNull;
                                });
                                if (!bCtx.mounted) return;
                                Navigator.pop(bCtx);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(l10n.accessPermissionsUpdated)),
                                );
                              } else {
                                if (!bCtx.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      l10n.accessFailedToUpdate(
                                        updateRes.failureOrNull?.message ?? 'Unknown error',
                                      ),
                                    ),
                                    backgroundColor: Colors.redAccent,
                                  ),
                                );
                              }
                            } else {
                              setState(() {
                                _currentScopes = draftScopes.toList();
                              });
                              Navigator.pop(bCtx);
                            }
                          },
                    child: Text(
                      l10n.accessSavePermissions,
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
        },
      ),
    );
  }

  Widget _buildToggleRow({
    required String label,
    required bool isSelected,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      title: Text(
        label,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: Color(0xFF2C4E4E),
        ),
      ),
      value: isSelected,
      activeThumbColor: AppColors.primaryTeal,
      onChanged: onChanged,
    );
  }

  void _confirmRevoke(dynamic l10n) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(l10n.accessRevokeTitle),
        content: Text(
          l10n.accessRevokeConfirmMessage(widget.hospitalName),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.commonCancel),
          ),
          TextButton(
            onPressed: () async {
              setState(() => _isRevoking = true);
              Navigator.pop(ctx);

              final grantId = _grant?.id;
              if (grantId != null) {
                final result = await ProfileController.instance.revokeCaregiver(grantId);
                if (!mounted) return;
                setState(() => _isRevoking = false);

                if (result.isSuccess) {
                  setState(() {
                    _grant = _grant?.copyWith(
                      status: 'revoked',
                      revokedAt: DateTime.now(),
                    );
                  });
                  if (!mounted) return;
                  Navigator.pop(context, true);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(l10n.accessRevokedSnackbar(widget.hospitalName)),
                      backgroundColor: AppColors.primaryTeal,
                    ),
                  );
                } else {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        l10n.accessFailedToRevoke(
                          result.failureOrNull?.message ?? 'Revoke failed',
                        ),
                      ),
                      backgroundColor: Colors.redAccent,
                    ),
                  );
                }
              } else {
                setState(() => _isRevoking = false);
                Navigator.pop(context, true);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(l10n.accessRevokedSnackbar(widget.hospitalName)),
                  ),
                );
              }
            },
            child: Text(
              l10n.accessRevokeConfirm,
              style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}
