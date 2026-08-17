class Photo {
  const Photo({
    required this.id,
    required this.reportUuid,
    required this.localPath,
    this.caption,
    this.latitude,
    this.longitude,
    required this.timestamp,
    this.uploadedUrl,
    this.isUploaded = false,
  });

  final String id;
  final String reportUuid;
  final String localPath;
  final String? caption;
  final double? latitude;
  final double? longitude;
  final DateTime timestamp;
  final String? uploadedUrl;
  final bool isUploaded;

  factory Photo.fromMap(Map<String, Object?> m) => Photo(
        id: m['id'] as String,
        reportUuid: m['report_uuid'] as String,
        localPath: m['local_path'] as String,
        caption: m['caption'] as String?,
        latitude: m['latitude'] as double?,
        longitude: m['longitude'] as double?,
        timestamp: DateTime.parse(m['timestamp'] as String),
        uploadedUrl: m['uploaded_url'] as String?,
        isUploaded: (m['is_uploaded'] as int) != 0,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'report_uuid': reportUuid,
        'local_path': localPath,
        'caption': caption,
        'latitude': latitude,
        'longitude': longitude,
        'timestamp': timestamp.toIso8601String(),
        'uploaded_url': uploadedUrl,
        'is_uploaded': isUploaded ? 1 : 0,
      };
}
