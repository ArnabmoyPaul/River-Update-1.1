import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../config/constants.dart';
import '../../core/relative_time.dart';
import '../../data/models/feed_item.dart';
import '../../services/auth_service.dart';
import '../cubit/feed_cubit.dart';
import 'photo_gallery_page.dart';
import 'report_detail_page.dart';

const _feedGreen = Color(0xFF006400);

class FeedPage extends StatelessWidget {
  const FeedPage({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(create: (_) => FeedCubit(), child: const _FeedView());
  }
}

class _FeedView extends StatefulWidget {
  const _FeedView();

  @override
  State<_FeedView> createState() => _FeedViewState();
}

class _FeedViewState extends State<_FeedView> {
  final _scroll = ScrollController();
  final _search = TextEditingController();
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) {
        context.read<FeedCubit>().loadMore();
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  static const _dayOptions = {
    null: 'All time',
    1: 'Last 24 hours',
    3: 'Last 3 days',
    7: 'Last week',
    30: 'Last month',
  };

  void _pickDays(FeedCubit cubit) {
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in _dayOptions.entries)
              ListTile(
                leading: Icon(entry.key == null
                    ? Icons.all_inclusive
                    : Icons.schedule_outlined),
                title: Text(entry.value),
                trailing: cubit.state.filterDays == entry.key
                    ? const Icon(Icons.check, color: _feedGreen)
                    : null,
                onTap: () {
                  Navigator.pop(context);
                  cubit.filterByDays(entry.key);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _pickDistrict(FeedCubit cubit) {
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => SafeArea(
        child: FutureBuilder<List<(String, int)>>(
          future: cubit.fetchDistrictCounts(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Text('Can\'t load districts — check connection.'),
              );
            }
            if (!snapshot.hasData) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final districts = snapshot.data!;
            return ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  leading: const Icon(Icons.all_inclusive),
                  title: const Text('All districts'),
                  trailing: cubit.state.filterDistrict == null
                      ? const Icon(Icons.check, color: _feedGreen)
                      : null,
                  onTap: () {
                    Navigator.pop(context);
                    cubit.filterByDistrict(null);
                  },
                ),
                for (final (district, count) in districts)
                  ListTile(
                    leading: const Icon(Icons.location_city_outlined),
                    title: Text(district),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 2),
                          decoration: BoxDecoration(
                            color: _feedGreen,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text('$count',
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 13)),
                        ),
                        if (cubit.state.filterDistrict == district) ...[
                          const SizedBox(width: 8),
                          const Icon(Icons.check, color: _feedGreen),
                        ],
                      ],
                    ),
                    onTap: () {
                      Navigator.pop(context);
                      cubit.filterByDistrict(district);
                    },
                  ),
                if (districts.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('No submissions yet.'),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<FeedCubit>();
    return Scaffold(
      backgroundColor: const Color(0xFFF0F2F5),
      appBar: AppBar(
        backgroundColor: _feedGreen,
        foregroundColor: Colors.white,
        title: _searching
            ? TextField(
                controller: _search,
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                cursorColor: Colors.white,
                decoration: const InputDecoration(
                  hintText: 'Shelter code…',
                  hintStyle: TextStyle(color: Colors.white70),
                  border: InputBorder.none,
                ),
                textInputAction: TextInputAction.search,
                onSubmitted: cubit.filterByShelter,
              )
            : const Text('Feed'),
        actions: [
          IconButton(
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: () => setState(() {
              if (_searching) {
                _search.clear();
                cubit.clearFilter();
              }
              _searching = !_searching;
            }),
          ),
          PopupMenuButton<SortOrder>(
            icon: const Icon(Icons.more_vert),
            onSelected: cubit.sortBy,
            itemBuilder: (_) => const [
              PopupMenuItem(
                  value: SortOrder.latestFirst, child: Text('Latest first')),
              PopupMenuItem(
                  value: SortOrder.oldestFirst, child: Text('Oldest first')),
            ],
          ),
        ],
      ),
      body: BlocBuilder<FeedCubit, FeedState>(
        builder: (context, state) {
          return Column(
            children: [
              if (state.offline)
                Container(
                  width: double.infinity,
                  color: Colors.amber.shade100,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: const Text('Offline mode — showing cached data'),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Row(
                  children: [
                    ActionChip(
                      avatar: Icon(Icons.location_city_outlined,
                          size: 18,
                          color: state.filterDistrict != null
                              ? Colors.white
                              : null),
                      label: Text(state.filterDistrict ?? 'District'),
                      labelStyle: state.filterDistrict != null
                          ? const TextStyle(color: Colors.white)
                          : null,
                      backgroundColor: state.filterDistrict != null
                          ? _feedGreen
                          : null,
                      onPressed: () => _pickDistrict(cubit),
                    ),
                    const SizedBox(width: 8),
                    ActionChip(
                      avatar: Icon(Icons.schedule_outlined,
                          size: 18,
                          color:
                              state.filterDays != null ? Colors.white : null),
                      label: Text(_dayOptions[state.filterDays] ?? 'All time'),
                      labelStyle: state.filterDays != null
                          ? const TextStyle(color: Colors.white)
                          : null,
                      backgroundColor:
                          state.filterDays != null ? _feedGreen : null,
                      onPressed: () => _pickDays(cubit),
                    ),
                  ],
                ),
              ),
              if (state.filterShelterCode != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: InputChip(
                      label: Text('Shelter: ${state.filterShelterCode}'),
                      onDeleted: () {
                        _search.clear();
                        cubit.clearFilter();
                      },
                    ),
                  ),
                ),
              Expanded(child: _body(state)),
            ],
          );
        },
      ),
    );
  }

  Widget _body(FeedState state) {
    if (state.isLoading && state.reports.isEmpty) {
      return ListView(
          children: const [_ShimmerCard(), _ShimmerCard(), _ShimmerCard()]);
    }
    if (state.reports.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => context.read<FeedCubit>().refresh(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(height: MediaQuery.of(context).size.height * .25),
            const Icon(Icons.dynamic_feed_outlined,
                size: 64, color: Colors.grey),
            const SizedBox(height: 12),
            const Center(
                child: Text('No reports uploaded yet',
                    style: TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w600))),
            const SizedBox(height: 4),
            const Center(
                child: Text('Be the first to submit a report!',
                    style: TextStyle(color: Colors.grey))),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () => context.read<FeedCubit>().refresh(),
      child: ListView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: state.reports.length + (state.isLoadingMore ? 1 : 0),
        itemBuilder: (_, i) => i < state.reports.length
            ? _FeedCard(item: state.reports[i])
            : const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              ),
      ),
    );
  }
}

class _FeedCard extends StatefulWidget {
  const _FeedCard({required this.item});

  final FeedItem item;

  @override
  State<_FeedCard> createState() => _FeedCardState();
}

class _FeedCardState extends State<_FeedCard> {
  bool _allSubTasks = false;
  bool _fullComments = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final name = item.userName ?? item.userId;
    final subTasks =
        _allSubTasks ? item.subTaskNames : item.subTaskNames.take(3);
    return Card(
      elevation: 1,
      color: Colors.white,
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: _feedGreen,
                child: name.isEmpty
                    ? const Icon(Icons.person, color: Colors.white)
                    : Text(name[0].toUpperCase(),
                        style: const TextStyle(
                            color: Colors.white, fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    Text('${item.userId} · ${relativeTime(item.uploadedAt)}',
                        style: const TextStyle(
                            fontSize: 12, color: Colors.grey)),
                  ],
                ),
              ),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Chip(
                label: Text(item.shelterCode,
                    style: const TextStyle(color: Colors.white)),
                backgroundColor: _feedGreen,
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
              ),
              if (item.shelterName != null) ...[
                const SizedBox(width: 8),
                Expanded(
                    child: Text(item.shelterName!,
                        style: const TextStyle(color: Colors.grey))),
              ],
            ]),
            if (item.district != null || item.hasLocation) ...[
              const SizedBox(height: 4),
              Row(children: [
                if (item.district != null) ...[
                  const Icon(Icons.map_outlined,
                      size: 14, color: Colors.grey),
                  const SizedBox(width: 4),
                  Text(item.district!,
                      style:
                          const TextStyle(fontSize: 12, color: Colors.grey)),
                ],
                if (item.hasLocation) ...[
                  if (item.district != null) const SizedBox(width: 12),
                  const Icon(Icons.place_outlined,
                      size: 14, color: _feedGreen),
                  const SizedBox(width: 2),
                  Expanded(
                    child: Text(
                      'X ${item.latitude!.toStringAsFixed(6)}  ·  '
                      'Y ${item.longitude!.toStringAsFixed(6)}',
                      style:
                          const TextStyle(fontSize: 12, color: Colors.grey),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ]),
            ],
            const SizedBox(height: 8),
            Text(item.majorTaskName,
                style: const TextStyle(fontWeight: FontWeight.bold)),
            if (item.subTaskNames.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final s in subTasks)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade200,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(s, style: const TextStyle(fontSize: 12)),
                    ),
                ],
              ),
              if (item.subTaskNames.length > 3 && !_allSubTasks)
                TextButton(
                  onPressed: () => setState(() => _allSubTasks = true),
                  child: Text('View ${item.subTaskNames.length} sub-tasks'),
                ),
            ],
            const SizedBox(height: 6),
            if (item.comments?.isNotEmpty ?? false) ...[
              Text(item.comments!,
                  maxLines: _fullComments ? null : 3,
                  overflow: _fullComments ? null : TextOverflow.ellipsis),
              if (!_fullComments && item.comments!.length > 120)
                GestureDetector(
                  onTap: () => setState(() => _fullComments = true),
                  child: const Text('Read more',
                      style: TextStyle(
                          color: Colors.grey, fontWeight: FontWeight.w600)),
                ),
            ] else
              const Text('No comments',
                  style: TextStyle(
                      color: Colors.grey, fontStyle: FontStyle.italic)),
            if (item.photoUrls.isNotEmpty) ...[
              const SizedBox(height: 8),
              _PhotoGrid(urls: item.photoUrls, captions: item.photoCaptions),
            ],
            const SizedBox(height: 8),
            Row(children: [
              const Icon(Icons.photo_camera_outlined,
                  size: 16, color: Colors.grey),
              const SizedBox(width: 4),
              Text('${item.photoCount}',
                  style: const TextStyle(color: Colors.grey)),
              if (item.hasLocation) ...[
                const SizedBox(width: 12),
                const Icon(Icons.location_on_outlined,
                    size: 16, color: _feedGreen),
              ],
              const Spacer(),
              TextButton(
                  onPressed: () async {
                    final deleted = await Navigator.push<bool>(
                        context,
                        MaterialPageRoute(
                            builder: (_) => ReportDetailPage(item: item)));
                    if (deleted == true && context.mounted) {
                      context.read<FeedCubit>().refresh();
                    }
                  },
                  child: const Text('View Details')),
            ]),
          ],
        ),
      ),
    );
  }
}

class _PhotoGrid extends StatelessWidget {
  const _PhotoGrid({required this.urls, this.captions = const []});

  final List<String> urls; // server-relative
  final List<String> captions; // parallel to urls

  String _captionAt(int i) => i < captions.length ? captions[i] : '';

  void _open(BuildContext context, int index) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PhotoGalleryPage(
          urls: [for (final u in urls) '$apiBaseUrl$u'],
          captions: captions,
          initialIndex: index,
        ),
      ),
    );
  }

  Widget _photo(BuildContext context, int index, {String? overlay}) {
    final caption = _captionAt(index);
    return GestureDetector(
      onTap: () => _open(context, index),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Stack(fit: StackFit.expand, children: [
          Image.network('$apiBaseUrl${urls[index]}',
              headers: AuthService.instance.authHeaders,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                    color: Colors.grey.shade300,
                    child:
                        const Icon(Icons.broken_image, color: Colors.grey),
                  )),
          if (overlay == null && caption.isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                color: Colors.black54,
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(color: Colors.white, fontSize: 12)),
              ),
            ),
          if (overlay != null)
            Container(
              color: Colors.black45,
              alignment: Alignment.center,
              child: Text(overlay,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.bold)),
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (urls.length == 1) {
      return AspectRatio(aspectRatio: 16 / 9, child: _photo(context, 0));
    }
    if (urls.length == 2) {
      return AspectRatio(
        aspectRatio: 2,
        child: Row(children: [
          Expanded(child: _photo(context, 0)),
          const SizedBox(width: 4),
          Expanded(child: _photo(context, 1)),
        ]),
      );
    }
    // 3+: 2×2 square grid, "+N more" on the 4th tile.
    final visible = urls.length > 4 ? 4 : urls.length;
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 4,
      crossAxisSpacing: 4,
      children: [
        for (var i = 0; i < visible; i++)
          _photo(context, i,
              overlay: i == 3 && urls.length > 4
                  ? '+${urls.length - 4} more'
                  : null),
      ],
    );
  }
}

/// Placeholder card that pulses while the feed loads. ponytail: opacity
/// pulse, not a sweeping gradient — swap in the shimmer package if design
/// ever insists.
class _ShimmerCard extends StatefulWidget {
  const _ShimmerCard();

  @override
  State<_ShimmerCard> createState() => _ShimmerCardState();
}

class _ShimmerCardState extends State<_ShimmerCard>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 800))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _box(double width, double height) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: Colors.grey.shade300,
          borderRadius: BorderRadius.circular(6),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween(begin: .35, end: 1.0).animate(_controller),
      child: Card(
        elevation: 1,
        color: Colors.white,
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                const CircleAvatar(
                    radius: 20, backgroundColor: Color(0xFFE0E0E0)),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _box(120, 14),
                    const SizedBox(height: 4),
                    _box(80, 10),
                  ],
                ),
              ]),
              const SizedBox(height: 12),
              _box(double.infinity, 14),
              const SizedBox(height: 6),
              _box(200, 14),
              const SizedBox(height: 12),
              AspectRatio(
                  aspectRatio: 16 / 9, child: _box(double.infinity, 0)),
            ],
          ),
        ),
      ),
    );
  }
}
