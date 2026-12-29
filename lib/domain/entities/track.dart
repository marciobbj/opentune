class Track {
  final int? id;
  final String title;
  final String artist;
  final String album;
  final int? trackNumber;
  final int? discNumber;
  final String filePath;
  final String? albumArtPath;
  final String? bookmarkData;
  final Duration duration;
  final double originalBpm;
  final DateTime createdAt;
  final DateTime updatedAt;

  const Track({
    this.id,
    required this.title,
    required this.artist,
    this.album = '',
    this.trackNumber,
    this.discNumber,
    required this.filePath,
    this.albumArtPath,
    this.bookmarkData,
    required this.duration,
    this.originalBpm = 120.0,
    required this.createdAt,
    required this.updatedAt,
  });

  Track copyWith({
    int? id,
    String? title,
    String? artist,
    String? album,
    int? trackNumber,
    bool clearTrackNumber = false,
    int? discNumber,
    bool clearDiscNumber = false,
    String? filePath,
    String? albumArtPath,
    String? bookmarkData,
    Duration? duration,
    double? originalBpm,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Track(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      trackNumber: clearTrackNumber ? null : (trackNumber ?? this.trackNumber),
      discNumber: clearDiscNumber ? null : (discNumber ?? this.discNumber),
      filePath: filePath ?? this.filePath,
      albumArtPath: albumArtPath ?? this.albumArtPath,
      bookmarkData: bookmarkData ?? this.bookmarkData,
      duration: duration ?? this.duration,
      originalBpm: originalBpm ?? this.originalBpm,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'artist': artist,
      'album': album,
      'trackNumber': trackNumber,
      'discNumber': discNumber,
      'filePath': filePath,
      'albumArtPath': albumArtPath,
      'bookmarkData': bookmarkData,
      'durationMs': duration.inMilliseconds,
      'originalBpm': originalBpm,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  factory Track.fromMap(Map<String, dynamic> map) {
    final rawTrackNum = map['trackNumber'] as int?;
    final rawDiscNum = map['discNumber'] as int?;
    return Track(
      id: map['id'] as int?,
      title: map['title'] as String,
      artist: map['artist'] as String,
      album: map['album'] as String? ?? '',
      trackNumber: rawTrackNum != null && rawTrackNum > 0 ? rawTrackNum : null,
      discNumber: rawDiscNum != null && rawDiscNum > 0 ? rawDiscNum : null,
      filePath: map['filePath'] as String,
      albumArtPath: map['albumArtPath'] as String?,
      bookmarkData: map['bookmarkData'] as String?,
      duration: Duration(milliseconds: map['durationMs'] as int),
      originalBpm: (map['originalBpm'] as num?)?.toDouble() ?? 120.0,
      createdAt: DateTime.parse(map['createdAt'] as String),
      updatedAt: DateTime.parse(map['updatedAt'] as String),
    );
  }

  @override
  String toString() => 'Track(id: $id, title: $title, artist: $artist)';
}
