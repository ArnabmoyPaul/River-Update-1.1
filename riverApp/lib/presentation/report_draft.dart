/// In-memory draft of the report being composed across the wizard screens.
/// ponytail: plain mutable singleton; promote to a Cubit/ChangeNotifier if
/// screens ever need to react to each other's changes.
class ReportDraft {
  ReportDraft._();

  static final ReportDraft instance = ReportDraft._();

  String? shelterCode;
  int? majorTaskId;
  final List<int> subTaskIds = [];
  String comments = '';
  final List<DraftPhoto> photos = [];

  void reset() {
    shelterCode = null;
    majorTaskId = null;
    subTaskIds.clear();
    comments = '';
    photos.clear();
  }
}

/// A photo attached to the draft; persisted to the photos table on submit.
class DraftPhoto {
  DraftPhoto(this.path);

  String path;
  String caption = '';
}

