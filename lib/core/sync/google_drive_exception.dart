/// Google Drive problem with a message that can be shown to the user as is.
class GoogleDriveException extends StateError {
  GoogleDriveException(super.message);

  @override
  String toString() => message;
}
