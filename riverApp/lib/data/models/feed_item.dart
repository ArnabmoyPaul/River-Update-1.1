/// One report as served by GET /api/feed (and cached in feed_cache).
class FeedItem {
  const FeedItem({
    required this.reportUuid,
    required this.userId,
    this.userName,
    required this.shelterCode,
    this.shelterName,
    this.district,
    required this.majorTaskName,
    this.subTaskNames = const [],
    this.comments,
    this.photoUrls = const [],
    this.photoCaptions = const [],
    required this.uploadedAt,
    this.latitude,
    this.longitude,
  });

  factory FeedItem.fromJson(Map<String, Object?> json) => FeedItem(
        reportUuid: json['report_uuid'] as String,
        userId: json['user_id'] as String? ?? '',
        userName: json['user_name'] as String?,
        shelterCode: json['shelter_code'] as String? ?? '',
        shelterName: json['shelter_name'] as String?,
        district: json['district'] as String?,
        majorTaskName: json['major_task_name'] as String? ?? 'Unknown task',
        subTaskNames: [
          for (final s in json['sub_task_names'] as List? ?? const []) '$s'
        ],
        comments: json['comments'] as String?,
        photoUrls: [
          for (final p in json['photo_urls'] as List? ?? const []) '$p'
        ],
        photoCaptions: [
          for (final c in json['photo_captions'] as List? ?? const []) '$c'
        ],
        uploadedAt: DateTime.tryParse('${json['uploaded_at']}') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        // mysql2 serializes DECIMAL as string; tryParse covers both.
        latitude: double.tryParse('${json['latitude']}'),
        longitude: double.tryParse('${json['longitude']}'),
      );

  final String reportUuid;
  final String userId;
  final String? userName;
  final String shelterCode;
  final String? shelterName;
  final String? district;
  final String majorTaskName;
  final List<String> subTaskNames;
  final String? comments;
  final List<String> photoUrls; // server-relative, e.g. /uploads/x.jpg
  final List<String> photoCaptions; // parallel to photoUrls ('' = none)
  final DateTime uploadedAt;
  final double? latitude;
  final double? longitude;

  int get photoCount => photoUrls.length;
  bool get hasLocation => latitude != null && longitude != null;

  /// Caption for photo [i]; empty when absent (old cache entries too).
  String captionAt(int i) => i < photoCaptions.length ? photoCaptions[i] : '';

  Map<String, Object?> toJson() => {
        'report_uuid': reportUuid,
        'user_id': userId,
        'user_name': userName,
        'shelter_code': shelterCode,
        'shelter_name': shelterName,
        'district': district,
        'major_task_name': majorTaskName,
        'sub_task_names': subTaskNames,
        'comments': comments,
        'photo_urls': photoUrls,
        'photo_captions': photoCaptions,
        'uploaded_at': uploadedAt.toIso8601String(),
        'latitude': latitude,
        'longitude': longitude,
      };
}
