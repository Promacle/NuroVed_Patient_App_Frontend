import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:intl_phone_field/intl_phone_field.dart';
import 'package:nuroved_patient/core/localization/app_localizations_extension.dart';

import '../../../core/utils/app_logger.dart';
import '../../../core/utils/platform_file.dart';
import '../../../core/utils/validators.dart';
import '../controllers/profile_controller.dart';

class EditProfileScreen extends StatefulWidget {
  final Map<String, dynamic> initialData;
  const EditProfileScreen({super.key, required this.initialData});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  late TextEditingController _nameController,
      _emailController,
      _dobController,
      _heightController,
      _weightController,
      _phoneController;

  static const List<String> _standardGenders = ["Male", "Female", "Other"];
  final List<TextEditingController> _allergyControllers = [];
  final List<TextEditingController> _chronicControllers = [];
  String? _selectedGender;
  dynamic _initialRawGender;
  bool _isGenderModified = false;
  String _selectedBloodGroup = "B+";
  AppPlatformFile? _selectedImage;
  String _completePhoneNumber = "";

  Future<void> _pickImage() async {
    final ImagePicker picker = ImagePicker();
    try {
      final XFile? pickedFile = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1000,
        maxHeight: 1000,
        imageQuality: 85,
      );

      if (pickedFile != null) {
        final platformFile = await AppPlatformFile.fromXFile(pickedFile);
        final validationResult = ProfileController.instance
            .validateProfilePhoto(platformFile);

        validationResult.when(
          success: (validFile) {
            setState(() {
              _selectedImage = validFile;
            });
          },
          failure: (failure) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(failure.message),
                  backgroundColor: Colors.red,
                ),
              );
            }
          },
        );
      }
    } catch (e) {
      AppLogger.error("Error picking image", e);
    }
  }

  @override
  void initState() {
    super.initState();
    final data = widget.initialData;
    _nameController = TextEditingController(
      text: data['name'] == 'Not provided' ? '' : (data['name'] ?? ''),
    );
    _emailController = TextEditingController(
      text: data['email'] == 'Not provided' ? '' : (data['email'] ?? ''),
    );
    _phoneController = TextEditingController(
      text: data['phone'] == 'Not provided' ? '' : (data['phone'] ?? ''),
    );
    _dobController = TextEditingController(
      text: data['dob'] == 'Not provided' ? '' : (data['dob'] ?? ''),
    );
    _heightController = TextEditingController(
      text: data['height'] == 'Not provided' ? '' : (data['height'] ?? ''),
    );
    _weightController = TextEditingController(
      text: data['weight'] == 'Not provided' ? '' : (data['weight'] ?? ''),
    );
    _initialRawGender = data['gender'];
    _isGenderModified = false;
    final rawGender = (_initialRawGender ?? '').toString().trim();
    if (rawGender.isEmpty || rawGender == 'Not provided') {
      _selectedGender = null;
    } else {
      final matched = _standardGenders.firstWhere(
        (g) => g.toLowerCase() == rawGender.toLowerCase(),
        orElse: () => '',
      );
      _selectedGender = matched.isNotEmpty ? matched : rawGender;
    }
    _selectedBloodGroup = data['blood'] == 'Not provided'
        ? 'O+'
        : (data['blood'] ?? 'O+');
    _selectedImage = data['imageFile'];

    for (var a in (data['allergies'] ?? [])) {
      _allergyControllers.add(TextEditingController(text: a));
    }
    for (var c in (data['chronicConditions'] ?? [])) {
      _chronicControllers.add(TextEditingController(text: c));
    }
  }

  // FIXED NAVIGATION: Clears stack and pushes to a specific route (Home/Dashboard)
  // to ensure user lands on the Profile tab correctly.
  void _finalSaveAndNavigate() {
    final nameError = Validators.validateFullName(_nameController.text);
    if (nameError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(nameError), backgroundColor: Colors.red),
      );
      return;
    }

    final emailError = Validators.validateEmail(_emailController.text);
    if (emailError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(emailError), backgroundColor: Colors.red),
      );
      return;
    }

    final phone = _completePhoneNumber.isNotEmpty
        ? _completePhoneNumber
        : _phoneController.text;
    if (phone.isNotEmpty) {
      final phoneError = Validators.validatePhone(phone);
      if (phoneError != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(phoneError), backgroundColor: Colors.red),
        );
        return;
      }
    }

    if (_dobController.text.isNotEmpty) {
      final dobError = Validators.validateDateOfBirth(_dobController.text);
      if (dobError != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(dobError), backgroundColor: Colors.red),
        );
        return;
      }
    }

    if (_heightController.text.isNotEmpty) {
      final heightError = Validators.validateNumericMeasurement(
        _heightController.text,
        min: 20,
        max: 300,
        fieldName: 'Height',
      );
      if (heightError != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(heightError), backgroundColor: Colors.red),
        );
        return;
      }
    }

    if (_weightController.text.isNotEmpty) {
      final weightError = Validators.validateNumericMeasurement(
        _weightController.text,
        min: 1,
        max: 500,
        fieldName: 'Weight',
      );
      if (weightError != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(weightError), backgroundColor: Colors.red),
        );
        return;
      }
    }

    final updatedData = {
      'name': _nameController.text,
      'email': _emailController.text,
      'phone': phone,
      'dob': _dobController.text,
      'height': _heightController.text,
      'weight': _weightController.text,
      'gender': _isGenderModified ? _selectedGender : _initialRawGender,
      'blood': _selectedBloodGroup,
      'imageFile': _selectedImage,
      'allergies': _allergyControllers
          .map((e) => e.text)
          .where((t) => t.isNotEmpty)
          .toList(),
      'chronicConditions': _chronicControllers
          .map((e) => e.text)
          .where((t) => t.isNotEmpty)
          .toList(),
    };

    // This returns the Map back to the ProfileController/ProfileScreen
    Navigator.of(context).pop(updatedData);
  }

  List<String> get _genderDropdownItems {
    final items = <String>[..._standardGenders];
    if (_selectedGender != null &&
        _selectedGender!.isNotEmpty &&
        _selectedGender != 'Not provided' &&
        !items.contains(_selectedGender)) {
      items.add(_selectedGender!);
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF3F7F5),
      body: SingleChildScrollView(
        child: Column(
          children: [
            _buildBeautifulHeader(),
            const SizedBox(height: 10),
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 15),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFFE8F1ED),
                borderRadius: BorderRadius.circular(30),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 10,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(child: _buildAvatarPicker()),
                  const SizedBox(height: 25),
                  _buildSharpField(
                    _nameController,
                    context.l10n.familyFieldName,
                    keyboardType: TextInputType.name,
                    textCapitalization: TextCapitalization.words,
                  ),
                  _buildSharpField(
                    _emailController,
                    context.l10n.loginEmailLabel,
                    keyboardType: TextInputType.emailAddress,
                  ),

                  // NEW: Phone Number with Country Code
                  _buildPhoneField(),

                  _buildDateField(),
                  Row(
                    children: [
                      Expanded(
                        child: _buildDropdown(
                          _selectedGender,
                          _genderDropdownItems,
                          (val) => setState(() {
                            _isGenderModified = true;
                            _selectedGender = val;
                          }),
                          hint: context.l10n.familyFieldGender,
                        ),
                      ),
                      const SizedBox(width: 15),
                      Expanded(
                        child: _buildDropdown(_selectedBloodGroup, [
                          "A+",
                          "B+",
                          "O+",
                          "AB+",
                          "A-",
                          "B-",
                          "O-",
                          "AB-",
                        ], (val) => setState(() => _selectedBloodGroup = val!)),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: _buildSharpField(
                          _heightController,
                          context.l10n.profileMetricHeight,
                          suffix: "Cm",
                          keyboardType: TextInputType.number,
                        ),
                      ),
                      const SizedBox(width: 15),
                      Expanded(
                        child: _buildSharpField(
                          _weightController,
                          context.l10n.profileMetricWeight,
                          suffix: "Kg",
                          keyboardType: TextInputType.number,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    context.l10n.profileKnownAllergies,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 18,
                      color: Color(0xFF2C4E4E),
                    ),
                  ),
                  ..._buildDynamicFields(_allergyControllers),
                  _buildAddButton(
                    () => setState(
                      () => _allergyControllers.add(TextEditingController()),
                    ),
                  ),
                  const SizedBox(height: 15),
                  Text(
                    context.l10n.profileChronicCondition,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 18,
                      color: Color(0xFF2C4E4E),
                    ),
                  ),
                  ..._buildDynamicFields(_chronicControllers),
                  _buildAddButton(
                    () => setState(
                      () => _chronicControllers.add(TextEditingController()),
                    ),
                  ),
                  const SizedBox(height: 30),
                  _buildSaveButton(),
                ],
              ),
            ),
            const SizedBox(height: 150),
          ],
        ),
      ),
    );
  }

  Widget _buildPhoneField() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: IntlPhoneField(
        controller: _phoneController,
        decoration: InputDecoration(
          hintText: context.l10n.loginPhoneLabel,
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: BorderSide.none,
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 16,
          ),
        ),
        initialCountryCode: 'IN', // Default to India, change as needed
        onChanged: (phone) {
          _completePhoneNumber = phone.completeNumber;
        },
      ),
    );
  }

  Widget _buildBeautifulHeader() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 60, 20, 30),
      decoration: const BoxDecoration(
        color: Color(0xFFE1ECE7),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(40)),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: context.l10n.commonBack,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: const Icon(
              Icons.arrow_back_ios_new,
              color: Color(0xFF2C4E4E),
              size: 22,
            ),
            onPressed: () {
              Navigator.of(context).pop();
            },
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              context.l10n.profileEditTitle,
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
    );
  }

  Widget _buildAvatarPicker() {
    return Stack(
      children: [
        Container(
          height: 110,
          width: 110,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(30),
            boxShadow: [
              BoxShadow(
                color: Colors.black12,
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(30),
            child: _selectedImage?.bytes != null
                ? Image.memory(
                    _selectedImage!.bytes!,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) =>
                        Icon(Icons.person, size: 60, color: Colors.grey.shade400),
                  )
                : Icon(Icons.person, size: 60, color: Colors.grey.shade400),
          ),
        ),
        Positioned(
          right: -2,
          bottom: -2,
          child: GestureDetector(
            onTap: _pickImage,
            child: const CircleAvatar(
              radius: 18,
              backgroundColor: Color(0xFF81C7AD),
              child: Icon(Icons.camera_alt, size: 16, color: Colors.white),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSharpField(
    TextEditingController c,
    String hint, {
    String? suffix,
    IconData? icon,
    TextInputType? keyboardType,
    TextCapitalization textCapitalization = TextCapitalization.none,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: c,
        keyboardType: keyboardType,
        textCapitalization: textCapitalization,
        decoration: InputDecoration(
          hintText: hint,
          suffixText: suffix,
          suffixIcon: icon != null
              ? Icon(icon, color: const Color(0xFF2C4E4E), size: 20)
              : null,
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: BorderSide.none,
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 16,
          ),
        ),
      ),
    );
  }

  Widget _buildDateField() {
    return GestureDetector(
      onTap: () async {
        DateTime? picked = await showDatePicker(
          context: context,
          initialDate: DateTime(2007, 5, 2),
          firstDate: DateTime(1900),
          lastDate: DateTime.now(),
        );
        if (picked != null) {
          setState(
            () => _dobController.text = DateFormat('dd/MM/yyyy').format(picked),
          );
        }
      },
      child: AbsorbPointer(
        child: _buildSharpField(
          _dobController,
          context.l10n.familyFieldDob,
          icon: Icons.calendar_today_outlined,
        ),
      ),
    );
  }

  Widget _buildDropdown(
    String? value,
    List<String> items,
    ValueChanged<String?> onChanged, {
    String? hint,
  }) {
    // 1. Ensure unique items while preserving insertion order
    final uniqueItems = <String>[];
    for (final item in items) {
      if (!uniqueItems.contains(item)) {
        uniqueItems.add(item);
      }
    }

    // 2. Ensure selected value matches exactly one item if non-null
    String? effectiveValue = value;
    if (effectiveValue != null) {
      if (!uniqueItems.contains(effectiveValue)) {
        final matched = uniqueItems.firstWhere(
          (item) => item.toLowerCase() == effectiveValue!.toLowerCase(),
          orElse: () => '',
        );
        if (matched.isNotEmpty) {
          effectiveValue = matched;
        } else if (effectiveValue.isNotEmpty && effectiveValue != 'Not provided') {
          uniqueItems.add(effectiveValue);
        } else {
          effectiveValue = null;
        }
      }
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(15),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: effectiveValue,
          hint: hint != null
              ? Text(
                  hint,
                  style: const TextStyle(
                    color: Color(0xFF2C4E4E),
                    fontSize: 16,
                  ),
                )
              : null,
          isExpanded: true,
          icon: const Icon(
            Icons.keyboard_arrow_down_rounded,
            color: Color(0xFF2C4E4E),
          ),
          items: uniqueItems
              .map((e) => DropdownMenuItem<String>(value: e, child: Text(e)))
              .toList(),
          onChanged: (val) {
            if (val != null) {
              onChanged(val);
            }
          },
        ),
      ),
    );
  }

  List<Widget> _buildDynamicFields(List<TextEditingController> controllers) {
    return controllers.asMap().entries.map((entry) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: TextField(
          controller: entry.value,
          decoration: InputDecoration(
            filled: true,
            fillColor: Colors.white,
            suffixIcon: IconButton(
              icon: const Icon(Icons.delete_outline, color: Color(0xFF1E4D4D)),
              onPressed: () => setState(() => controllers.removeAt(entry.key)),
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(15),
              borderSide: BorderSide.none,
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 16,
            ),
          ),
        ),
      );
    }).toList();
  }

  Widget _buildAddButton(VoidCallback onTap) {
    return Center(
      child: TextButton(
        onPressed: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(25),
          ),
          child: Text(
            "+ ${context.l10n.commonAdd}",
            style: const TextStyle(
              color: Color(0xFF81C7AD),
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSaveButton() {
    return SizedBox(
      width: double.infinity,
      height: 55,
      child: ElevatedButton(
        onPressed:
            _finalSaveAndNavigate, // This calls the function that pops the data
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF81C7AD),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
          elevation: 0,
        ),
        child: Text(
          context.l10n.commonSave,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}
