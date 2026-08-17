# Feed feature — design (approved 2026-07-07)

## Goal

Home page gets a "Feed" entry that opens a Facebook-style feed of all
uploaded reports from all users. "Refresh Data" moves to an AppBar icon.

## Backend (D:\riverBackend)

No new tables. The feed is a read model over existing tables.

### GET /api/feed

Query params: `shelter_code` (optional exact filter), `sort`
(`latest` default | `oldest`), `page` (1-based, default 1), `limit`
(default 10, capped 50).

One JOIN query:

- `reports r`
- `LEFT JOIN users u ON u.username = r.user_id` → `user_name` (full_name)
- `LEFT JOIN shelters sh ON sh.shelter_code = r.shelter_code` →
  `shelter_name`, `latitude`, `longitude`
- `LEFT JOIN major_tasks m ON m.id = r.major_task_id` → `major_task_name`
- sub-task names via `report_sub_tasks` × `sub_tasks` (JSON array)
- photo files via `report_photos` (JSON array, ordered by id)

Response: `{ reports: [...], has_more: bool }` where each report has
`report_uuid, user_id, user_name, shelter_code, shelter_name,
major_task_name, sub_task_names[], comments, photo_count, photo_urls[],
uploaded_at, latitude, longitude`. `photo_urls` are `/uploads/<file>`
paths; the app prefixes `apiBaseUrl`. `uploaded_at` = `reports.created_at`
(UTC ISO).

### Static photos

`app.use('/uploads', express.static(uploadDir))` in server.js — photos are
currently not servable at all.

### Explicitly not built (deviations from the original prompt, approved)

- No `uploaded_reports` denormalized table, no double-write, no backfill.
- No `POST /api/reports/submit` — the app keeps posting to `/api/reports`.
- No `GET /api/feed/:shelterCode` alias — `?shelter_code=` covers it.

## Flutter (D:\riverApp)

### Home page

- First menu item: `Feed` (Icons.newspaper_outlined, existing
  AppColors.primary blue) → `Navigator.pushNamed(Routes.feed)`.
- AppBar gains a refresh IconButton (left of save) with the exact
  Refresh Data behavior that the menu item had (SyncService +
  snackbars). Menu item "Refresh Data" is removed.

### FeedPage (`/feed`)

- AppBar: background #006400, white foreground, back arrow, title
  "Feed", search icon (toggles a shelter-code search field in the
  AppBar; filtering fires the API), 3-dot menu with "Latest first" /
  "Oldest first".
- Active filter renders a chip under the AppBar with a clear (×) button.
- Cards (elevation 1, margin h12/v6, radius 12):
  - Header: CircleAvatar r20 with first letter of user_name (person icon
    fallback), user_name bold, user_id small grey, relative timestamp,
    3-dot PopupMenu with disabled "Report"/"Hide" placeholders.
  - Shelter: green chip (#006400 bg, white text) with shelter_code;
    shelter_name below when present.
  - Task: major_task_name bold; sub-tasks as small grey chips, first 3
    shown, "View N sub-tasks" expands the rest inline.
  - Comments: max 3 lines with inline "Read more" expander; italic grey
    "No comments" when empty.
  - Photos: 1 → full-width 16:9; 2 → two squares side by side; 3+ →
    2-column square grid capped at 4 tiles with "+N more" overlay on the
    last. Gap 4. Tap opens gallery at that photo.
  - Footer: 📷 count, location pin icon when shelter lat/lng present,
    "View Details" TextButton placeholder (no-op).
- Empty state: icon + "No reports uploaded yet" + "Be the first to
  submit a report!".
- Loading state: custom shimmer placeholder cards (no package).
- Pull-to-refresh (RefreshIndicator → cubit.refresh()).
- Infinite scroll: ScrollController near-bottom → cubit.loadMore();
  bottom CircularProgressIndicator while loading more.

### Gallery

`photo_gallery_page.dart`: black full-screen `PageView.builder` of
`InteractiveViewer`s (pinch-zoom), starts at tapped index, "i/N" counter,
close button. Plain `Image.network`. No package.

### State — feed_cubit.dart / feed_state.dart

`FeedState { isLoading, isLoadingMore, reports, hasMore, error,
filterShelterCode, sortOrder, offline }`,
`enum SortOrder { latestFirst, oldestFirst }`.
`FeedCubit(FeedRepository)` methods: `loadFeed()` (cache-first, then
network), `loadMore()`, `filterByShelter(code)`, `clearFilter()`,
`sortBy(order)`, `refresh()`. Page size 10.

### Model

`feed_item.dart`: `FeedItem.fromJson` matching the API response; also
`toJson` for the cache.

### Offline cache

- sqlite table `feed_cache(id INTEGER PK, report_uuid TEXT UNIQUE,
  json_data TEXT, cached_at TEXT)` — DB migration bump.
- `feed_cache_dao.dart`: `replaceAll(items)`, `getAll()`.
- loadFeed(): emit cached items immediately (if any), fetch page 1;
  on success replace cache + emit fresh; on network failure emit
  cached with `offline: true` → banner "Offline mode — showing cached
  data". Only page 1 is cached.

### Relative time

~15-line formatter: <1m "Just now", <1h "Xm ago", <24h "Xh ago",
yesterday "Yesterday", <7d weekday, else "Jul 5, 2025". No timeago
package.

### Routes

`Routes.feed = '/feed'` + MaterialPageRoute entry alongside existing ones.

## No new dependencies

flutter_bloc, sqflite, http already cover everything. Shimmer, timeago,
photo_view all replaced by small custom code (approved).

## Testing / verification

- Backend: curl /api/feed (paging, filter, sort) + a photo URL returns 200.
- Flutter: `flutter analyze` clean; run on the Pixel 7a emulator, drive
  the feed (scroll, filter, gallery, offline banner with server stopped),
  screenshot.
- Unit check: relative-time formatter test (the only branchy pure logic).
