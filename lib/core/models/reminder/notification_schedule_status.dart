/// Lifecycle and delivery status of a scheduled reminder occurrence.
enum NotificationScheduleStatus {
  /// Occurrence is planned in the scheduling horizon but not yet submitted to the OS.
  pending,

  /// Active and successfully registered with the native OS notification queue.
  scheduled,

  /// Persisted in the reminder registry, but external alert could not be scheduled
  /// because the user denied notification permissions.
  permissionDenied,

  /// Fired and presented by the OS.
  delivered,

  /// The patient or caregiver performed an action (e.g. marked taken/confirmed).
  actionTaken,

  /// Dismissed without clinical action.
  dismissed,

  /// Cancelled due to reminder edit, deletion, or explicit disablement.
  cancelled,

  /// The scheduled time elapsed while the device was off or the app was inactive.
  expired,

  /// Attempted to register with system scheduler, but failed due to OS error.
  failed,
}
