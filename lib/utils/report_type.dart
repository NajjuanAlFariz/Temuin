enum ReportType { lost, found }

extension ReportTypeX on ReportType {
  String get value => this == ReportType.lost ? 'lost' : 'found';

  static ReportType fromString(String? v) {
    final s = (v ?? '').toLowerCase().trim();
    if (s == 'found') return ReportType.found;
    return ReportType.lost;
  }
}
