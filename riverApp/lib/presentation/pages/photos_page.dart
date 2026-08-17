import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../config/routes.dart';
import '../../config/theme.dart';
import '../../core/uuid.dart';
import '../../data/local/dao/photo_dao.dart';
import '../../data/local/dao/report_dao.dart';
import '../../data/models/photo.dart';
import '../../data/models/report.dart';
import '../../services/auth_service.dart';
import '../report_draft.dart';
import '../widgets/step_scaffold.dart';

class PhotosPage extends StatefulWidget {
  const PhotosPage({super.key});

  @override
  State<PhotosPage> createState() => _PhotosPageState();
}

class _PhotosPageState extends State<PhotosPage> {
  final _picker = ImagePicker();

  List<DraftPhoto> get _photos => ReportDraft.instance.photos;

  Future<XFile?> _pick(ImageSource source) async {
    try {
      // image_picker's own params handle the spec'd compression:
      // downscale to 1920×1080, re-encode at quality 80.
      return await _picker.pickImage(
          source: source, maxWidth: 1920, maxHeight: 1080, imageQuality: 80);
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(source == ImageSource.camera
              ? 'Camera is not available on this device.'
              : 'Could not open the gallery.'),
        ));
      }
      return null;
    }
  }

  /// Copy into app documents (never the device gallery) under a UUID name.
  Future<String> _saveToAppStorage(XFile file) async {
    final dir = Directory(
        p.join((await getApplicationDocumentsDirectory()).path, 'photos'));
    await dir.create(recursive: true);
    final dest = p.join(dir.path, '${uuidV4()}.jpg');
    await file.saveTo(dest);
    return dest;
  }

  Future<void> _add() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined,
                  color: AppColors.primary),
              title: const Text('Camera'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined,
                  color: AppColors.primary),
              title: const Text('Gallery'),
              subtitle: const Text('Not recommended for official reports'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    final file = await _pick(source);
    if (file == null) return;
    final saved = await _saveToAppStorage(file);
    setState(() => _photos.add(DraftPhoto(saved)));
  }

  Future<void> _replace(DraftPhoto photo, ImageSource source) async {
    final file = await _pick(source);
    if (file == null) return;
    final saved = await _saveToAppStorage(file);
    final old = photo.path;
    setState(() => photo.path = saved);
    File(old).delete().ignore();
  }

  /// Persist the draft as a submitted report + photo rows, then jump to the
  /// sync queue (home stays as the only route beneath it).
  Future<void> _finish() async {
    final draft = ReportDraft.instance;
    if (draft.shelterCode == null || draft.majorTaskId == null) {
      Navigator.pushNamed(context, Routes.sync); // reached without a draft
      return;
    }
    final reportUuid = uuidV4();
    await ReportDao().upsert(Report(
      uuid: reportUuid,
      userId: AuthService.instance.userId!,
      shelterCode: draft.shelterCode!,
      majorTaskId: draft.majorTaskId!,
      subTaskIds: List.of(draft.subTaskIds),
      comments: draft.comments.isEmpty ? null : draft.comments,
      status: ReportStatus.submitted,
      createdAt: DateTime.now(),
    ));
    final photoDao = PhotoDao();
    for (final photo in draft.photos) {
      await photoDao.upsert(Photo(
        id: uuidV4(),
        reportUuid: reportUuid,
        localPath: photo.path,
        caption: photo.caption.isEmpty ? null : photo.caption,
        timestamp: DateTime.now(),
      ));
    }
    draft.reset();
    if (!mounted) return;
    Navigator.pushNamedAndRemoveUntil(
        context, Routes.sync, ModalRoute.withName(Routes.home));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return StepScaffold(
      title: 'Upload Photos',
      onNext: () => _finish(),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          for (final (i, photo) in _photos.indexed)
            _PhotoCard(
              key: ValueKey(photo),
              photo: photo,
              index: i,
              onRetake: () => _replace(photo, ImageSource.camera),
              onReplace: () => _replace(photo, ImageSource.gallery),
            ),
          OutlinedButton.icon(
            onPressed: _add,
            icon: const Icon(Icons.add),
            label: const Text('Add Images'),
          ),
          if (_photos.length > 10)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'Many photos may slow sync.',
                textAlign: TextAlign.center,
                style: text.bodySmall!
                    .copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    );
  }
}

class _PhotoCard extends StatelessWidget {
  const _PhotoCard({
    super.key,
    required this.photo,
    required this.index,
    required this.onRetake,
    required this.onReplace,
  });

  final DraftPhoto photo;
  final int index;
  final VoidCallback onRetake;
  final VoidCallback onReplace;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 17),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.canvas,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.hairline),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(
              File(photo.path),
              width: 72,
              height: 72,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                width: 72,
                height: 72,
                color: AppColors.parchment,
                child: const Icon(Icons.broken_image_outlined,
                    color: AppColors.inkMuted48),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextFormField(
              initialValue: photo.caption,
              onChanged: (v) => photo.caption = v,
              style: text.bodyMedium,
              decoration: InputDecoration(
                hintText: 'Caption ${index + 1}',
                hintStyle:
                    text.bodyMedium!.copyWith(color: AppColors.inkMuted48),
                enabledBorder: const UnderlineInputBorder(
                    borderSide: BorderSide(color: AppColors.hairline)),
                focusedBorder: const UnderlineInputBorder(
                    borderSide:
                        BorderSide(color: AppColors.primaryFocus, width: 2)),
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Retake with camera',
            icon: const Icon(Icons.photo_camera_outlined,
                color: AppColors.primary),
            onPressed: onRetake,
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Replace from gallery',
            icon: const Icon(Icons.photo_library_outlined,
                color: AppColors.primary),
            onPressed: onReplace,
          ),
        ],
      ),
    );
  }
}
