import 'package:flutter/material.dart';

import '../../services/auth_service.dart';

/// Full-screen swipeable photo viewer with pinch-zoom. Plain PageView +
/// InteractiveViewer — no gallery package.
class PhotoGalleryPage extends StatefulWidget {
  const PhotoGalleryPage(
      {super.key,
      required this.urls,
      this.captions = const [],
      this.initialIndex = 0});

  final List<String> urls; // absolute URLs
  final List<String> captions; // parallel to urls; '' or missing = none
  final int initialIndex;

  @override
  State<PhotoGalleryPage> createState() => _PhotoGalleryPageState();
}

class _PhotoGalleryPageState extends State<PhotoGalleryPage> {
  late final _controller = PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _caption =>
      _index < widget.captions.length ? widget.captions[_index] : '';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text('${_index + 1}/${widget.urls.length}'),
      ),
      bottomNavigationBar: _caption.isEmpty
          ? null
          : Container(
              color: Colors.black,
              padding: EdgeInsets.only(
                  left: 16,
                  right: 16,
                  top: 12,
                  bottom: 12 + MediaQuery.of(context).padding.bottom),
              child: Text(_caption,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 15)),
            ),
      body: PageView.builder(
        controller: _controller,
        itemCount: widget.urls.length,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (_, i) => InteractiveViewer(
          maxScale: 5,
          child: Center(
            child: Image.network(
              widget.urls[i],
              headers: AuthService.instance.authHeaders,
              fit: BoxFit.contain,
              loadingBuilder: (_, child, progress) => progress == null
                  ? child
                  : const Center(
                      child:
                          CircularProgressIndicator(color: Colors.white54)),
              errorBuilder: (_, _, _) => const Icon(Icons.broken_image,
                  color: Colors.white38, size: 64),
            ),
          ),
        ),
      ),
    );
  }
}
