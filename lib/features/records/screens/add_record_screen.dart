import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:nuroved_patient/core/constants/app_assets.dart';
import 'package:nuroved_patient/core/localization/app_localizations_extension.dart';
import 'package:nuroved_patient/core/services/intelligence/document_analysis_result.dart';
import 'package:nuroved_patient/core/services/intelligence/document_intelligence_service.dart';
import 'package:nuroved_patient/core/services/scanner/document_scanner_service.dart';
import 'package:nuroved_patient/core/theme/app_colors.dart';
import 'package:nuroved_patient/core/utils/app_logger.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';
import 'package:nuroved_patient/core/utils/validators.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/records/controllers/records_controller.dart';
import 'package:nuroved_patient/features/records/screens/document_scanner_screen.dart';
import 'package:nuroved_patient/features/records/screens/record_success_screen.dart';
import 'package:nuroved_patient/features/records/widgets/document_intelligence_card.dart';

import '../../home/controllers/home_controller.dart';

class AddRecordScreen extends StatefulWidget {
  final AppPlatformFile? initialFile;
  final String? initialProfileName;
  final String? initialRecordType;
  final DocumentScannerService? scannerService;

  const AddRecordScreen({
    super.key,
    this.initialFile,
    this.initialProfileName,
    this.initialRecordType,
    this.scannerService,
  });

  @override
  State<AddRecordScreen> createState() => _AddRecordScreenState();
}

class _AddRecordScreenState extends State<AddRecordScreen> {
  // 3 Primary Steps State
  bool _isProfileExpanded = false;
  String _selectedProfileName = "";

  bool _isTypeExpanded = false;
  String _selectedRecordType = "";

  bool _isFileExpanded = true;
  AppPlatformFile? _pickedPlatformFile;

  // Document Intelligence Analysis State
  DocumentAnalysisResult _analysisResult = DocumentAnalysisResult.idle();
  String? _analyzedFileSignature;
  bool _dismissCategorySuggestion = false;
  String? _currentAnalysisStage;
  int? _currentAnalysisPage;
  int? _totalAnalysisPages;

  // Optional Details State
  bool _isDetailsExpanded = false;
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _descController = TextEditingController();
  final TextEditingController _doctorController = TextEditingController();
  final TextEditingController _hospitalController = TextEditingController();
  DateTime? _selectedDate;
  bool _isDateUserModified = false;

  String get _formattedDate => _selectedDate != null
      ? "${_selectedDate!.day}/${_selectedDate!.month}/${_selectedDate!.year}"
      : "Select date (optional)";

  @override
  void initState() {
    super.initState();
    _selectedProfileName = widget.initialProfileName ?? "";
    _selectedRecordType = widget.initialRecordType ?? "";
    if (widget.initialFile != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _handleSelectedDocument(widget.initialFile!);
        }
      });
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    _doctorController.dispose();
    _hospitalController.dispose();
    super.dispose();
  }

  Future<void> _saveRecord() async {
    if (_selectedProfileName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.recordsSelectProfilePrompt)),
      );
      return;
    }

    if (_pickedPlatformFile == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.recordsAttachPrompt)));
      return;
    }

    final recordsCtrl = RecordsController();
    if (recordsCtrl.isUploading) {
      return;
    }

    final safeRecordType = _selectedRecordType.isEmpty
        ? 'Medical Record'
        : _selectedRecordType;
    final safeTitle = _titleController.text.trim().isNotEmpty
        ? _titleController.text.trim()
        : '$safeRecordType (${_pickedPlatformFile!.sanitizedName})';

    final String recordDate;
    if (_isDateUserModified && _selectedDate != null) {
      recordDate = _selectedDate!.toIso8601String().split('T')[0];
    } else if (_analysisResult.clinicalData?.reportDate != null) {
      recordDate = _analysisResult.clinicalData!.reportDate!
          .toIso8601String()
          .split('T')[0];
    } else {
      recordDate = '';
    }

    final result = await recordsCtrl.uploadAndSaveRecord(
      title: safeTitle,
      recordType: safeRecordType,
      date: recordDate,
      doctorName: _doctorController.text.trim().isNotEmpty
          ? _doctorController.text.trim()
          : null,
      hospitalName: _hospitalController.text.trim().isNotEmpty
          ? _hospitalController.text.trim()
          : null,
      description: _descController.text.trim().isNotEmpty
          ? _descController.text.trim()
          : null,
      file: _pickedPlatformFile!,
      extractedData: _analysisResult.clinicalData,
      fileHash: _analysisResult.clinicalData?.fileHash,
    );

    if (!mounted) return;

    result.when(
      success: (record) {
        ProfileController().activeProfileName = _selectedProfileName;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (context) => RecordSuccessScreen(
              profileName: _selectedProfileName,
              date: DateTime.now(),
            ),
          ),
        );
      },
      failure: (f) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(f.message), backgroundColor: Colors.red[700]),
        );
      },
    );
  }

  Future<void> _pickFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
        withData: true,
      );

      if (result != null && result.files.isNotEmpty) {
        final file = result.files.single;
        final platformFile = await AppPlatformFile.fromPlatformFile(file);
        _handleSelectedDocument(platformFile);
      }
    } catch (e, stack) {
      AppLogger.error('[AddRecordScreen] Pick file error', e, stack);
    }
  }

  Future<void> _startDocumentScan() async {
    // 1. Attempt native hardware scanner (Google ML Kit on Android / VisionKit on iOS)
    final scannerService = widget.scannerService ?? DocumentScannerService();
    final List<String>? nativePictures = await scannerService
        .scanNativeDocuments();

    if (nativePictures != null && nativePictures.isNotEmpty) {
      try {
        if (!mounted) return;

        // Open in-app scanner with native scans loaded for preview, filters, and PDF export
        final AppPlatformFile? result = await Navigator.of(context)
            .push<AppPlatformFile>(
              MaterialPageRoute(
                builder: (context) => DocumentScannerScreen(
                  initialPagePaths: nativePictures,
                  initialProfileName: _selectedProfileName,
                  initialRecordType: _selectedRecordType,
                  scannerService: widget.scannerService,
                ),
              ),
            );

        if (result != null) {
          _handleSelectedDocument(result);
        }
      } catch (e, stack) {
        AppLogger.error(
          '[AddRecordScreen] Error during document scanning route',
          e,
          stack,
        );
      } finally {
        await _deleteTempScanFiles(nativePictures);
      }
    } else {
      if (!mounted) return;

      // Fall back to in-app scanner studio
      final AppPlatformFile? result = await Navigator.of(context)
          .push<AppPlatformFile>(
            MaterialPageRoute(
              builder: (context) => DocumentScannerScreen(
                initialProfileName: _selectedProfileName,
                initialRecordType: _selectedRecordType,
                scannerService: widget.scannerService,
              ),
            ),
          );

      if (result != null) {
        _handleSelectedDocument(result);
      }
    }
  }

  Future<void> _deleteTempScanFiles(List<String> paths) async {
    for (final path in paths) {
      try {
        final file = File(path);
        if (file.existsSync()) {
          file.deleteSync();
        }
      } catch (e, stack) {
        AppLogger.warning(
          '[AddRecordScreen] Failed to delete temporary native scan file',
          e,
          stack,
        );
      }
    }
  }

  void _handleSelectedDocument(AppPlatformFile platformFile) {
    // Validate format, 10MB limit, and magic bytes signature
    final validationError = Validators.validateMedicalDocument(
      fileName: platformFile.name,
      byteLength: platformFile.size,
      bytes: platformFile.bytes,
    );
    if (validationError != null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(validationError),
            backgroundColor: Colors.red[700],
          ),
        );
      }
      return;
    }

    setState(() {
      _pickedPlatformFile = platformFile;
    });

    // Initiate asynchronous on-device document intelligence analysis
    _analyzeCurrentDocument();
  }

  Future<void> _analyzeCurrentDocument({bool force = false}) async {
    final file = _pickedPlatformFile;
    if (file == null) return;

    final signature = '${file.name}_${file.size}';
    if (!force && _analyzedFileSignature == signature) {
      return; // Deduplicate analysis
    }

    _analyzedFileSignature = signature;
    _dismissCategorySuggestion = false;

    setState(() {
      _currentAnalysisStage = 'Preparing document...';
      _currentAnalysisPage = null;
      _totalAnalysisPages = null;
      _analysisResult = DocumentAnalysisResult.analyzing();
    });

    try {
      final result = await DocumentIntelligenceService.instance.analyzeDocument(
        file,
        selectedProfileName: _selectedProfileName,
        onProgress: (stage, {currentPage, totalPages}) {
          if (mounted) {
            setState(() {
              _currentAnalysisStage = stage;
              _currentAnalysisPage = currentPage;
              _totalAnalysisPages = totalPages;
            });
          }
        },
      );

      if (!mounted || _pickedPlatformFile != file) return;

      setState(() {
        _analysisResult = result;

        // Smart prefill without overwriting user manual inputs
        if (result.metadata.suggestedTitle != null &&
            _titleController.text.trim().isEmpty) {
          _titleController.text = result.metadata.suggestedTitle!;
        }

        if (result.metadata.documentDate != null && !_isDateUserModified) {
          _selectedDate = result.metadata.documentDate;
        }

        if (result.metadata.doctorName != null &&
            _doctorController.text.trim().isEmpty) {
          _doctorController.text = result.metadata.doctorName!;
        }

        if (result.metadata.providerName != null &&
            _hospitalController.text.trim().isEmpty) {
          _hospitalController.text = result.metadata.providerName!;
        }

        if (result.metadata.shortDescription != null &&
            _descController.text.trim().isEmpty) {
          _descController.text = result.metadata.shortDescription!;
        }
      });

      // Check for duplicate candidates (informational only; never blocks or auto-deletes)
      final candidate = RecordsController().findDuplicateCandidate(
        fileHash: result.clinicalData?.fileHash,
        fileName: file.name,
        fileSize: file.size,
        title: result.metadata.suggestedTitle,
        date: result.metadata.documentDate?.toIso8601String(),
      );
      if (candidate != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.l10n.recordsDuplicateCandidateMessage(
                '${candidate.title} • ${candidate.date.split("T")[0]}',
              ),
            ),
            backgroundColor: Colors.amber.shade800,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e, stack) {
      AppLogger.warning(
        '[AddRecordScreen] On-device document analysis encountered an error',
        e,
        stack,
      );
      if (mounted && _pickedPlatformFile == file) {
        setState(() {
          _analysisResult = DocumentAnalysisResult.failed(
            'Document analysis unavailable. You can enter details manually.',
          );
        });
      }
    }
  }

  void _removeAttachedDocument() {
    setState(() {
      _pickedPlatformFile = null;
      _analysisResult = DocumentAnalysisResult.idle();
      _analyzedFileSignature = null;
      _dismissCategorySuggestion = false;
    });
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final profileController = ProfileController();

    return ListenableBuilder(
      listenable: profileController,
      builder: (context, _) {
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            if (Navigator.of(context).canPop()) {
              Navigator.of(context).pop();
            } else {
              HomeController().setTab(1);
            }
          },
          child: Scaffold(
            backgroundColor: AppColors.mintBackground,
            body: SingleChildScrollView(
              child: Column(
                children: [
                  _buildHeader(context),
                  Image.asset(
                    AppAssets.loginDog,
                    height: 170,
                    fit: BoxFit.contain,
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(25),
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(40),
                      ),
                    ),
                    child: Column(
                      children: [
                        // STEP 1: Profiles
                        _buildProfileSelectionCard(
                          profileController.familyMembers,
                        ),

                        // STEP 2: Record Type
                        _buildRecordTypeSelectionCard(),

                        // STEP 3: Record File (Scan or Upload) + Intelligence Card
                        _buildFileUploadCard(),

                        // Optional collapsible details accordion
                        _buildOptionalDetailsCard(),

                        const SizedBox(height: 30),
                        _buildSaveButtonWidget(),
                        const SizedBox(height: 100),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 50, 20, 10),
      child: Column(
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: () {
                  if (Navigator.of(context).canPop()) {
                    Navigator.of(context).pop();
                  } else {
                    HomeController().setTab(1);
                  }
                },
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: const BoxDecoration(
                    color: Color(0xFFA8D5C2),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.arrow_back,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
              ),
              Expanded(
                child: Center(
                  child: Text(
                    context.l10n.recordsAddRecordTitle,
                    style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF2C4E4E),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 40),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            context.l10n.recordsAddRecordSubtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.grey, fontSize: 13),
          ),
        ],
      ),
    );
  }

  // STEP 1: Profiles
  Widget _buildProfileSelectionCard(List<Map<String, dynamic>> familyMembers) {
    final selectedMember = familyMembers.firstWhere(
      (m) => m['name'] == _selectedProfileName,
      orElse: () => {},
    );
    final dynamic selectedImage = selectedMember['imageFile'];

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      margin: const EdgeInsets.only(bottom: 15),
      decoration: BoxDecoration(
        color: AppColors.navyGreen,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 6,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        children: [
          GestureDetector(
            onTap: () =>
                setState(() => _isProfileExpanded = !_isProfileExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.surfaceWhite,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(15),
                      child:
                          selectedImage is AppPlatformFile &&
                              selectedImage.bytes != null
                          ? Image.memory(
                              selectedImage.bytes!,
                              fit: BoxFit.cover,
                            )
                          : (selectedImage is Uint8List
                                ? Image.memory(selectedImage, fit: BoxFit.cover)
                                : Padding(
                                    padding: const EdgeInsets.all(10.0),
                                    child: Image.asset(AppAssets.userIcon),
                                  )),
                    ),
                  ),
                  const SizedBox(width: 15),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.l10n.familyTitle,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                            color: Color(0xFF2C4E4E),
                          ),
                        ),
                        Text(
                          _selectedProfileName.isEmpty
                              ? context.l10n.recordsSelectProfile
                              : "${context.l10n.routineSelectedProfile}: $_selectedProfileName",
                          style: const TextStyle(
                            color: AppColors.textGrey,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    _isProfileExpanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                  ),
                ],
              ),
            ),
          ),
          if (_isProfileExpanded)
            Padding(
              padding: const EdgeInsets.all(15),
              child: Column(
                children: [
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                          childAspectRatio: 0.75,
                        ),
                    itemCount: familyMembers.length,
                    itemBuilder: (context, index) {
                      final member = familyMembers[index];
                      final isSelected = _selectedProfileName == member['name'];
                      final dynamic imageFile = member['imageFile'];

                      return GestureDetector(
                        onTap: () => setState(
                          () => _selectedProfileName = member['name'],
                        ),
                        child: Container(
                          decoration: BoxDecoration(
                            color: isSelected
                                ? const Color(0xFFE2EDEA)
                                : AppColors.surfaceWhite,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isSelected
                                  ? AppColors.primaryTeal
                                  : Colors.transparent,
                              width: 1.5,
                            ),
                          ),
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
                                        member['name'][0].toUpperCase(),
                                        style: const TextStyle(
                                          fontSize: 14,
                                          color: AppColors.primaryTeal,
                                        ),
                                      )
                                    : null,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                member['name'],
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 11,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                member['relation'],
                                style: const TextStyle(
                                  color: Colors.grey,
                                  fontSize: 9,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 15),
                  _buildCollapseButton(
                    () => setState(() => _isProfileExpanded = false),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _getRecordTypeLabel(BuildContext context, String type) {
    switch (type) {
      case "Medical Records":
        return context.l10n.recordsFilterMedicalRecords;
      case "Vaccinations":
        return context.l10n.recordsFilterVaccinations;
      case "Bills":
        return context.l10n.recordsFilterBills;
      case "Lab":
        return context.l10n.recordsFilterLab;
      default:
        return type;
    }
  }

  // STEP 2: Record Type
  Widget _buildRecordTypeSelectionCard() {
    final List<String> types = [
      "Medical Records",
      "Vaccinations",
      "Bills",
      "Lab",
    ];

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      margin: const EdgeInsets.only(bottom: 15),
      decoration: BoxDecoration(
        color: AppColors.navyGreen,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 6,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        children: [
          GestureDetector(
            onTap: () => setState(() => _isTypeExpanded = !_isTypeExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceWhite,
                      borderRadius: BorderRadius.circular(15),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.08),
                          blurRadius: 4,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Image.asset(
                      AppAssets.docIcon,
                      height: 24,
                      width: 24,
                    ),
                  ),
                  const SizedBox(width: 15),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.l10n.recordsRecordType,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                            color: Color(0xFF2C4E4E),
                          ),
                        ),
                        Text(
                          _selectedRecordType.isEmpty
                              ? context.l10n.recordsSelectRecordType
                              : "${context.l10n.routineSelectedProfile}: ${_getRecordTypeLabel(context, _selectedRecordType)}",
                          style: const TextStyle(
                            color: AppColors.textGrey,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    _isTypeExpanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                  ),
                ],
              ),
            ),
          ),
          if (_isTypeExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(15, 0, 15, 15),
              child: Column(
                children: types.map((type) {
                  final isSelected = _selectedRecordType == type;
                  return GestureDetector(
                    onTap: () => setState(() {
                      _selectedRecordType = type;
                      _isTypeExpanded = false;
                    }),
                    child: Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? const Color(0xFFE2EDEA)
                            : AppColors.surfaceWhite,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isSelected
                              ? AppColors.primaryTeal
                              : Colors.transparent,
                          width: 1.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.05),
                            blurRadius: 4,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Text(
                        _getRecordTypeLabel(context, type),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontWeight: isSelected
                              ? FontWeight.bold
                              : FontWeight.normal,
                          color: isSelected
                              ? const Color(0xFF2C4E4E)
                              : Colors.black87,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
        ],
      ),
    );
  }

  // STEP 3: Record File (Scan or Upload) + Intelligence Card
  Widget _buildFileUploadCard() {
    final hasFile = _pickedPlatformFile != null;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      margin: const EdgeInsets.only(bottom: 15),
      decoration: BoxDecoration(
        color: AppColors.navyGreen,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 6,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        children: [
          GestureDetector(
            onTap: () => setState(() => _isFileExpanded = !_isFileExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceWhite,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Icon(
                      hasFile
                          ? (_pickedPlatformFile!.isPdf
                                ? Icons.picture_as_pdf
                                : Icons.image)
                          : Icons.file_present_outlined,
                      color: hasFile
                          ? AppColors.primaryTeal
                          : const Color(0xFF2C4E4E),
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 15),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.l10n.recordsRecordFile,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                            color: Color(0xFF2C4E4E),
                          ),
                        ),
                        Text(
                          hasFile
                              ? _pickedPlatformFile!.sanitizedName
                              : context.l10n.recordsUploadDocumentPrompt,
                          style: TextStyle(
                            color: hasFile
                                ? AppColors.primaryTeal
                                : AppColors.textGrey,
                            fontSize: 11,
                            fontWeight: hasFile
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    _isFileExpanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                  ),
                ],
              ),
            ),
          ),
          if (_isFileExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(15, 0, 15, 18),
              child: Column(
                children: [
                  hasFile
                      ? _buildAttachedDocumentView()
                      : _buildCaptureOptions(),
                  if (hasFile)
                    DocumentIntelligenceCard(
                      result: _analysisResult,
                      currentSelectedRecordType: _selectedRecordType,
                      stageMessage: _currentAnalysisStage,
                      currentPage: _currentAnalysisPage,
                      totalPages: _totalAnalysisPages,
                      onSwitchCategory: (newType) {
                        setState(() {
                          _selectedRecordType = newType;
                          _dismissCategorySuggestion = true;
                        });
                      },
                      onRetry: () => _analyzeCurrentDocument(force: true),
                      onDismissSuggestion: () =>
                          setState(() => _dismissCategorySuggestion = true),
                      isCategorySuggestionDismissed: _dismissCategorySuggestion,
                      onSkip: () => setState(
                        () => _analysisResult = DocumentAnalysisResult.idle(),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCaptureOptions() {
    return Column(
      children: [
        // 1. Scan Document Option
        GestureDetector(
          onTap: _startDocumentScan,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: AppColors.primaryTeal.withValues(alpha: 0.35),
                width: 1.2,
              ),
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
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.mintBackground,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.document_scanner_outlined,
                    color: AppColors.primaryTeal,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.l10n.recordsScanDocumentOption,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          color: Color(0xFF2C4E4E),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        context.l10n.recordsScanDocumentSubtitle,
                        style: const TextStyle(
                          color: AppColors.textGrey,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 14,
                  color: AppColors.primaryTeal,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),

        // 2. Upload Files Option
        GestureDetector(
          onTap: _pickFile,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: Colors.grey.withValues(alpha: 0.2),
                width: 1.0,
              ),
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
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.upload_file_outlined,
                    color: Color(0xFF475569),
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.l10n.recordsUploadFilesOption,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          color: Color(0xFF2C4E4E),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        context.l10n.recordsUploadFileSubtitle,
                        style: const TextStyle(
                          color: AppColors.textGrey,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 14,
                  color: Colors.grey,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAttachedDocumentView() {
    final file = _pickedPlatformFile!;
    final sizeFormatted = _formatFileSize(file.size);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppColors.primaryTeal.withValues(alpha: 0.5),
          width: 1.5,
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.mintBackground,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  file.isPdf ? Icons.picture_as_pdf : Icons.image,
                  color: AppColors.primaryTeal,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.sanitizedName,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: Color(0xFF2C4E4E),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.navyGreen,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            sizeFormatted,
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: AppColors.darkTeal,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Icon(
                          Icons.check_circle,
                          color: AppColors.primaryTeal,
                          size: 14,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          context.l10n.recordsDocumentAttached,
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.primaryTeal,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: _removeAttachedDocument,
                icon: const Icon(
                  Icons.delete_outline,
                  color: Colors.redAccent,
                  size: 20,
                ),
                tooltip: context.l10n.recordsRemoveDocument,
              ),
            ],
          ),
          const Divider(height: 20, thickness: 0.8),
          // Replace document actions
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              TextButton.icon(
                onPressed: _startDocumentScan,
                icon: const Icon(
                  Icons.document_scanner_outlined,
                  size: 16,
                  color: AppColors.primaryTeal,
                ),
                label: Text(
                  context.l10n.recordsScanDocumentOption,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.primaryTeal,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Container(width: 1, height: 16, color: Colors.grey.shade300),
              TextButton.icon(
                onPressed: _pickFile,
                icon: const Icon(
                  Icons.upload_file_outlined,
                  size: 16,
                  color: AppColors.primaryTeal,
                ),
                label: Text(
                  context.l10n.recordsUploadFilesOption,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.primaryTeal,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // Optional Details Collapsible Accordion (Date, Custom Title, Doctor, Hospital, Notes)
  Widget _buildOptionalDetailsCard() {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      margin: const EdgeInsets.only(bottom: 15),
      decoration: BoxDecoration(
        color: AppColors.navyGreen,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 6,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        children: [
          GestureDetector(
            onTap: () =>
                setState(() => _isDetailsExpanded = !_isDetailsExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceWhite,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: const Icon(
                      Icons.tune_outlined,
                      color: Color(0xFF2C4E4E),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 15),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.l10n.recordsOptionalDetails,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                            color: Color(0xFF2C4E4E),
                          ),
                        ),
                        Text(
                          _titleController.text.isNotEmpty
                              ? '$_formattedDate • ${_titleController.text}'
                              : '$_formattedDate • ${context.l10n.recordsEnterTitleAndDescription}',
                          style: const TextStyle(
                            color: AppColors.textGrey,
                            fontSize: 11,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    _isDetailsExpanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                  ),
                ],
              ),
            ),
          ),
          if (_isDetailsExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(15, 0, 15, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Date Picker Row
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.calendar_month_outlined,
                              color: AppColors.primaryTeal,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Text(
                              context.l10n.recordsDateLabel,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: Color(0xFF2C4E4E),
                              ),
                            ),
                          ],
                        ),
                        TextButton(
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _selectedDate ?? DateTime.now(),
                              firstDate: DateTime(1980),
                              lastDate: DateTime.now().add(
                                const Duration(days: 7),
                              ),
                            );
                            if (picked != null) {
                              setState(() {
                                _selectedDate = picked;
                                _isDateUserModified = true;
                              });
                            }
                          },
                          child: Text(
                            _formattedDate,
                            style: const TextStyle(
                              color: AppColors.primaryTeal,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Title Field (Optional)
                  _buildStyledTextField(
                    controller: _titleController,
                    hint: context.l10n.recordsEnterRecordTitleHint,
                  ),
                  const SizedBox(height: 12),

                  // Doctor / Prescriber Field (Optional)
                  _buildStyledTextField(
                    controller: _doctorController,
                    hint: context.l10n.intelligenceDoctorLabel,
                    prefixIcon: Icons.person_outline,
                  ),
                  const SizedBox(height: 12),

                  // Hospital / Clinic Field (Optional)
                  _buildStyledTextField(
                    controller: _hospitalController,
                    hint: context.l10n.intelligenceHospitalLabel,
                    prefixIcon: Icons.local_hospital_outlined,
                  ),
                  const SizedBox(height: 12),

                  // Description / Notes Field (Optional)
                  _buildStyledTextField(
                    controller: _descController,
                    hint: context.l10n.recordsEnterRecordDescriptionHint,
                    maxLines: 3,
                  ),
                ],
              ),
            ),
        ],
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
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 5,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        onChanged: (value) => setState(() {}),
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon: prefixIcon != null
              ? Icon(prefixIcon, color: AppColors.primaryTeal, size: 18)
              : null,
          hintStyle: const TextStyle(color: Colors.grey, fontSize: 13),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 18,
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
      height: 45,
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
          style: const TextStyle(color: Colors.white),
        ),
      ),
    );
  }

  Widget _buildSaveButtonWidget() {
    final recordsCtrl = RecordsController();

    return ListenableBuilder(
      listenable: recordsCtrl,
      builder: (context, _) {
        if (recordsCtrl.isUploading) {
          final progressPercent = (recordsCtrl.uploadProgress * 100).toInt();
          return Column(
            children: [
              LinearProgressIndicator(
                value: recordsCtrl.uploadProgress > 0
                    ? recordsCtrl.uploadProgress
                    : null,
                backgroundColor: Colors.grey.shade200,
                color: AppColors.primaryTeal,
                minHeight: 8,
                borderRadius: BorderRadius.circular(4),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${context.l10n.recordsUploadingSecurely} $progressPercent%',
                    style: const TextStyle(fontSize: 13, color: Colors.black87),
                  ),
                  TextButton.icon(
                    onPressed: () => recordsCtrl.cancelUpload(),
                    icon: const Icon(
                      Icons.cancel_outlined,
                      size: 16,
                      color: Colors.red,
                    ),
                    label: Text(
                      context.l10n.commonCancel,
                      style: const TextStyle(color: Colors.red, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ],
          );
        }

        return SizedBox(
          width: double.infinity,
          height: 55,
          child: ElevatedButton(
            onPressed: _saveRecord,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.darkTeal,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15),
              ),
              elevation: 4,
            ),
            child: Text(
              context.l10n.recordsSaveButton,
              style: const TextStyle(
                color: AppColors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        );
      },
    );
  }
}
