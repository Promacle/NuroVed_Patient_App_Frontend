import 'package:flutter/material.dart';
import '../../../../core/constants/app_assets.dart';
import '../../../../core/localization/app_localizations_extension.dart';
import '../../../../core/models/medical_record.dart';
import '../../../../core/services/intelligence/clinical_extraction_models.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/date_parser.dart';
import '../controllers/records_controller.dart';
import '../../visits/controllers/visits_controller.dart';
import '../../visits/screens/visit_details_screen.dart';
import 'secure_document_viewer_screen.dart';

/// Redesigned production Record Details screen organized around deterministic
/// clinical intelligence, patient & provider info, attention indicators, and secure document viewing.
class RecordDetailsScreen extends StatefulWidget {
  final MedicalRecord? record;
  final String? recordId;

  const RecordDetailsScreen({super.key, this.record, this.recordId});

  @override
  State<RecordDetailsScreen> createState() => _RecordDetailsScreenState();
}

class _RecordDetailsScreenState extends State<RecordDetailsScreen> {
  late MedicalRecord _record;
  int _activeClinicalTab = 0; // 0: Labs, 1: Meds, 2: Findings

  @override
  void initState() {
    super.initState();
    final recordsCtrl = RecordsController();
    if (widget.record != null) {
      _record = widget.record!;
    } else if (widget.recordId != null) {
      _record = recordsCtrl.records.firstWhere(
        (r) => r.id == widget.recordId,
        orElse: () => MedicalRecord(
          id: widget.recordId!,
          profileName: 'Patient',
          title: 'Record Details',
          recordType: 'Medical Record',
          date: '',
        ),
      );
    } else {
      _record = const MedicalRecord(
        id: '',
        profileName: 'Patient',
        title: 'Record Details',
        recordType: 'Medical Record',
        date: '',
      );
    }
  }

  String _formatFileSize(int? bytes) {
    if (bytes == null || bytes <= 0) return context.l10n.recordsUnknownSize;
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  void _openDocumentViewer() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => SecureDocumentViewerScreen(record: _record),
      ),
    );
  }

  void _showDeleteConfirmation() {
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(context.l10n.recordsDeleteDialogTitle),
        content: Text(context.l10n.recordsDeleteDialogMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: Text(
              context.l10n.commonCancel,
              style: const TextStyle(color: Colors.grey),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () async {
              Navigator.pop(dialogCtx);
              final result = await RecordsController().softDeleteRecord(
                _record.id,
              );
              if (mounted) {
                if (result.isSuccess) {
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(context.l10n.recordsDeletedSuccess)),
                  );
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        result.failureOrNull?.message ??
                            'Failed to delete record',
                      ),
                    ),
                  );
                }
              }
            },
            child: Text(
              context.l10n.commonDelete,
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  void _showEditDialog() {
    final titleController = TextEditingController(text: _record.title);
    final typeController = TextEditingController(text: _record.recordType);
    final dateController = TextEditingController(text: _record.date);
    final doctorController = TextEditingController(
      text: _record.doctorName ?? '',
    );
    final hospitalController = TextEditingController(
      text: _record.hospitalName ?? '',
    );
    final descController = TextEditingController(
      text: _record.description ?? '',
    );

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(context.l10n.recordsEditMetadataTitle),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleController,
                decoration: InputDecoration(
                  labelText: context.l10n.recordsEditTitleLabel,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: typeController,
                decoration: const InputDecoration(
                  labelText: 'Document Category / Type',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: dateController,
                decoration: const InputDecoration(
                  labelText: 'Report Date (YYYY-MM-DD)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: doctorController,
                decoration: InputDecoration(
                  labelText: context.l10n.recordsEditDoctorLabel,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: hospitalController,
                decoration: InputDecoration(
                  labelText: context.l10n.recordsEditHospitalLabel,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: descController,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: context.l10n.recordsEditNotesLabel,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              context.l10n.commonCancel,
              style: const TextStyle(color: Colors.grey),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryTeal,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () async {
              final newProv = Map<String, ProvenanceRecord>.from(
                _record.extractedData?.provenance ?? {},
              );
              newProv['userConfirmation'] = ProvenanceRecord(
                fieldName: 'Metadata Confirmed',
                extractedValue: dateController.text.trim(),
                userValue: dateController.text.trim(),
                method: 'patient_manual_edit',
                status: ExtractionStatus.confirmed,
                reviewState: FieldReviewState.confirmedByPatient,
                isConfirmed: true,
                confirmedAt: DateTime.now(),
              );

              final newFieldStates = Map<String, FieldReviewState>.from(
                _record.extractedData?.fieldStates ?? {},
              );
              newFieldStates['medicalDate'] =
                  FieldReviewState.confirmedByPatient;
              newFieldStates['category'] = FieldReviewState.confirmedByPatient;

              final updatedExtracted = _record.extractedData?.copyWith(
                provenance: newProv,
                fieldStates: newFieldStates,
                isDateAmbiguous: false,
                documentCategory: typeController.text.trim().isNotEmpty
                    ? typeController.text.trim()
                    : _record.extractedData?.documentCategory,
                reportDate: DateParser.parse(dateController.text.trim()) ??
                    _record.extractedData?.reportDate,
              );

              final updated = _record.copyWith(
                title: titleController.text.trim(),
                recordType: typeController.text.trim().isNotEmpty
                    ? typeController.text.trim()
                    : _record.recordType,
                date: dateController.text.trim(),
                doctorName: doctorController.text.trim(),
                hospitalName: hospitalController.text.trim(),
                description: descController.text.trim(),
                extractedData: updatedExtracted,
              );
              Navigator.pop(ctx);
              final result = await RecordsController().updateRecord(updated);
              if (mounted && result.isSuccess) {
                setState(() => _record = updated);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(context.l10n.recordsUpdatedSuccess)),
                );
              }
            },
            child: Text(
              context.l10n.commonSave,
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.kMainBg,
      body: Column(
        children: [
          _buildHeader(),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildRecordHeaderCard(),
                  const SizedBox(height: 16),
                  if (_record.linkedVisitId != null) ...[
                    _buildLinkedVisitCard(),
                    const SizedBox(height: 16),
                  ],
                  _buildPatientAndProviderCard(),
                  const SizedBox(height: 16),
                  if (_record.extractedData?.summary != null &&
                      _record.extractedData!.summary!.isNotEmpty) ...[
                    _buildSummaryCard(),
                    const SizedBox(height: 16),
                  ],
                  _buildAttentionIndicatorCard(),
                  const SizedBox(height: 16),
                  _buildClinicalDetailsCard(),
                  const SizedBox(height: 16),
                  _buildAttachedDocumentCard(),
                  const SizedBox(height: 16),
                  _buildNotesAndProvenanceCard(),
                  const SizedBox(height: 40),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // WIDGET BUILDERS
  // ===========================================================================
  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 50, 16, 16),
      decoration: const BoxDecoration(
        color: AppColors.kTopBg,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(30)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            icon: const Icon(
              Icons.arrow_back_ios_new,
              color: Color(0xFF2C4E4E),
            ),
            onPressed: () => Navigator.pop(context),
          ),
          Text(
            context.l10n.recordsDetailsTitle,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: Color(0xFF2C4E4E),
            ),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert, color: Color(0xFF2C4E4E)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(15),
            ),
            onSelected: (value) {
              if (value == 'edit') {
                _showEditDialog();
              } else if (value == 'delete') {
                _showDeleteConfirmation();
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'edit',
                child: Row(
                  children: [
                    const Icon(Icons.edit_outlined, size: 18),
                    const SizedBox(width: 8),
                    Text(context.l10n.commonEdit),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'delete',
                child: Row(
                  children: [
                    const Icon(
                      Icons.delete_outline,
                      size: 18,
                      color: Colors.red,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      context.l10n.commonDelete,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // 1. Record Header Card
  Widget _buildRecordHeaderCard() {
    String reportDateLabel;
    if (_record.extractedData?.effectiveMedicalDate != null) {
      final d = _record.extractedData!.effectiveMedicalDate!;
      reportDateLabel = '${d.day}/${d.month}/${d.year}';
    } else if (_record.extractedData?.isDateAmbiguous == true) {
      reportDateLabel =
          'Needs review (${_record.extractedData?.rawReportDateText ?? "Ambiguous"})';
    } else if (_record.date.isNotEmpty &&
        _record.date != _record.createdAt?.toIso8601String().split('T')[0]) {
      final parsed = DateParser.parse(_record.date);
      reportDateLabel = parsed != null
          ? '${parsed.day}/${parsed.month}/${parsed.year}'
          : _record.date;
    } else {
      reportDateLabel = 'Date could not be reliably identified. Please confirm.';
    }

    final isConfirmed =
        _record.extractedData?.provenance.values.any((p) => p.isConfirmed) ??
        false;

    final hasUnreadableHandwriting = _record.extractedData?.provenance.values
            .any((p) => p.reviewState == FieldReviewState.unreadable) ??
        false;

    final bool dateNeedsConfirmation =
        _record.extractedData?.isDateAmbiguous == true ||
        !_record.hasVerifiedMedicalDate;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFB3D7E8),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Image.asset(AppAssets.docIcon, height: 30, width: 30),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _record.title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF2C4E4E),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primaryTeal.withValues(
                              alpha: 0.12,
                            ),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            _record.recordType,
                            style: const TextStyle(
                              color: Color(0xFF2C4E4E),
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: isConfirmed
                                ? Colors.green.withValues(alpha: 0.12)
                                : Colors.blueGrey.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            isConfirmed
                                ? context.l10n.recordsProvenanceConfirmed
                                : context.l10n.recordsProvenanceNeedsReview,
                            style: TextStyle(
                              color: isConfirmed
                                  ? Colors.green[800]
                                  : Colors.blueGrey[800],
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (hasUnreadableHandwriting)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.amber.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'Handwriting Needs Review',
                              style: TextStyle(
                                color: Color(0xFF8A5300),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const Divider(height: 24),
          Row(
            children: [
              const Icon(
                Icons.calendar_today_outlined,
                size: 16,
                color: Colors.grey,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Report Date: $reportDateLabel',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: _record.hasVerifiedMedicalDate
                        ? FontWeight.w600
                        : FontWeight.normal,
                    color: _record.hasVerifiedMedicalDate
                        ? Colors.black87
                        : (_record.extractedData?.isDateAmbiguous == true
                              ? Colors.amber.shade900
                              : (dateNeedsConfirmation
                                    ? Colors.orange.shade800
                                    : Colors.grey.shade700)),
                  ),
                ),
              ),
              if (dateNeedsConfirmation)
                GestureDetector(
                  onTap: _showEditDialog,
                  child: const Text(
                    'Confirm',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primaryTeal,
                      decoration: TextDecoration.underline,
                    ),
                  ),
                )
              else
                Text(
                  'Profile: ${_record.profileName}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primaryTeal,
                  ),
                ),
            ],
          ),
          if (_record.createdAt != null) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(
                  Icons.cloud_upload_outlined,
                  size: 14,
                  color: Colors.grey,
                ),
                const SizedBox(width: 6),
                Text(
                  'Added to NuroVed: ${_record.createdAt!.day}/${_record.createdAt!.month}/${_record.createdAt!.year}',
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLinkedVisitCard() {
    final visitId = _record.linkedVisitId;
    if (visitId == null) return const SizedBox.shrink();

    final visit = VisitsController.instance.visits
        .where((v) => v.id == visitId)
        .firstOrNull;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF4A7A7A).withValues(alpha: 0.3)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF4A7A7A).withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.timeline_rounded,
                  color: Color(0xFF2C4E4E),
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Linked Health Timeline Visit',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF2C4E4E),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'Synced',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Colors.green,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            visit?.title ?? 'Doctor Visit',
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Colors.black87,
            ),
          ),
          if (visit != null && visit.date.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Date: ${visit.date}',
              style: TextStyle(
                fontSize: 13,
                color: Colors.grey[600],
              ),
            ),
          ],
          if (visit?.doctorName != null && visit!.doctorName!.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              'Doctor: ${visit.doctorName}',
              style: TextStyle(
                fontSize: 13,
                color: Colors.grey[600],
              ),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFF4A7A7A)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
              onPressed: () {
                if (visit != null) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => VisitDetailsScreen(visit: visit),
                    ),
                  );
                } else {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => VisitDetailsScreen(visitId: visitId),
                    ),
                  );
                }
              },
              icon: const Icon(
                Icons.open_in_new_rounded,
                size: 16,
                color: Color(0xFF2C4E4E),
              ),
              label: const Text(
                'View Visit Details',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF2C4E4E),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // 2. Patient & Provider Information Card
  Widget _buildPatientAndProviderCard() {
    final ext = _record.extractedData;
    final detectedPatient = ext?.patientName;
    final isMismatch = ext?.patientNameMismatch == true;
    final uhid = ext?.patientUhid;
    final age = ext?.patientAge;
    final sex = ext?.patientSex;
    final hospital = ext?.providerName ?? _record.hospitalName;
    final doctor = ext?.doctorName ?? _record.doctorName;
    final speciality = ext?.doctorSpeciality;
    final regNo = ext?.doctorRegNo;
    final ordering = ext?.orderingDoctor;
    final dept = ext?.issuingDepartment;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Patient & Healthcare Provider',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: Color(0xFF2C4E4E),
            ),
          ),
          const SizedBox(height: 12),
          // Selected profile row
          Row(
            children: [
              const Icon(
                Icons.folder_shared_outlined,
                size: 18,
                color: Colors.blueGrey,
              ),
              const SizedBox(width: 8),
              const Text(
                'Selected Profile: ',
                style: TextStyle(fontSize: 13, color: Colors.black54),
              ),
              Text(
                _record.profileName,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: AppColors.primaryTeal,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Patient info row
          Row(
            children: [
              const Icon(
                Icons.person_outline,
                size: 18,
                color: AppColors.primaryTeal,
              ),
              const SizedBox(width: 8),
              const Text(
                'Patient: ',
                style: TextStyle(fontSize: 13, color: Colors.black54),
              ),
              Expanded(
                child: Text(
                  detectedPatient != null && detectedPatient.isNotEmpty
                      ? detectedPatient
                      : 'Not detected',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: detectedPatient != null
                        ? FontWeight.bold
                        : FontWeight.normal,
                    color: detectedPatient != null
                        ? Colors.black87
                        : Colors.grey,
                  ),
                ),
              ),
              if (age != null || sex != null)
                Text(
                  '${age ?? ""} ${sex != null ? "($sex)" : ""}'.trim(),
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
            ],
          ),
          if (isMismatch) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.amber.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.amber.shade600),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: Colors.amber.shade900,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Patient identity differs from selected profile (${_record.profileName}). Please verify record association.',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.amber.shade900,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (uhid != null && uhid.isNotEmpty) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(left: 26),
              child: Text(
                '${context.l10n.recordsPatientUhid}: $uhid',
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ),
          ],
          const Divider(height: 20),
          // Facility info
          if (hospital != null && hospital.isNotEmpty) ...[
            Row(
              children: [
                const Icon(
                  Icons.local_hospital_outlined,
                  size: 18,
                  color: Colors.blueGrey,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    hospital,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Colors.black87,
                    ),
                  ),
                ),
              ],
            ),
            if (dept != null && dept.isNotEmpty) ...[
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(left: 26),
                child: Text(
                  '${context.l10n.recordsIssuingDept}: $dept',
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ),
            ],
            const SizedBox(height: 8),
          ],
          // Doctor info
          if (doctor != null && doctor.isNotEmpty) ...[
            Row(
              children: [
                const Icon(
                  Icons.medical_services_outlined,
                  size: 18,
                  color: AppColors.primaryTeal,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    doctor,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Colors.black87,
                    ),
                  ),
                ),
                if (speciality != null)
                  Text(
                    speciality,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.primaryTeal,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ),
            if (regNo != null && regNo.isNotEmpty) ...[
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(left: 26),
                child: Text(
                  '${context.l10n.recordsDoctorReg}: $regNo',
                  style: const TextStyle(fontSize: 11, color: Colors.black54),
                ),
              ),
            ],
          ],
          if (ordering != null && ordering.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.send_outlined, size: 16, color: Colors.grey),
                const SizedBox(width: 8),
                Text(
                  '${context.l10n.recordsOrderingDoctor}: $ordering',
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // 3. Document Summary Card
  Widget _buildSummaryCard() {
    final summaryText = _record.extractedData?.summary;
    if (summaryText == null || summaryText.trim().isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF0F7F7),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.primaryTeal.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.auto_stories_outlined,
                size: 18,
                color: AppColors.primaryTeal,
              ),
              const SizedBox(width: 8),
              Text(
                context.l10n.recordsSummaryTitle,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF2C4E4E),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            summaryText,
            style: const TextStyle(
              fontSize: 13,
              height: 1.4,
              color: Colors.black87,
            ),
          ),
        ],
      ),
    );
  }

  // 4. Attention Indicators Card (Phase 2)
  Widget _buildAttentionIndicatorCard() {
    final ext = _record.extractedData;
    if (ext == null ||
        ext.extractionStatus == 'failed' ||
        ext.extractionStatus == 'empty' ||
        (!ext.hasClinicalData &&
            ext.patientName == null &&
            ext.reportDate == null &&
            (ext.summary == null || ext.summary!.isEmpty))) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFFF9F9FB),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.blueGrey.shade200, width: 1.5),
        ),
        child: Row(
          children: [
            Icon(Icons.info_outline, color: Colors.blueGrey.shade700, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Clinical details not extracted',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: Colors.blueGrey.shade900,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'No structured medical data could be extracted from this document. The attached file is available below for manual review.',
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.blueGrey.shade700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final attention = ext.attentionResult;

    Color bgColor;
    Color borderColor;
    Color textColor;
    IconData icon;
    String title;
    String subtitle;

    switch (attention.level) {
      case AttentionIndicatorLevel.urgent:
        bgColor = const Color(0xFFFFECEC);
        borderColor = Colors.redAccent;
        textColor = const Color(0xFF8B0000);
        icon = Icons.warning_amber_rounded;
        title = context.l10n.recordsAttentionUrgentTitle;
        subtitle = context.l10n.recordsAttentionUrgentSubtitle;
        break;
      case AttentionIndicatorLevel.reviewRecommended:
        bgColor = const Color(0xFFFFF7E6);
        borderColor = Colors.amber.shade700;
        textColor = const Color(0xFF8A5A00);
        icon = Icons.info_outline_rounded;
        title = context.l10n.recordsAttentionReviewTitle;
        subtitle = context.l10n.recordsAttentionReviewSubtitle;
        break;
      case AttentionIndicatorLevel.noneDetected:
        bgColor = const Color(0xFFF3F9F9);
        borderColor = AppColors.primaryTeal.withValues(alpha: 0.4);
        textColor = const Color(0xFF1E4848);
        icon = Icons.check_circle_outline_rounded;
        title = context.l10n.recordsAttentionNoneTitle;
        subtitle = context.l10n.recordsAttentionNoneSubtitle;
        break;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: textColor, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: textColor,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.3,
                        color: textColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (attention.reasons.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 8),
            ...attention.reasons.map(
              (r) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '• ',
                      style: TextStyle(
                        color: textColor,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        r.message,
                        style: TextStyle(fontSize: 11, color: textColor),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            context.l10n.recordsAttentionDisclaimer,
            style: TextStyle(
              fontSize: 10,
              fontStyle: FontStyle.italic,
              color: textColor.withValues(alpha: 0.8),
            ),
          ),
        ],
      ),
    );
  }

  // 5. Clinical Details Section (Tabs for Labs, Meds, Findings)
  Widget _buildClinicalDetailsCard() {
    final ext = _record.extractedData;
    final labs = ext?.labResults ?? [];
    final meds = ext?.medications ?? [];
    final findings = ext?.findings ?? [];

    if (labs.isEmpty && meds.isEmpty && findings.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.recordsClinicalResultsTitle,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: Color(0xFF2C4E4E),
            ),
          ),
          const SizedBox(height: 12),
          // Tab selector
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                if (labs.isNotEmpty)
                  _buildTabButton(
                    0,
                    '${context.l10n.recordsLabResultsTab} (${labs.length})',
                  ),
                if (meds.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  _buildTabButton(
                    1,
                    '${context.l10n.recordsMedicationsTab} (${meds.length})',
                  ),
                ],
                if (findings.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  _buildTabButton(
                    2,
                    '${context.l10n.recordsFindingsTab} (${findings.length})',
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (_activeClinicalTab == 0 && labs.isNotEmpty) _buildLabsTable(labs),
          if (_activeClinicalTab == 1 && meds.isNotEmpty) _buildMedsList(meds),
          if (_activeClinicalTab == 2 && findings.isNotEmpty)
            _buildFindingsList(findings),
        ],
      ),
    );
  }

  Widget _buildTabButton(int index, String label) {
    final isSelected = _activeClinicalTab == index;
    return GestureDetector(
      onTap: () => setState(() => _activeClinicalTab = index),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primaryTeal : Colors.grey.shade100,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: isSelected ? Colors.white : Colors.black87,
          ),
        ),
      ),
    );
  }

  Widget _buildLabsTable(List<LabTestResult> labs) {
    return Column(
      children: [
        // Header
        Container(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
          decoration: BoxDecoration(
            color: Colors.grey.shade100,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: Text(
                  context.l10n.recordsLabTestHeader,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  context.l10n.recordsLabValueHeader,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  context.l10n.recordsLabRangeHeader,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        ...labs.map((lab) {
          final isAbnormal = lab.isAbnormal;
          return Container(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
            ),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Text(
                    lab.testName,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Row(
                    children: [
                      Text(
                        '${lab.value} ${lab.unit ?? ""}'.trim(),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: isAbnormal ? Colors.red[700] : Colors.black87,
                        ),
                      ),
                      if (lab.flag != null && lab.flag!.isNotEmpty) ...[
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.red[100],
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            lab.flag!,
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                              color: Colors.red[800],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    lab.referenceRange ?? '-',
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _buildMedsList(List<MedicationItem> meds) {
    return Column(
      children: meds.map((m) {
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.grey.shade50,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.grey.shade200),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.medication_outlined,
                size: 20,
                color: AppColors.primaryTeal,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      m.name,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${m.dosage ?? ""} • ${m.frequency ?? ""} • ${m.duration ?? ""}'
                          .trim(),
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.black87,
                      ),
                    ),
                    if (m.instructions != null &&
                        m.instructions!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        m.instructions!,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.grey,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _buildFindingsList(List<ClinicalFinding> findings) {
    return Column(
      children: findings.map((f) {
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.grey.shade50,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.grey.shade200),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                f.isNegated
                    ? Icons.check_circle_outline
                    : Icons.report_problem_outlined,
                size: 18,
                color: f.isNegated ? Colors.green : Colors.amber.shade800,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      f.text,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: f.isNegated ? Colors.grey[700] : Colors.black87,
                      ),
                    ),
                    if (f.isNegated)
                      const Text(
                        '(Negated / Ruled out)',
                        style: TextStyle(
                          fontSize: 10,
                          color: Colors.green,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  // 6. Attached Document Card (with prominent "View Document" CTA)
  Widget _buildAttachedDocumentCard() {
    final fileName = _record.fileName ?? 'Document';
    final mimeType = _record.mimeType ?? 'application/octet-stream';
    final sizeStr = _formatFileSize(_record.fileSize);
    final hasStorage =
        _record.storagePath != null && _record.storagePath!.isNotEmpty;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.recordsAttachedDocument,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: Color(0xFF2C4E4E),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.grey.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.insert_drive_file_outlined,
                  color: AppColors.primaryTeal,
                  size: 28,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        fileName,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$mimeType • $sizeStr',
                        style: const TextStyle(
                          color: Colors.grey,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          // Prominent "View Document" Action (Replaces Request Secure Access URL)
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: hasStorage
                    ? const Color(0xFF004445)
                    : Colors.grey,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: hasStorage ? _openDocumentViewer : null,
              icon: const Icon(
                Icons.visibility_outlined,
                color: Colors.white,
                size: 20,
              ),
              label: Text(
                context.l10n.recordsViewDocumentAction,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // 7. Clinical Notes & Provenance Card
  Widget _buildNotesAndProvenanceCard() {
    final notes = _record.description ?? '';
    final provenance = _record.extractedData?.provenance.values.toList() ?? [];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                context.l10n.recordsClinicalNotesTitle,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF2C4E4E),
                ),
              ),
              IconButton(
                icon: const Icon(
                  Icons.edit_outlined,
                  size: 18,
                  color: AppColors.primaryTeal,
                ),
                onPressed: _showEditDialog,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            notes.isNotEmpty
                ? notes
                : 'No clinical notes recorded for this document.',
            style: TextStyle(
              fontSize: 13,
              color: notes.isNotEmpty ? Colors.black87 : Colors.grey,
              height: 1.4,
            ),
          ),
          if (provenance.isNotEmpty) ...[
            const Divider(height: 24),
            Text(
              context.l10n.recordsProvenanceTitle,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: Color(0xFF2C4E4E),
              ),
            ),
            const SizedBox(height: 8),
            ...provenance.map(
              (p) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Text(
                      '${p.fieldName}: ',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        p.effectiveValue,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.black87,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: p.isConfirmed
                            ? Colors.green.shade50
                            : Colors.amber.shade50,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        p.isConfirmed
                            ? context.l10n.recordsProvenanceConfirmed
                            : context.l10n.recordsProvenanceNeedsReview,
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                          color: p.isConfirmed
                              ? Colors.green.shade800
                              : Colors.amber.shade900,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
