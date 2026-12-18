import 'package:flutter/foundation.dart';

/// Represents the status of a mutual family connection request.
enum ConnectionRequestStatus {
  pending,
  accepted,
  rejected,
  cancelled;

  static ConnectionRequestStatus fromString(String value) {
    switch (value.toLowerCase()) {
      case 'accepted':
        return ConnectionRequestStatus.accepted;
      case 'rejected':
        return ConnectionRequestStatus.rejected;
      case 'cancelled':
        return ConnectionRequestStatus.cancelled;
      case 'pending':
      default:
        return ConnectionRequestStatus.pending;
    }
  }

  String toDbString() => name;
}

/// Strongly-typed immutable domain model for a mutual Family Care Connection request.
@immutable
class FamilyConnectionRequest {
  final String id;
  final String senderId;
  final String senderName;
  final String senderNurovedId;
  final String? senderPhotoUrl;
  final String recipientId;
  final String recipientName;
  final String recipientNurovedId;
  final String relation;
  final ConnectionRequestStatus status;
  final DateTime createdAt;
  final DateTime? updatedAt;

  const FamilyConnectionRequest({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.senderNurovedId,
    this.senderPhotoUrl,
    required this.recipientId,
    required this.recipientName,
    required this.recipientNurovedId,
    required this.relation,
    required this.status,
    required this.createdAt,
    this.updatedAt,
  });

  FamilyConnectionRequest copyWith({
    String? id,
    String? senderId,
    String? senderName,
    String? senderNurovedId,
    String? senderPhotoUrl,
    String? recipientId,
    String? recipientName,
    String? recipientNurovedId,
    String? relation,
    ConnectionRequestStatus? status,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return FamilyConnectionRequest(
      id: id ?? this.id,
      senderId: senderId ?? this.senderId,
      senderName: senderName ?? this.senderName,
      senderNurovedId: senderNurovedId ?? this.senderNurovedId,
      senderPhotoUrl: senderPhotoUrl ?? this.senderPhotoUrl,
      recipientId: recipientId ?? this.recipientId,
      recipientName: recipientName ?? this.recipientName,
      recipientNurovedId: recipientNurovedId ?? this.recipientNurovedId,
      relation: relation ?? this.relation,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'sender_id': senderId,
      'sender_name': senderName,
      'sender_nuroved_id': senderNurovedId,
      'sender_photo_url': senderPhotoUrl,
      'recipient_id': recipientId,
      'recipient_name': recipientName,
      'recipient_nuroved_id': recipientNurovedId,
      'relation': relation,
      'status': status.toDbString(),
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt?.toIso8601String(),
    };
  }

  factory FamilyConnectionRequest.fromMap(Map<String, dynamic> map) {
    return FamilyConnectionRequest(
      id: map['id']?.toString() ?? '',
      senderId: map['sender_id']?.toString() ?? '',
      senderName: map['sender_name']?.toString() ?? 'NuroVed User',
      senderNurovedId: map['sender_nuroved_id']?.toString() ?? '',
      senderPhotoUrl: map['sender_photo_url']?.toString(),
      recipientId: map['recipient_id']?.toString() ?? '',
      recipientName: map['recipient_name']?.toString() ?? 'NuroVed User',
      recipientNurovedId: map['recipient_nuroved_id']?.toString() ?? '',
      relation: map['relation']?.toString() ?? 'Relative',
      status: ConnectionRequestStatus.fromString(
        map['status']?.toString() ?? 'pending',
      ),
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
      updatedAt: map['updated_at'] != null
          ? DateTime.tryParse(map['updated_at'].toString())
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FamilyConnectionRequest &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          senderId == other.senderId &&
          recipientId == other.recipientId &&
          status == other.status;

  @override
  int get hashCode =>
      id.hashCode ^ senderId.hashCode ^ recipientId.hashCode ^ status.hashCode;
}
