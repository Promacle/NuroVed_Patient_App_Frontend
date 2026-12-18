import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:nuroved_patient/core/localization/app_localizations_extension.dart';
import 'package:nuroved_patient/core/theme/app_colors.dart';
import 'package:nuroved_patient/core/utils/app_logger.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';

import '../controllers/family_controller.dart';
import '../widgets/family_form_fields.dart';

class AddFamilyMemberScreen extends StatefulWidget {
  const AddFamilyMemberScreen({super.key});

  @override
  State<AddFamilyMemberScreen> createState() => _AddFamilyMemberScreenState();
}

class _AddFamilyMemberScreenState extends State<AddFamilyMemberScreen> {
  final FamilyController _controller = FamilyController();
  bool _isSubmitting = false;

  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _relationController = TextEditingController();
  final TextEditingController _dobController = TextEditingController();
  final TextEditingController _heightController = TextEditingController();
  final TextEditingController _weightController = TextEditingController();
  final List<TextEditingController> _allergyControllers = [];
  final List<TextEditingController> _chronicControllers = [];

  String _selectedGender = "Female";
  String _selectedBloodGroup = "B+";
  AppPlatformFile? _selectedImage;

  Future<void> _pickImage() async {
    final ImagePicker picker = ImagePicker();
    try {
      final XFile? image = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1000,
        maxHeight: 1000,
        imageQuality: 85,
      );
      if (image != null) {
        final platformFile = await AppPlatformFile.fromXFile(image);
        final validationResult = _controller.validateFamilyPhoto(platformFile);
        validationResult.when(
          success: (validFile) {
            setState(() => _selectedImage = validFile);
          },
          failure: (failure) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(failure.message),
                  backgroundColor: Colors.redAccent,
                ),
              );
            }
          },
        );
      }
    } catch (e) {
      AppLogger.error('Error picking family member image', e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      body: SingleChildScrollView(
        child: Column(
          children: [
            _buildHeader(context),
            const SizedBox(height: 20),
            _buildMainCard(),
            const SizedBox(height: 150),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 50, 20, 25),
      decoration: const BoxDecoration(
        color: AppColors.mintBackground,
        borderRadius: BorderRadius.only(
          bottomLeft: Radius.circular(40),
          bottomRight: Radius.circular(40),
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
                          color: AppColors.white,
                          size: 20,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 15),
              Expanded(
                child: Text(
                  context.l10n.familyAddProfileTitle,
                  style: const TextStyle(
                    fontSize: 28,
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
            padding: const EdgeInsets.only(left: 48),
            child: Text(
              context.l10n.familyAddProfileSubtitle,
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

  Widget _buildMainCard() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.mintBackground.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(35),
      ),
      child: Column(
        children: [
          _buildAvatarSection(),
          const SizedBox(height: 25),
          FamilyFormFields.buildTextField(
            controller: _nameController,
            hint: context.l10n.familyEnterNameHint,
          ),
          _buildRelationRow(),
          FamilyFormFields.buildDatePicker(
            context: context,
            controller: _dobController,
            enabled: true,
            onDateSelected: () => setState(() {}),
          ),
          Row(
            children: [
              Expanded(
                child: FamilyFormFields.buildDropdown(
                  value: _selectedGender,
                  items: ["Male", "Female", "Other"],
                  onChanged: (val) => setState(() => _selectedGender = val!),
                ),
              ),
              const SizedBox(width: 15),
              Expanded(
                child: FamilyFormFields.buildDropdown(
                  value: _selectedBloodGroup,
                  items: ["A+", "B+", "O+", "AB+", "A-", "B-", "O-", "AB-"],
                  onChanged: (val) =>
                      setState(() => _selectedBloodGroup = val!),
                ),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: FamilyFormFields.buildTextField(
                  controller: _heightController,
                  hint: context.l10n.profileMetricHeight,
                ),
              ),
              const SizedBox(width: 15),
              Expanded(
                child: FamilyFormFields.buildTextField(
                  controller: _weightController,
                  hint: context.l10n.profileMetricWeight,
                ),
              ),
            ],
          ),
          const SizedBox(height: 15),
          _buildDynamicList(
            context.l10n.profileKnownAllergies,
            _allergyControllers,
          ),
          const SizedBox(height: 15),
          _buildDynamicList(
            context.l10n.profileChronicCondition,
            _chronicControllers,
          ),
          const SizedBox(height: 30),
          _buildAddButton(),
        ],
      ),
    );
  }

  Widget _buildAvatarSection() {
    return Stack(
      children: [
        Container(
          height: 90,
          width: 90,
          decoration: BoxDecoration(
            color: AppColors.white,
            borderRadius: BorderRadius.circular(25),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(25),
            child: _selectedImage?.bytes != null
                ? Image.memory(
                    _selectedImage!.bytes!,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) =>
                        Icon(Icons.person, size: 50, color: Colors.grey.shade400),
                  )
                : Icon(Icons.person, size: 50, color: Colors.grey.shade400),
          ),
        ),
        Positioned(
          right: 2,
          bottom: 2,
          child: GestureDetector(
            onTap: _pickImage,
            child: Container(
              padding: const EdgeInsets.all(5),
              decoration: const BoxDecoration(
                color: AppColors.sageGreen,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.edit_note,
                color: AppColors.white,
                size: 18,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRelationRow() {
    return Row(
      children: [
        Text(
          "${context.l10n.familyRelationLabel}: ",
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            color: Color(0xFF2C4E4E),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FamilyFormFields.buildTextField(
            controller: _relationController,
            hint: context.l10n.familyEnterRelationHint,
          ),
        ),
      ],
    );
  }

  Widget _buildDynamicList(
    String title,
    List<TextEditingController> controllers,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: Color(0xFF2C4E4E),
          ),
        ),
        const SizedBox(height: 10),
        ...controllers.asMap().entries.map(
          (entry) => FamilyFormFields.buildTextField(
            controller: entry.value,
            hint: "",
            suffixIcon: IconButton(
              icon: const Icon(Icons.delete_outline, color: Color(0xFF1E4D4D)),
              onPressed: () => setState(() => controllers.removeAt(entry.key)),
            ),
          ),
        ),
        Center(
          child: GestureDetector(
            onTap: () =>
                setState(() => controllers.add(TextEditingController())),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.white,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                "+ ${context.l10n.commonAdd}",
                style: const TextStyle(
                  color: AppColors.sageGreen,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAddButton() {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: ElevatedButton(
        onPressed: _isSubmitting
            ? null
            : () async {
                if (_nameController.text.trim().isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(context.l10n.familyEnterNameError)),
                  );
                  return;
                }

                setState(() => _isSubmitting = true);

                final result = await _controller.addFamilyMember({
                  'name': _nameController.text.trim(),
                  'relation': _relationController.text.trim(),
                  'dob': _dobController.text.trim(),
                  'gender': _selectedGender,
                  'blood': _selectedBloodGroup,
                  'height': _heightController.text.trim(),
                  'weight': _weightController.text.trim(),
                  'allergies': _allergyControllers
                      .map((c) => c.text.trim())
                      .where((t) => t.isNotEmpty)
                      .toList(),
                  'chronicConditions': _chronicControllers
                      .map((c) => c.text.trim())
                      .where((t) => t.isNotEmpty)
                      .toList(),
                  'imageFile': _selectedImage,
                  'image': null,
                });

                if (!mounted) return;

                if (result.isSuccess) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(context.l10n.familyMemberAddedSuccess),
                      backgroundColor: AppColors.primaryTeal,
                    ),
                  );
                  Navigator.pop(context);
                } else {
                  setState(() => _isSubmitting = false);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        result.failureOrNull?.message ??
                            context.l10n.familyMemberAddFailed(""),
                      ),
                      backgroundColor: Colors.redAccent,
                    ),
                  );
                }
              },
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.sageGreen,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
        ),
        child: _isSubmitting
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  color: AppColors.white,
                  strokeWidth: 2,
                ),
              )
            : Text(
                context.l10n.familyAddNewProfileButton,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: AppColors.white,
                ),
              ),
      ),
    );
  }
}
