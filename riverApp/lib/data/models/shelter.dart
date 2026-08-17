class Shelter {
  const Shelter({
    required this.id,
    required this.shelterCode,
    this.shelterName,
    this.district,
    this.division,
    this.isActive = true,
  });

  final int id;
  final String shelterCode;
  final String? shelterName;
  final String? district;
  final String? division;
  final bool isActive;

  /// Reads both sqlite rows and /api/shelters JSON (which omits
  /// division/is_active — absent means active).
  factory Shelter.fromMap(Map<String, Object?> m) => Shelter(
        id: m['id'] as int,
        shelterCode: m['shelter_code'] as String,
        shelterName: m['shelter_name'] as String?,
        district: m['district'] as String?,
        division: m['division'] as String?,
        isActive: ((m['is_active'] as int?) ?? 1) != 0,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'shelter_code': shelterCode,
        'shelter_name': shelterName,
        'district': district,
        'division': division,
        'is_active': isActive ? 1 : 0,
      };
}
