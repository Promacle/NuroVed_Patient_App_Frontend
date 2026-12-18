import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:nuroved_patient/core/constants/app_assets.dart';
import 'package:nuroved_patient/core/localization/app_localizations_extension.dart';
import 'package:nuroved_patient/core/models/medical_record.dart';
import 'package:nuroved_patient/core/theme/app_colors.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';
import 'package:nuroved_patient/features/home/screens/main_layout.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/records/screens/record_details_screen.dart';
import 'package:nuroved_patient/features/visits/screens/select_related_records.dart';

import '../controllers/visits_controller.dart';

class AddVisitScreen extends StatefulWidget {
  const AddVisitScreen({super.key});

  @override
  State<AddVisitScreen> createState() => _AddVisitScreenState();
}

class _AddVisitScreenState extends State<AddVisitScreen> {
  bool _isProfileExpanded = false;
  bool _isDetailsExpanded = false;
  bool _isDateExpanded = false;
  bool _isProviderExpanded = false;

  bool _isSaving = false;
  String _selectedProfileName = "";
  DateTime _selectedDate = DateTime.now();

  final TextEditingController _visitTitleController = TextEditingController();
  final TextEditingController _visitDescController = TextEditingController();
  final TextEditingController _doctorController = TextEditingController();
  final TextEditingController _hospitalController = TextEditingController();
  final TextEditingController _specialtyController = TextEditingController();

  List<MedicalRecord> _selectedRecords = [];

  @override
  void initState() {
    super.initState();
    final profileController = ProfileController();
    if (_selectedProfileName.isEmpty) {
      if (profileController.activeProfileName.isNotEmpty) {
        _selectedProfileName = profileController.activeProfileName;
      } else if (profileController.familyMembers.isNotEmpty) {
        _selectedProfileName =
            profileController.familyMembers.first['name']?.toString() ?? '';
      }
    }
  }

  @override
  void dispose() {
    _visitTitleController.dispose();
    _visitDescController.dispose();
    _doctorController.dispose();
    _hospitalController.dispose();
    _specialtyController.dispose();
    super.dispose();
  }

  String get _formattedDate =>
      "${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year}";

  String _formatDateForTimeline(DateTime date) {
    const months = [
      "january",
      "february",
      "march",
      "april",
      "may",
      "june",
      "july",
      "august",
      "september",
      "october",
      "november",
      "december",
    ];
    return "${date.day} ${months[date.month - 1]} ${date.year}";
  }

  Future<void> _saveVisit() async {
    if (_isSaving) return;

    if (_selectedProfileName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.visitsSelectProfileFirst)),
      );
      return;
    }
    if (_visitTitleController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.visitsEnterTitlePrompt)),
      );
      return;
    }

    setState(() => _isSaving = true);

    final recordTitles = _selectedRecords.map((r) => r.title).join(", ");
    final recordIds = _selectedRecords.map((r) => r.id).toList();

    final newVisit = {
      "profile": _selectedProfileName,
      "date": _formatDateForTimeline(_selectedDate),
      "visit_date": _selectedDate.toIso8601String(),
      "title": _visitTitleController.text.trim(),
      "subtitle": _visitDescController.text.trim(),
      "icon": Icons.local_hospital_rounded,
      "relatedRecord": recordTitles,
      "relatedRecordIds": recordIds,
      "doctor": _doctorController.text.trim(),
      "doctor_name": _doctorController.text.trim(),
      "hospital": _hospitalController.text.trim(),
      "hospital_name": _hospitalController.text.trim(),
      "specialty": _specialtyController.text.trim(),
      "notes": _visitDescController.text.trim(),
    };

    final result = await VisitsController().addVisit(newVisit);
    if (!mounted) return;

    if (result.isSuccess) {
      ProfileController().activeProfileName = _selectedProfileName;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.visitsAddedSuccess),
          backgroundColor: AppColors.primaryTeal,
        ),
      );
      Navigator.pop(context);
    } else {
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.failureOrNull?.message != null &&
                    result.failureOrNull!.message.isNotEmpty
                ? result.failureOrNull!.message
                : context.l10n.visitsSaveFailed(""),
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  void _removeSelectedRecord(String recordId) {
    setState(() {
      _selectedRecords.removeWhere((r) => r.id == recordId);
    });
  }

  @override
  Widget build(BuildContext context) {
    final profileController = ProfileController();
    final mediaQuery = MediaQuery.of(context);
    final hasBottomNav = context.findAncestorWidgetOfExactType<MainLayout>() != null;
    final safeBottom = mediaQuery.padding.bottom;
    final keyboardOpen = mediaQuery.viewInsets.bottom > 0;

    final double bottomPadding = keyboardOpen
        ? 24.0
        : (hasBottomNav
            ? (84.0 + safeBottom + 24.0)
            : (safeBottom > 0 ? safeBottom + 20.0 : 28.0));

    return ListenableBuilder(
      listenable: profileController,
      builder: (context, _) {
        return Scaffold(
          backgroundColor: Colors.white,
          body: Column(
            children: [
              _buildHeader(context),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 24,
                  ),
                  child: Column(
                    children: [
                      // SECTION A: Profile Selection
                      _buildProfileSelectionCard(
                        profileController.familyMembers,
                      ),
                      const SizedBox(height: 16),

                      // SECTION B: Visit Title & Clinical Details (Preserves textFields.at(0) and at(1) for test compatibility)
                      _buildVisitDetailsCard(),
                      const SizedBox(height: 16),

                      // SECTION C: Date Selection
                      _buildDateSelectionCard(),
                      const SizedBox(height: 16),

                      // SECTION D: Healthcare Provider Details (Doctor, Hospital, Specialty)
                      _buildProviderCard(),
                      const SizedBox(height: 16),

                      // SECTION E: Attached Medical Records
                      _buildAttachRecordsOptionCard(),

                      // If records are attached, show the interactive list with removal chips
                      if (_selectedRecords.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        _buildAttachedRecordsList(),
                      ],

                      const SizedBox(height: 36),
                      // SECTION F: Save Visit Action
                      _buildSaveButton(),
                      SizedBox(height: bottomPadding),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 56, 20, 26),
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
                    fontSize: 26,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF2C4E4E),
                    fontFamily: 'serif',
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  l10n.visitsAddSubtitle,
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

  Widget _buildProfileSelectionCard(List<Map<String, dynamic>> familyMembers) {
    final selectedMember = familyMembers.firstWhere(
      (m) => m['name'] == _selectedProfileName,
      orElse: () => {},
    );
    final dynamic selectedImage = selectedMember['imageFile'];

    return _buildExpandableCard(
      isExpanded: _isProfileExpanded,
      onToggle: () => setState(() => _isProfileExpanded = !_isProfileExpanded),
      customIcon: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: selectedImage is AppPlatformFile && selectedImage.bytes != null
              ? Image.memory(selectedImage.bytes!, fit: BoxFit.cover)
              : (selectedImage is Uint8List
                    ? Image.memory(selectedImage, fit: BoxFit.cover)
                    : Padding(
                        padding: const EdgeInsets.all(8.0),
                        child: Image.asset(AppAssets.userIcon),
                      )),
        ),
      ),
      title: context.l10n.routineProfiles,
      subtitle: _selectedProfileName.isEmpty
          ? context.l10n.recordsSelectProfile
          : "${context.l10n.routineSelectedProfile}: $_selectedProfileName",
      children: [
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 0.78,
          ),
          itemCount: familyMembers.length,
          itemBuilder: (context, index) {
            final member = familyMembers[index];
            final isSelected = _selectedProfileName == member['name'];
            final dynamic imageFile = member['imageFile'];

            return GestureDetector(
              onTap: () => setState(() {
                final newProfile = member['name'] ?? '';
                if (_selectedProfileName != newProfile) {
                  _selectedProfileName = newProfile;
                  _selectedRecords.clear();
                }
              }),
              child: Container(
                decoration: BoxDecoration(
                  color: isSelected ? const Color(0xFFE2EDEA) : Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isSelected
                        ? AppColors.primaryTeal
                        : Colors.transparent,
                    width: 2,
                  ),
                ),
                padding: const EdgeInsets.all(8),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: AppColors.mintBackground,
                      backgroundImage: imageFile is AppPlatformFile
                          ? imageFile.toImageProvider()
                          : (imageFile is Uint8List
                                ? MemoryImage(imageFile)
                                : null),
                      child: imageFile == null
                          ? Text(
                              (member['name'] != null && member['name'].isNotEmpty)
                                  ? member['name'][0].toUpperCase()
                                  : '?',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                color: AppColors.primaryTeal,
                              ),
                            )
                          : null,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      member['name'] ?? '',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                        color: Color(0xFF2C4E4E),
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      member['relation'] ?? '',
                      style: const TextStyle(color: Colors.grey, fontSize: 10),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 15),
        _buildCollapseButton(() => setState(() => _isProfileExpanded = false)),
      ],
    );
  }

  Widget _buildVisitDetailsCard() {
    return _buildExpandableCard(
      isExpanded: _isDetailsExpanded,
      onToggle: () => setState(() => _isDetailsExpanded = !_isDetailsExpanded),
      iconAsset: AppAssets.medicineIcon,
      title: context.l10n.visitsDetailsCardTitle,
      subtitle: _visitTitleController.text.isEmpty
          ? context.l10n.visitsEnterDetailsPrompt
          : _visitTitleController.text,
      children: [
        // TextField 0: Visit Title (Preserved for tests)
        _buildStyledTextField(
          controller: _visitTitleController,
          hint: context.l10n.visitsEnterTitleHint,
          prefixIcon: Icons.title_rounded,
        ),
        const SizedBox(height: 14),
        // TextField 1: Diagnosis & Notes (Preserved for tests)
        _buildStyledTextField(
          controller: _visitDescController,
          hint: context.l10n.visitsEnterDescriptionHint,
          maxLines: 3,
          prefixIcon: Icons.notes_rounded,
        ),
      ],
    );
  }

  Widget _buildDateSelectionCard() {
    return _buildExpandableCard(
      isExpanded: _isDateExpanded,
      onToggle: () => setState(() => _isDateExpanded = !_isDateExpanded),
      iconData: Icons.calendar_month_rounded,
      title: context.l10n.recordsDateLabel,
      subtitle: _isDateExpanded
          ? context.l10n.visitsSelectDatePrompt
          : "${context.l10n.routineSelectedProfile}: $_formattedDate",
      children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Theme(
            data: Theme.of(context).copyWith(
              colorScheme: const ColorScheme.light(
                primary: AppColors.primaryTeal,
              ),
            ),
            child: SizedBox(
              height: 280,
              child: CalendarDatePicker(
                initialDate: _selectedDate,
                firstDate: DateTime(2000),
                lastDate: DateTime(2100),
                onDateChanged: (date) => setState(() {
                  _selectedDate = date;
                  _isDateExpanded = false;
                }),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildProviderCard() {
    final hasProviderInfo = _doctorController.text.isNotEmpty ||
        _hospitalController.text.isNotEmpty ||
        _specialtyController.text.isNotEmpty;

    final summary = hasProviderInfo
        ? "${_doctorController.text} ${_hospitalController.text}".trim()
        : "${context.l10n.visitsDoctorNameOptional}, ${context.l10n.visitsHospitalOptional}";

    return _buildExpandableCard(
      isExpanded: _isProviderExpanded,
      onToggle: () =>
          setState(() => _isProviderExpanded = !_isProviderExpanded),
      iconData: Icons.medical_services_outlined,
      title: context.l10n.visitsTimelineTitle,
      subtitle: summary,
      children: [
        _buildStyledTextField(
          controller: _doctorController,
          hint: context.l10n.visitsDoctorNameOptional,
          prefixIcon: Icons.person_outline_rounded,
        ),
        const SizedBox(height: 12),
        _buildStyledTextField(
          controller: _hospitalController,
          hint: context.l10n.visitsHospitalOptional,
          prefixIcon: Icons.local_hospital_outlined,
        ),
        const SizedBox(height: 12),
        _buildStyledTextField(
          controller: _specialtyController,
          hint: context.l10n.visitsSpecialtyOptional,
          prefixIcon: Icons.biotech_outlined,
        ),
      ],
    );
  }

  Widget _buildAttachRecordsOptionCard() {
    final count = _selectedRecords.length;
    final subtitle = count == 0
        ? context.l10n.visitsSelectRecordRelated
        : context.l10n.visitsRecordsSelectedCount(count);

    return _buildOptionCard(
      title: context.l10n.visitsAttachRecords,
      subtitle: subtitle,
      badgeText: count > 0 ? "$count" : null,
      icon: Icons.account_balance_wallet_rounded,
      iconColor: const Color(0xFF2C4E4E),
      isNext: true,
      onTap: () async {
        if (_selectedProfileName.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.visitsSelectProfileFirst)),
          );
          return;
        }

        final result = await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => SelectRelatedRecordsScreen(
              profileName: _selectedProfileName,
              initialSelectedRecordIds:
                  _selectedRecords.map((r) => r.id).toList(),
            ),
          ),
        );

        if (result != null) {
          if (result is List<MedicalRecord>) {
            setState(() {
              _selectedRecords = result;
            });
          } else if (result is Map) {
            final id = result['id']?.toString() ?? '';
            final title = result['title']?.toString() ?? '';
            setState(() {
              _selectedRecords = [
                MedicalRecord(
                  id: id,
                  userId: ProfileController().profile.id,
                  profileName: _selectedProfileName,
                  title: title,
                  recordType: 'Medical Record',
                  date: _formatDateForTimeline(_selectedDate),
                ),
              ];
            });
          }
        }
      },
    );
  }

  Widget _buildAttachedRecordsList() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F8F6),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.primaryTeal.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                context.l10n.visitsAttachedRecordsSection,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF2C4E4E),
                ),
              ),
              Text(
                "${_selectedRecords.length}",
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: AppColors.primaryTeal,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _selectedRecords.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final record = _selectedRecords[index];
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.04),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFB3D7E8),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Image.asset(AppAssets.docIcon, height: 18, width: 18),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            record.title,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: Color(0xFF2C4E4E),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            "${record.recordType}${record.date.isNotEmpty ? ' • ${record.date.split("T")[0]}' : ''}",
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.grey,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    // View preview button
                    IconButton(
                      icon: const Icon(Icons.visibility_outlined, size: 20, color: AppColors.primaryTeal),
                      tooltip: context.l10n.commonView,
                      constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => RecordDetailsScreen(record: record),
                          ),
                        );
                      },
                    ),
                    // Individual removal button
                    Semantics(
                      button: true,
                      label: context.l10n.visitsRemoveAttachment,
                      child: IconButton(
                        icon: Icon(Icons.close_rounded, size: 20, color: Colors.red.shade400),
                        tooltip: context.l10n.visitsRemoveAttachment,
                        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                        onPressed: () => _removeSelectedRecord(record.id),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  // --- Reusable Expandable Cards & Helpers ---

  Widget _buildExpandableCard({
    required bool isExpanded,
    required VoidCallback onToggle,
    String? iconAsset,
    IconData? iconData,
    Widget? customIcon,
    required String title,
    required String subtitle,
    required List<Widget> children,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      decoration: BoxDecoration(
        color: AppColors.navyGreen,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.10),
            blurRadius: 6,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  customIcon ??
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.all(10),
                        child: iconAsset != null
                            ? Image.asset(iconAsset)
                            : Icon(
                                iconData,
                                color: const Color(0xFF2C4E4E),
                                size: 26,
                              ),
                      ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF2C4E4E),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.black54,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    isExpanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    color: const Color(0xFF2C4E4E),
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
              child: Column(children: children),
            ),
        ],
      ),
    );
  }

  Widget _buildOptionCard({
    required String title,
    required String subtitle,
    String? badgeText,
    required IconData icon,
    required Color iconColor,
    required VoidCallback onTap,
    bool isNext = false,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.navyGreen,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.10),
              blurRadius: 6,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: iconColor, size: 26),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF2C4E4E),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(fontSize: 12, color: Colors.black54),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (badgeText != null)
              Container(
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.primaryTeal,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  badgeText,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            Icon(
              isNext
                  ? Icons.arrow_forward_rounded
                  : Icons.keyboard_arrow_down_rounded,
              color: const Color(0xFF2C4E4E),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStyledTextField({
    required TextEditingController controller,
    required String hint,
    IconData? prefixIcon,
    int maxLines = 1,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(color: Colors.grey, fontSize: 13),
          prefixIcon: prefixIcon != null
              ? Icon(prefixIcon, color: AppColors.primaryTeal, size: 20)
              : null,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
          border: InputBorder.none,
        ),
      ),
    );
  }

  Widget _buildCollapseButton(VoidCallback onTap) {
    return SizedBox(
      width: double.infinity,
      height: 44,
      child: ElevatedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.darkTeal,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: Text(
          context.l10n.recordsSelectProfile,
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  Widget _buildSaveButton() {
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: ElevatedButton(
        onPressed: _isSaving ? null : _saveVisit,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.darkTeal,
          elevation: 2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
        child: _isSaving
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  color: AppColors.white,
                  strokeWidth: 2,
                ),
              )
            : Text(
                context.l10n.visitsSaveButton,
                style: const TextStyle(
                  color: AppColors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
      ),
    );
  }
}
