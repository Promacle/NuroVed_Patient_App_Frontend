import 'package:flutter/material.dart';
import '../../../../core/localization/app_localizations_extension.dart';
import '../../../../core/models/family_connection_request.dart';
import '../../../../core/models/family_member.dart';
import '../../../../core/theme/app_colors.dart';
import '../../profile/controllers/profile_controller.dart';
import '../controllers/family_controller.dart';
import '../widgets/family_care_qr_card.dart';
import '../widgets/family_care_qr_scanner_view.dart';
import '../widgets/find_by_user_id_view.dart';
import '../widgets/reciprocal_consent_sheet.dart';

/// Redesigned Family Care Connection Screen with 3 segmented views:
/// 1. Connections (My Family)
/// 2. Requests (Incoming & Sent with mutual consent)
/// 3. Connect Hub (Find by NuroVed ID & QR Code)
class FamilyProfilesScreen extends StatefulWidget {
  final int initialTabIndex;

  const FamilyProfilesScreen({super.key, this.initialTabIndex = 0});

  @override
  State<FamilyProfilesScreen> createState() => _FamilyProfilesScreenState();
}

class _FamilyProfilesScreenState extends State<FamilyProfilesScreen>
    with SingleTickerProviderStateMixin {
  final FamilyController _controller = FamilyController();
  late TabController _tabController;
  int _qrSubTab = 0; // 0: My QR, 1: Scan QR
  int _connectSubTab = 0; // 0: By ID, 1: QR Code

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 2),
    );
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        setState(() {});
      }
    });
    // Load initial connection requests
    _controller.loadConnectionRequests();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ProfileController.instance,
      builder: (context, _) {
        final profileCtrl = ProfileController.instance;
        final primaryProfile = profileCtrl.profile;
        final connectedMembers = _controller.typedMembers;
        final incomingRequests = _controller.incomingRequests;
        final outgoingRequests = _controller.outgoingRequests;
        final pendingCount = _controller.pendingIncomingCount;

        return Scaffold(
          backgroundColor: const Color(0xFFF8FAFC),
          body: Column(
            children: [
              _buildHeader(context, pendingCount),
              _buildTabBar(context, pendingCount, connectedMembers.length),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildConnectionsTab(
                      context,
                      primaryProfile,
                      connectedMembers,
                      profileCtrl.activeSubjectId,
                    ),
                    _buildRequestsTab(
                      context,
                      incomingRequests,
                      outgoingRequests,
                    ),
                    _buildConnectHubTab(
                      context,
                      primaryProfile.name,
                      primaryProfile.nurovedId,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // --- HEADER & TABS ---

  Widget _buildHeader(BuildContext context, int pendingCount) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 50, 20, 20),
      decoration: const BoxDecoration(
        color: AppColors.mintBackground,
        borderRadius: BorderRadius.only(
          bottomLeft: Radius.circular(32),
          bottomRight: Radius.circular(32),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Semantics(
                button: true,
                label: context.l10n.commonBack,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.pop(context),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: const BoxDecoration(
                          color: AppColors.sageGreen,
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
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  context.l10n.familyCareConnectionTitle,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF2C4E4E),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.only(left: 46),
            child: Text(
              context.l10n.familyCareConnectionSubtitle,
              style: const TextStyle(
                color: Color(0xFF5A6A6A),
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabBar(BuildContext context, int pendingCount, int connectionsCount) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildSegmentItem(
              index: 0,
              label: context.l10n.familyTabConnections,
              badgeCount: connectionsCount,
              badgeColor: const Color(0xFFE2E8F0),
              badgeTextColor: const Color(0xFF2C4E4E),
            ),
          ),
          Expanded(
            child: _buildSegmentItem(
              index: 1,
              label: context.l10n.familyTabRequests,
              badgeCount: pendingCount,
              badgeColor: Colors.redAccent,
              badgeTextColor: Colors.white,
            ),
          ),
          Expanded(
            child: _buildSegmentItem(
              index: 2,
              label: context.l10n.familyTabConnect,
              badgeCount: 0,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentItem({
    required int index,
    required String label,
    required int badgeCount,
    Color? badgeColor,
    Color? badgeTextColor,
  }) {
    final isSelected = _tabController.index == index;

    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          _tabController.animateTo(index);
          setState(() {});
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          decoration: BoxDecoration(
            color: isSelected ? AppColors.primaryTeal : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                    color: isSelected ? Colors.white : const Color(0xFF5A6A6A),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (badgeCount > 0) ...[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? Colors.white.withValues(alpha: 0.25)
                        : (badgeColor ?? const Color(0xFFE2E8F0)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$badgeCount',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: isSelected
                          ? Colors.white
                          : (badgeTextColor ?? const Color(0xFF2C4E4E)),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // --- TAB 1: CONNECTIONS (MY FAMILY) ---

  Widget _buildConnectionsTab(
    BuildContext context,
    dynamic primaryProfile,
    List<dynamic> connectedMembers,
    String activeSubjectId,
  ) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      children: [
        // Primary Account Card (Self)
        _buildPrimaryAccountCard(context, primaryProfile, activeSubjectId),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Text(
              context.l10n.familyConnectionsHeader,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.bold,
                color: Color(0xFF2C4E4E),
              ),
            ),
            TextButton.icon(
              onPressed: () => _tabController.animateTo(2),
              icon: const Icon(Icons.person_add_alt_1, size: 18),
              label: Text(context.l10n.familyConnectMemberBtn),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.primaryTeal,
                visualDensity: VisualDensity.compact,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (connectedMembers.isEmpty)
          _buildEmptyConnectionsCard(context)
        else
          ...connectedMembers.map((member) {
            final isCurrentActive = member.id == activeSubjectId;
            return _buildConnectedMemberCard(
              context,
              member,
              isCurrentActive,
            );
          }),
        const SizedBox(height: 40),
      ],
    );
  }

  Widget _buildPrimaryAccountCard(
    BuildContext context,
    dynamic profile,
    String activeSubjectId,
  ) {
    final isSelfActive = profile.id == activeSubjectId;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isSelfActive ? AppColors.primaryTeal : const Color(0xFFE2E8F0),
          width: isSelfActive ? 2 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: AppColors.primaryTeal,
            radius: 24,
            child: Text(
              profile.name.isNotEmpty ? profile.name[0].toUpperCase() : 'S',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 18,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      profile.name.isEmpty || profile.name == 'Not provided'
                          ? 'Self'
                          : profile.name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF2C4E4E),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.mintBackground,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        context.l10n.familyPrimaryAccount,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: AppColors.primaryTeal,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  profile.nurovedId,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF5A6A6A),
                    letterSpacing: 0.8,
                  ),
                ),
              ],
            ),
          ),
          if (isSelfActive)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFDCFCE7),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                context.l10n.familyActiveBadge,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF15803D),
                ),
              ),
            )
          else
            TextButton(
              onPressed: () {
                ProfileController.instance.switchSubjectToSelf();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      context.l10n.familySwitchedActiveProfile(profile.name),
                    ),
                  ),
                );
              },
              child: Text(context.l10n.familySelectActiveProfile),
            ),
        ],
      ),
    );
  }

  Widget _buildConnectedMemberCard(
    BuildContext context,
    dynamic member,
    bool isActive,
  ) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isActive ? AppColors.primaryTeal : const Color(0xFFE2E8F0),
          width: isActive ? 1.5 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: AppColors.mintBackground,
                foregroundColor: AppColors.primaryTeal,
                radius: 22,
                child: Text(
                  member.name.isNotEmpty ? member.name[0].toUpperCase() : 'F',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          member.name,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF2C4E4E),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            member.relation,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    if (member is FamilyMember && member.nurovedId != null && member.nurovedId!.isNotEmpty)
                      Wrap(
                        spacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            member.nurovedId!,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.primaryTeal,
                              letterSpacing: 0.8,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDCFCE7),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              context.l10n.familyConnectedAccountBadge,
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF15803D),
                              ),
                            ),
                          ),
                        ],
                      )
                    else
                      Text(
                        'ID: ${member.id.substring(0, member.id.length.clamp(0, 8)).toUpperCase()}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 20, color: Color(0xFF64748B)),
                tooltip: context.l10n.familyDisconnect,
                onPressed: () => _confirmDisconnect(context, member),
              ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert, color: Color(0xFF64748B)),
                onSelected: (action) {
                  if (action == 'switch') {
                    ProfileController.instance.switchSubject(member.id);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          context.l10n.familySwitchedActiveProfile(member.name),
                        ),
                      ),
                    );
                  } else if (action == 'disconnect') {
                    _confirmDisconnect(context, member);
                  }
                },
                itemBuilder: (ctx) => [
                  if (!isActive)
                    PopupMenuItem(
                      value: 'switch',
                      child: Text(context.l10n.familySelectActiveProfile),
                    ),
                  PopupMenuItem(
                    value: 'disconnect',
                    child: Text(
                      context.l10n.familyDisconnect,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (isActive) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFF0FDF4),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Icon(Icons.check_circle, size: 14, color: Color(0xFF16A34A)),
                  const SizedBox(width: 6),
                  Text(
                    context.l10n.familyActiveBadge,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF16A34A),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEmptyConnectionsCard(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: const BoxDecoration(
              color: AppColors.mintBackground,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.people_outline,
              size: 36,
              color: AppColors.primaryTeal,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            context.l10n.familyNoConnectionsTitle,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: Color(0xFF2C4E4E),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            context.l10n.familyNoConnectionsSub,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13,
              color: Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 20),
          ElevatedButton.icon(
            onPressed: () => _tabController.animateTo(2),
            icon: const Icon(Icons.add_link, size: 18),
            label: Text(context.l10n.familyConnectMemberBtn),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryTeal,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _confirmDisconnect(BuildContext context, dynamic member) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.l10n.familyRemoveProfileTitle),
        content: Text(context.l10n.familyRemoveProfileMessage(member.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(context.l10n.commonCancel),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _controller.removeFamilyMemberById(member.id);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    context.l10n.familyRemovedMemberSnackbar(member.name),
                  ),
                  backgroundColor: AppColors.primaryTeal,
                ),
              );
            },
            child: Text(
              context.l10n.commonDelete,
              style: const TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );
  }

  // --- TAB 2: REQUESTS (INCOMING & OUTGOING) ---

  Widget _buildRequestsTab(
    BuildContext context,
    List<FamilyConnectionRequest> incomingRequests,
    List<FamilyConnectionRequest> outgoingRequests,
  ) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      children: [
        // Incoming Requests
        Text(
          context.l10n.familyIncomingRequestsHeader,
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.bold,
            color: Color(0xFF2C4E4E),
          ),
        ),
        const SizedBox(height: 10),
        if (incomingRequests.isEmpty)
          _buildEmptyRequestsNotice(context, context.l10n.familyNoIncomingRequests)
        else
          ...incomingRequests.map((req) => _buildIncomingRequestCard(context, req)),
        const SizedBox(height: 24),
        // Outgoing Requests
        Text(
          context.l10n.familySentRequestsHeader,
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.bold,
            color: Color(0xFF2C4E4E),
          ),
        ),
        const SizedBox(height: 10),
        if (outgoingRequests.isEmpty)
          _buildEmptyRequestsNotice(context, context.l10n.familyNoSentRequests)
        else
          ...outgoingRequests.map((req) => _buildOutgoingRequestCard(context, req)),
        const SizedBox(height: 40),
      ],
    );
  }

  Widget _buildIncomingRequestCard(
    BuildContext context,
    FamilyConnectionRequest req,
  ) {
    final isPending = req.status == ConnectionRequestStatus.pending;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isPending ? AppColors.primaryTeal : const Color(0xFFE2E8F0),
          width: isPending ? 1.5 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: AppColors.primaryTeal,
                radius: 20,
                child: Text(
                  req.senderName.isNotEmpty ? req.senderName[0].toUpperCase() : 'U',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      req.senderName,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF2C4E4E),
                      ),
                    ),
                    Text(
                      req.senderNurovedId,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.primaryTeal,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              _buildStatusBadge(context, req.status),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            context.l10n.familyProposedRelation(req.relation),
            style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
          ),
          if (isPending) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _controller.rejectConnectionRequest(req.id),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      side: const BorderSide(color: Color(0xFFCBD5E1)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(
                      context.l10n.familyDecline,
                      style: const TextStyle(color: Color(0xFF64748B)),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    onPressed: () {
                      showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        backgroundColor: Colors.transparent,
                        builder: (ctx) => ReciprocalConsentSheet(request: req),
                      );
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryTeal,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(context.l10n.familyAccept),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOutgoingRequestCard(
    BuildContext context,
    FamilyConnectionRequest req,
  ) {
    final isPending = req.status == ConnectionRequestStatus.pending;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: const Color(0xFFF1F5F9),
            foregroundColor: const Color(0xFF475569),
            radius: 20,
            child: Text(
              req.recipientName.isNotEmpty ? req.recipientName[0].toUpperCase() : 'U',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.familyRequestTo(req.recipientName),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF2C4E4E),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '${req.recipientNurovedId} • ${req.relation}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _buildStatusBadge(context, req.status),
          if (isPending) ...[
            const SizedBox(width: 4),
            IconButton(
              icon: const Icon(Icons.close, size: 18, color: Colors.redAccent),
              tooltip: context.l10n.familyCancel,
              onPressed: () => _controller.cancelConnectionRequest(req.id),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatusBadge(BuildContext context, ConnectionRequestStatus status) {
    Color bg;
    Color fg;
    String label;

    switch (status) {
      case ConnectionRequestStatus.pending:
        bg = const Color(0xFFFEF3C7);
        fg = const Color(0xFFD97706);
        label = context.l10n.familyStatusPending;
        break;
      case ConnectionRequestStatus.accepted:
        bg = const Color(0xFFDCFCE7);
        fg = const Color(0xFF15803D);
        label = context.l10n.familyStatusAccepted;
        break;
      case ConnectionRequestStatus.rejected:
        bg = const Color(0xFFFEE2E2);
        fg = const Color(0xFFDC2626);
        label = context.l10n.familyStatusRejected;
        break;
      case ConnectionRequestStatus.cancelled:
        bg = const Color(0xFFF1F5F9);
        fg = const Color(0xFF64748B);
        label = context.l10n.familyStatusCancelled;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: fg),
      ),
    );
  }

  Widget _buildEmptyRequestsNotice(BuildContext context, String message) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Center(
        child: Text(
          message,
          style: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
        ),
      ),
    );
  }

  // --- TAB 3: CONNECT HUB ---

  Widget _buildConnectHubTab(
    BuildContext context,
    String userName,
    String nurovedId,
  ) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      children: [
        // Sub-segmented toggle: By ID | QR Code
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: const Color(0xFFE2E8F0),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _connectSubTab = 0),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: _connectSubTab == 0 ? Colors.white : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: _connectSubTab == 0
                          ? [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.05),
                                blurRadius: 4,
                              )
                            ]
                          : null,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.badge_outlined,
                          size: 16,
                          color: _connectSubTab == 0
                              ? AppColors.primaryTeal
                              : const Color(0xFF64748B),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          context.l10n.familyFindByUserIdTab,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: _connectSubTab == 0
                                ? AppColors.primaryTeal
                                : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _connectSubTab = 1),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: _connectSubTab == 1 ? Colors.white : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: _connectSubTab == 1
                          ? [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.05),
                                blurRadius: 4,
                              )
                            ]
                          : null,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.qr_code,
                          size: 16,
                          color: _connectSubTab == 1
                              ? AppColors.primaryTeal
                              : const Color(0xFF64748B),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          context.l10n.familyQrCodeTab,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: _connectSubTab == 1
                                ? AppColors.primaryTeal
                                : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (_connectSubTab == 0)
          const FindByUserIdView()
        else
          _buildQrSection(context, userName, nurovedId),
        const SizedBox(height: 40),
      ],
    );
  }

  Widget _buildQrSection(
    BuildContext context,
    String userName,
    String nurovedId,
  ) {
    return Column(
      children: [
        // Sub-toggle: My QR Code / Scan QR Code
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ChoiceChip(
              label: Text(context.l10n.familyMyQrCode),
              selected: _qrSubTab == 0,
              onSelected: (sel) {
                if (sel) setState(() => _qrSubTab = 0);
              },
              selectedColor: AppColors.mintBackground,
              labelStyle: TextStyle(
                color: _qrSubTab == 0 ? AppColors.primaryTeal : const Color(0xFF475569),
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(width: 12),
            ChoiceChip(
              label: Text(context.l10n.familyScanQrCode),
              selected: _qrSubTab == 1,
              onSelected: (sel) {
                if (sel) setState(() => _qrSubTab = 1);
              },
              selectedColor: AppColors.mintBackground,
              labelStyle: TextStyle(
                color: _qrSubTab == 1 ? AppColors.primaryTeal : const Color(0xFF475569),
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_qrSubTab == 0)
          FamilyCareQrCard(userName: userName, nurovedId: nurovedId)
        else
          FamilyCareQrScannerView(
            onClose: () => setState(() => _qrSubTab = 0),
          ),
      ],
    );
  }
}
