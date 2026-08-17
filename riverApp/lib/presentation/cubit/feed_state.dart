part of 'feed_cubit.dart';

enum SortOrder { latestFirst, oldestFirst }

class FeedState {
  const FeedState({
    this.isLoading = true,
    this.isLoadingMore = false,
    this.reports = const [],
    this.hasMore = false,
    this.error,
    this.filterShelterCode,
    this.filterDistrict,
    this.filterDays,
    this.sortOrder = SortOrder.latestFirst,
    this.offline = false,
  });

  final bool isLoading;
  final bool isLoadingMore;
  final List<FeedItem> reports;
  final bool hasMore;
  final String? error;
  final String? filterShelterCode;
  final String? filterDistrict;

  /// Only reports from the last N days; null = all time.
  final int? filterDays;
  final SortOrder sortOrder;

  /// Last fetch failed — reports (if any) are cached/stale.
  final bool offline;

  static const _unset = Object();

  /// True when the current view is the cacheable default (no filters,
  /// latest first).
  bool get isDefaultView =>
      filterShelterCode == null &&
      filterDistrict == null &&
      filterDays == null &&
      sortOrder == SortOrder.latestFirst;

  FeedState copyWith({
    bool? isLoading,
    bool? isLoadingMore,
    List<FeedItem>? reports,
    bool? hasMore,
    Object? error = _unset,
    Object? filterShelterCode = _unset,
    Object? filterDistrict = _unset,
    Object? filterDays = _unset,
    SortOrder? sortOrder,
    bool? offline,
  }) =>
      FeedState(
        isLoading: isLoading ?? this.isLoading,
        isLoadingMore: isLoadingMore ?? this.isLoadingMore,
        reports: reports ?? this.reports,
        hasMore: hasMore ?? this.hasMore,
        error: identical(error, _unset) ? this.error : error as String?,
        filterShelterCode: identical(filterShelterCode, _unset)
            ? this.filterShelterCode
            : filterShelterCode as String?,
        filterDistrict: identical(filterDistrict, _unset)
            ? this.filterDistrict
            : filterDistrict as String?,
        filterDays: identical(filterDays, _unset)
            ? this.filterDays
            : filterDays as int?,
        sortOrder: sortOrder ?? this.sortOrder,
        offline: offline ?? this.offline,
      );
}
