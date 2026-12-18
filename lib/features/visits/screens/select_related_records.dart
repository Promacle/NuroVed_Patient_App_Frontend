import 'package:flutter/material.dart';
import 'package:nuroved_patient/core/constants/app_assets.dart';
import 'package:nuroved_patient/core/localization/app_localizations_extension.dart';
import 'package:nuroved_patient/core/models/medical_record.dart';
import 'package:nuroved_patient/core/theme/app_colors.dart';
import 'package:nuroved_patient/features/home/screens/main_layout.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/records/controllers/records_controller.dart';
import 'package:nuroved_patient/features/records/screens/record_details_screen.dart';

class SelectRelatedRecordsScreen extends StatefulWidget {
  final String profileName;
  final List<String> initialSelectedRecordIds;

  const SelectRelatedRecordsScreen({
    super.key,
    required this.profileName,
    this.initialSelectedRecordIds = const [],
  });

  @override
  State<SelectRelatedRecordsScreen> createState() =>
      _SelectRelatedRecordsScreenState();
}

class _SelectRelatedRecordsScreenState
    extends State<SelectRelatedRecordsScreen> {
  final Set<String> _selectedRecordIds = {};
  List<MedicalRecord> _profileRecords = [];
  List<MedicalRecord> _filteredRecords = [];
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _selectedRecordIds.addAll(widget.initialSelectedRecordIds);
    _loadRecords();
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _loadRecords() {
    final recordsCtrl = RecordsController();
    final all = recordsCtrl.records;
    final targetName = widget.profileName.trim().toLowerCase();
    final isSelf = targetName == 'self' ||
        targetName == 'patient' ||
        (targetName.isNotEmpty &&
            ProfileController().profile.name.trim().toLowerCase() == targetName);

    final matched = all.where((r) {
      if (r.isDeleted) return false;
      final rProf = r.profileName.trim().toLowerCase();
      if (isSelf) {
        return rProf == 'self' ||
            rProf == 'patient' ||
            (rProf.isNotEmpty &&
                ProfileController().profile.name.trim().toLowerCase() == rProf);
      } else {
        return rProf == targetName;
      }
    }).toList();

    setState(() {
      _profileRecords = matched;
      _filteredRecords = matched;
    });
  }

  void _onSearchChanged() {
    final query = _searchController.text.trim().toLowerCase();
    setState(() {
      if (query.isEmpty) {
        _filteredRecords = _profileRecords;
      } else {
        _filteredRecords = _profileRecords.where((record) {
          final title = record.title.toLowerCase();
          final type = record.recordType.toLowerCase();
          final doctor = (record.doctorName ?? '').toLowerCase();
          final hospital = (record.hospitalName ?? '').toLowerCase();
          return title.contains(query) ||
              type.contains(query) ||
              doctor.contains(query) ||
              hospital.contains(query);
        }).toList();
      }
    });
  }

  void _toggleRecordSelection(String recordId) {
    setState(() {
      if (_selectedRecordIds.contains(recordId)) {
        _selectedRecordIds.remove(recordId);
      } else {
        _selectedRecordIds.add(recordId);
      }
    });
  }

  void _toggleSelectAll() {
    setState(() {
      if (_selectedRecordIds.length == _filteredRecords.length &&
          _filteredRecords.isNotEmpty) {
        // Deselect all currently filtered records
        for (final r in _filteredRecords) {
          _selectedRecordIds.remove(r.id);
        }
      } else {
        // Select all currently filtered records
        for (final r in _filteredRecords) {
          _selectedRecordIds.add(r.id);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: Column(
        children: [
          _buildHeader(context),
          if (_profileRecords.isNotEmpty) _buildSearchAndSummaryBar(context),
          Expanded(
            child: _profileRecords.isEmpty
                ? _buildEmptyState(context)
                : (_filteredRecords.isEmpty
                    ? _buildNoSearchResults(context)
                    : _buildRecordsGrid()),
          ),
          _buildStickyBottomButton(context),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 56, 20, 24),
      decoration: const BoxDecoration(
        color: AppColors.kTopBg,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(36)),
      ),
      child: Row(
        children: [
          Semantics(
            button: true,
            label: l10n.commonBack,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.pop(context),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: const Center(
                  child: CircleAvatar(
                    backgroundColor: Colors.white,
                    child: Icon(Icons.arrow_back, color: AppColors.sageGreen),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.visitsAddNewTitle,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF2C4E4E),
                    fontFamily: 'serif',
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  l10n.visitsSelectRelatedRecordsSubtitle,
                  style: const TextStyle(color: Colors.black54, fontSize: 13),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchAndSummaryBar(BuildContext context) {
    final l10n = context.l10n;
    final allFilteredSelected = _filteredRecords.isNotEmpty &&
        _filteredRecords.every((r) => _selectedRecordIds.contains(r.id));

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      child: Column(
        children: [
          // Search input
          Container(
            height: 48,
            decoration: BoxDecoration(
              color: AppColors.kMainBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.borderSubtle),
            ),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: l10n.visitsSearchRecordsHint,
                hintStyle: const TextStyle(color: Colors.grey, fontSize: 13),
                prefixIcon: const Icon(Icons.search, color: AppColors.primaryTeal, size: 20),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 18, color: Colors.grey),
                        onPressed: () => _searchController.clear(),
                      )
                    : null,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
          const SizedBox(height: 10),
          // Selection counter and select-all action
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                context.l10n.visitsRecordsSelectedCount(_selectedRecordIds.length),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF2C4E4E),
                ),
              ),
              Semantics(
                button: true,
                child: TextButton.icon(
                  onPressed: _filteredRecords.isEmpty ? null : _toggleSelectAll,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    minimumSize: const Size(48, 36),
                  ),
                  icon: Icon(
                    allFilteredSelected
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded,
                    size: 18,
                    color: AppColors.primaryTeal,
                  ),
                  label: Text(
                    allFilteredSelected
                        ? l10n.commonDeselectAll
                        : l10n.commonSelectAll,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: AppColors.primaryTeal,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRecordsGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Adapt grid cross-axis count based on screen width
        final crossAxisCount = constraints.maxWidth >= 600 ? 3 : 2;
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            crossAxisSpacing: 12,
            mainAxisSpacing: 14,
            childAspectRatio: constraints.maxWidth >= 600 ? 0.95 : 0.78,
          ),
          itemCount: _filteredRecords.length,
          itemBuilder: (context, index) {
            final record = _filteredRecords[index];
            final isSelected = _selectedRecordIds.contains(record.id);

            return _buildRecordCard(record, isSelected);
          },
        );
      },
    );
  }

  Widget _buildRecordCard(MedicalRecord record, bool isSelected) {
    return Semantics(
      selected: isSelected,
      button: true,
      label: "${record.title}, ${record.recordType}",
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _toggleRecordSelection(record.id),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFFE2EDEA) : AppColors.navyGreen,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isSelected ? AppColors.primaryTeal : Colors.transparent,
              width: 2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isSelected ? 0.16 : 0.08),
                blurRadius: 8,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top row: Document icon and selection indicator
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: isSelected ? Colors.white : const Color(0xFFB3D7E8),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Image.asset(AppAssets.docIcon, height: 22, width: 22),
                  ),
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isSelected ? AppColors.primaryTeal : Colors.white,
                      border: Border.all(
                        color: isSelected ? AppColors.primaryTeal : Colors.grey.shade400,
                        width: 1.5,
                      ),
                    ),
                    child: isSelected
                        ? const Icon(Icons.check, size: 16, color: Colors.white)
                        : null,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // Document title
              Text(
                record.title,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  color: Color(0xFF2C4E4E),
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              // Record type tag
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.8),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  record.recordType,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primaryTeal,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 4),
              // Date
              if (record.date.isNotEmpty)
                Text(
                  record.date.split("T")[0],
                  style: const TextStyle(fontSize: 10, color: Colors.black54),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              const Spacer(),
              // Preview View Button
              SizedBox(
                width: double.infinity,
                height: 32,
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => RecordDetailsScreen(record: record),
                      ),
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isSelected ? AppColors.primaryTeal : AppColors.sageGreen,
                    padding: EdgeInsets.zero,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    context.l10n.commonView,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.folder_open_outlined, size: 64, color: Colors.grey[300]),
            const SizedBox(height: 16),
            Text(
              context.l10n.visitsNoRecordsFoundFor(widget.profileName),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.grey, fontSize: 15),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNoSearchResults(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.search_off_rounded, size: 54, color: Colors.grey[300]),
            const SizedBox(height: 12),
            Text(
              context.l10n.visitsNoRecordsToAttach,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.grey, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStickyBottomButton(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final hasBottomNav = context.findAncestorWidgetOfExactType<MainLayout>() != null;
    final safeBottom = mediaQuery.padding.bottom;
    final keyboardOpen = mediaQuery.viewInsets.bottom > 0;

    // Defend against bottom navigation bar overlap and safe-area inset
    final double bottomPadding = keyboardOpen
        ? 16.0
        : (hasBottomNav
            ? (84.0 + safeBottom + 16.0)
            : (safeBottom > 0 ? safeBottom + 12.0 : 20.0));

    final count = _selectedRecordIds.length;
    final buttonLabel = count > 0
        ? context.l10n.visitsAttachCountRecords(count)
        : context.l10n.visitsSelectRelatedRecordButton;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 10,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      padding: EdgeInsets.fromLTRB(20, 12, 20, bottomPadding),
      child: SizedBox(
        width: double.infinity,
        height: 56,
        child: ElevatedButton(
          onPressed: count == 0
              ? null
              : () {
                  final selectedList = _profileRecords
                      .where((r) => _selectedRecordIds.contains(r.id))
                      .toList();
                  Navigator.pop(context, selectedList);
                },
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.darkTeal,
            disabledBackgroundColor: Colors.grey.shade300,
            elevation: count == 0 ? 0 : 2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
          ),
          child: Text(
            buttonLabel,
            style: TextStyle(
              color: count == 0 ? Colors.grey.shade600 : Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    );
  }
}
