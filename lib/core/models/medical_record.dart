import 'package:flutter/foundation.dart';
import '../services/intelligence/clinical_extraction_models.dart';
import '../utils/date_parser.dart';
import '../utils/uuid_generator.dart';

/// Strongly-typed immutable domain model for medical records and diagnostic files.
@immutable
class MedicalRecord {
  final String id;
  final String userId;
  final String subjectId;
  final String profileName;
  final String title;
  final String recordType;
  final String date;
  final String? doctorName;
  final String? hospitalName;
  final String? description;
  final String? storagePath;
  final String? fileName;
  final String? mimeType;
  final int? fileSize;
  final String?
  fileUrl; // Cached short-lived signed URL (never a public URL or local path)
  final ExtractedDocumentData? extractedData;
  final String extractionStatus;
  final String? fileHash;
  final String? linkedVisitId;
  final String timelineStatus; // 'pending', 'synced', 'needs_date_review', 'skipped_no_encounter', 'failed'
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? deletedAt;

  const MedicalRecord({
    required this.id,
    this.userId = '',
    this.subjectId = '',
    required this.profileName,
    required this.title,
    required this.recordType,
    required this.date,
    this.doctorName,
    this.hospitalName,
    this.description,
    this.storagePath,
    this.fileName,
    this.mimeType,
    this.fileSize,
    this.fileUrl,
    this.extractedData,
    this.extractionStatus = 'completed',
    this.fileHash,
    this.linkedVisitId,
    this.timelineStatus = 'pending',
    this.createdAt,
    this.updatedAt,
    this.deletedAt,
  });

  bool get isDeleted => deletedAt != null;

  /// Effective clinical date priority: encounter > prescription > report > result > admission.
  /// Strictly avoids upload timestamp fallback.
  DateTime? get effectiveMedicalDate =>
      extractedData?.effectiveMedicalDate ?? DateParser.parse(date);

  /// Whether a trustworthy medical encounter/report date was detected.
  bool get hasVerifiedMedicalDate =>
      effectiveMedicalDate != null && !isDateAmbiguous;

  /// Confidently extracted medical document report date, if detected.
  DateTime? get documentDate => extractedData?.reportDate;

  /// Whether the date found on the document is ambiguous (e.g. 03/09/2025 without day/month hint).
  bool get isDateAmbiguous => extractedData?.isDateAmbiguous ?? false;

  /// The raw date string as printed on the original document.
  String? get rawDocumentDateText => extractedData?.rawReportDateText;

  /// Safe date for grouping/sorting with explicit precedence:
  /// 1. Confirmed clinical document date
  /// 2. User-entered date
  /// 3. Upload timestamp (createdAt)
  DateTime get safeRecordDate {
    return effectiveMedicalDate ??
        documentDate ??
        DateParser.parse(date) ??
        createdAt ??
        DateTime.now();
  }

  MedicalRecord copyWith({
    String? id,
    String? userId,
    String? subjectId,
    String? profileName,
    String? title,
    String? recordType,
    String? date,
    String? doctorName,
    String? hospitalName,
    String? description,
    String? storagePath,
    String? fileName,
    String? mimeType,
    int? fileSize,
    String? fileUrl,
    ExtractedDocumentData? extractedData,
    String? extractionStatus,
    String? fileHash,
    String? linkedVisitId,
    String? timelineStatus,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? deletedAt,
  }) {
    return MedicalRecord(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      subjectId: subjectId ?? this.subjectId,
      profileName: profileName ?? this.profileName,
      title: title ?? this.title,
      recordType: recordType ?? this.recordType,
      date: date ?? this.date,
      doctorName: doctorName ?? this.doctorName,
      hospitalName: hospitalName ?? this.hospitalName,
      description: description ?? this.description,
      storagePath: storagePath ?? this.storagePath,
      fileName: fileName ?? this.fileName,
      mimeType: mimeType ?? this.mimeType,
      fileSize: fileSize ?? this.fileSize,
      fileUrl: fileUrl ?? this.fileUrl,
      extractedData: extractedData ?? this.extractedData,
      extractionStatus: extractionStatus ?? this.extractionStatus,
      fileHash: fileHash ?? this.fileHash,
      linkedVisitId: linkedVisitId ?? this.linkedVisitId,
      timelineStatus: timelineStatus ?? this.timelineStatus,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: deletedAt ?? this.deletedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'user_id': userId,
      'subject_id': subjectId,
      'profile': profileName,
      'title': title,
      'type': recordType,
      'date': date,
      'doctor': doctorName,
      'hospital': hospitalName,
      'description': description,
      'storage_path': storagePath,
      'file_name': fileName,
      'mime_type': mimeType,
      'file_size': fileSize,
      'file_url': fileUrl,
      'extracted_data': extractedData?.toMap(),
      'extraction_status': extractionStatus,
      'file_hash': fileHash,
      'linked_visit_id': linkedVisitId,
      'timeline_status': timelineStatus,
      'created_at': createdAt?.toIso8601String(),
      'updated_at': updatedAt?.toIso8601String(),
      'deleted_at': deletedAt?.toIso8601String(),
    };
  }

  factory MedicalRecord.fromMap(Map<String, dynamic> map) {
    ExtractedDocumentData? parsedExtracted;
    if (map['extracted_data'] != null && map['extracted_data'] is Map) {
      try {
        parsedExtracted = ExtractedDocumentData.fromMap(
          Map<String, dynamic>.from(map['extracted_data'] as Map),
        );
      } catch (_) {}
    }

    return MedicalRecord(
      id: map['id']?.toString() ?? UuidGenerator.v4(),
      userId: (map['user_id'] ?? map['userId'])?.toString() ?? '',
      subjectId:
          (map['subject_id'] ?? map['subjectId'] ?? map['family_member_id'])
              ?.toString() ??
          '',
      profileName:
          (map['profile'] ?? map['profile_name'])?.toString() ?? 'Self',
      title: map['title']?.toString() ?? 'Untitled Record',
      recordType: (map['type'] ?? map['record_type'])?.toString() ?? 'Other',
      date: map['date']?.toString() ?? '',
      doctorName: (map['doctor'] ?? map['doctor_name'])?.toString(),
      hospitalName: (map['hospital'] ?? map['hospital_name'])?.toString(),
      description: (map['description'] ?? map['sub'])?.toString(),
      storagePath: (map['storage_path'] ?? map['storagePath'])?.toString(),
      fileName: (map['file_name'] ?? map['fileName'])?.toString(),
      mimeType: (map['mime_type'] ?? map['mimeType'])?.toString(),
      fileSize: map['file_size'] is int
          ? map['file_size'] as int
          : (map['fileSize'] is int ? map['fileSize'] as int : null),
      fileUrl: (map['file_url'] ?? map['fileUrl'])?.toString(),
      extractedData: parsedExtracted,
      extractionStatus:
          map['extraction_status']?.toString() ??
          parsedExtracted?.extractionStatus ??
          'completed',
      fileHash: map['file_hash']?.toString(),
      linkedVisitId: (map['linked_visit_id'] ?? map['linkedVisitId'])?.toString(),
      timelineStatus:
          (map['timeline_status'] ?? map['timelineStatus'])?.toString() ??
          'pending',
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString())
          : null,
      updatedAt: map['updated_at'] != null
          ? DateTime.tryParse(map['updated_at'].toString())
          : null,
      deletedAt: map['deleted_at'] != null
          ? DateTime.tryParse(map['deleted_at'].toString())
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MedicalRecord &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          title == other.title &&
          date == other.date;

  @override
  int get hashCode => id.hashCode ^ title.hashCode ^ date.hashCode;

  @override
  String toString() =>
      'MedicalRecord(id: $id, title: $title, date: $date, path: $storagePath)';
}
