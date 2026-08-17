import 'dart:convert';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:http/http.dart' as http;

import '../../config/constants.dart';
import '../../data/local/dao/feed_cache_dao.dart';
import '../../data/models/feed_item.dart';
import '../../services/auth_client.dart';

part 'feed_state.dart';

class FeedCubit extends Cubit<FeedState> {
  FeedCubit({http.Client? client, String? baseUrl, FeedCacheDao? cache})
      : _client = client ?? AuthClient(),
        _baseUrl = baseUrl ?? apiBaseUrl,
        _cache = cache ?? FeedCacheDao(),
        super(const FeedState()) {
    loadFeed();
  }

  static const _pageSize = 10;

  final http.Client _client;
  final String _baseUrl;
  final FeedCacheDao _cache;
  int _page = 1;

  /// Cache-first: show what we have instantly, then hit the network.
  Future<void> loadFeed() async {
    emit(state.copyWith(isLoading: true, error: null, offline: false));
    final cached = await _cache.getAll();
    if (cached.isNotEmpty) {
      emit(state.copyWith(isLoading: false, reports: cached));
    }
    await _fetchFirstPage();
  }

  Future<void> refresh() => _fetchFirstPage();

  Future<void> loadMore() async {
    if (state.isLoading || state.isLoadingMore || !state.hasMore) return;
    emit(state.copyWith(isLoadingMore: true));
    try {
      final (items, hasMore) = await _fetch(page: _page + 1);
      _page++;
      emit(state.copyWith(
        isLoadingMore: false,
        reports: [...state.reports, ...items],
        hasMore: hasMore,
      ));
    } on Exception {
      emit(state.copyWith(isLoadingMore: false, offline: true));
    }
  }

  Future<void> filterByShelter(String shelterCode) async {
    final code = shelterCode.trim();
    emit(state.copyWith(
      filterShelterCode: code.isEmpty ? null : code,
      isLoading: true,
      reports: const <FeedItem>[],
    ));
    await _fetchFirstPage();
  }

  Future<void> clearFilter() => filterByShelter('');

  /// null clears the district filter.
  Future<void> filterByDistrict(String? district) async {
    if (district == state.filterDistrict) return;
    emit(state.copyWith(
      filterDistrict: district,
      isLoading: true,
      reports: const <FeedItem>[],
    ));
    await _fetchFirstPage();
  }

  /// null = all time; otherwise only reports from the last [days] days.
  Future<void> filterByDays(int? days) async {
    if (days == state.filterDays) return;
    emit(state.copyWith(
      filterDays: days,
      isLoading: true,
      reports: const <FeedItem>[],
    ));
    await _fetchFirstPage();
  }

  /// district → submission count, for the district picker. Honors the
  /// active time filter so counters match the list.
  Future<List<(String, int)>> fetchDistrictCounts() async {
    final uri =
        Uri.parse('$_baseUrl/api/feed/districts').replace(queryParameters: {
      if (state.filterDays != null) 'days': '${state.filterDays}',
    });
    final response =
        await _client.get(uri).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}');
    }
    final body = jsonDecode(response.body) as Map<String, Object?>;
    return [
      for (final d in body['districts'] as List? ?? const [])
        (
          (d as Map)['district'] as String? ?? 'Unknown',
          (d['count'] as num?)?.toInt() ?? 0
        )
    ];
  }

  Future<void> sortBy(SortOrder order) async {
    if (order == state.sortOrder) return;
    emit(state.copyWith(
        sortOrder: order, isLoading: true, reports: const <FeedItem>[]));
    await _fetchFirstPage();
  }

  Future<void> _fetchFirstPage() async {
    _page = 1;
    try {
      final (items, hasMore) = await _fetch(page: 1);
      // Only the default view is the offline snapshot; a filtered or
      // re-sorted page would poison it.
      if (state.isDefaultView) {
        await _cache.replaceAll(items);
      }
      emit(state.copyWith(
        isLoading: false,
        reports: items,
        hasMore: hasMore,
        offline: false,
      ));
    } on Exception catch (e) {
      // Offline/server down — keep showing the current list, or fall back
      // to the cached default view (filter/sort changes clear the list
      // before fetching, so "current" can be empty).
      var reports = state.reports;
      if (reports.isEmpty && state.isDefaultView) {
        reports = await _cache.getAll();
      }
      emit(state.copyWith(
        isLoading: false,
        offline: true,
        hasMore: false,
        reports: reports,
        error: reports.isEmpty ? '$e' : null,
      ));
    }
  }

  Future<(List<FeedItem>, bool)> _fetch({required int page}) async {
    final uri = Uri.parse('$_baseUrl/api/feed').replace(queryParameters: {
      'page': '$page',
      'limit': '$_pageSize',
      'sort': state.sortOrder == SortOrder.oldestFirst ? 'oldest' : 'latest',
      if (state.filterShelterCode != null)
        'shelter_code': state.filterShelterCode!,
      if (state.filterDistrict != null) 'district': state.filterDistrict!,
      if (state.filterDays != null) 'days': '${state.filterDays}',
    });
    final response =
        await _client.get(uri).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}');
    }
    final body = jsonDecode(response.body) as Map<String, Object?>;
    final items = [
      for (final r in body['reports'] as List)
        FeedItem.fromJson(r as Map<String, Object?>)
    ];
    return (items, body['has_more'] == true);
  }
}
