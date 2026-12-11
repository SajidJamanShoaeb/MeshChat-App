import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/media/image_compression_service.dart';

class VideoBubblePlayer extends StatefulWidget {
  final String? videoPath;
  final String fileName;
  final double? transferProgress;
  final bool isOutgoing;
  final Color foregroundColor;

  const VideoBubblePlayer({
    super.key,
    required this.videoPath,
    required this.fileName,
    required this.transferProgress,
    required this.isOutgoing,
    required this.foregroundColor,
  });

  @override
  State<VideoBubblePlayer> createState() => _VideoBubblePlayerState();
}

class _VideoBubblePlayerState extends State<VideoBubblePlayer> {
  VideoPlayerController? _controller;
  bool _initializing = false;
  bool _playingInline = false;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _onPlayTapped() async {
    final path = widget.videoPath;
    if (path == null || path.isEmpty || !File(path).existsSync()) return;

    if (!Platform.isAndroid) {
      try {
        if (Platform.isLinux) {
          await Process.start('xdg-open', [path]);
        } else if (Platform.isWindows) {
          await Process.start('cmd', ['/c', 'start', '', path]);
        } else if (Platform.isMacOS) {
          await Process.start('open', [path]);
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not open video: $e')),
          );
        }
      }
      return;
    }

    if (_controller != null && _controller!.value.isInitialized) {
      setState(() {
        if (_controller!.value.isPlaying) {
          _controller!.pause();
        } else {
          _controller!.play();
        }
      });
      return;
    }

    if (_initializing) return;
    setState(() => _initializing = true);
    try {
      final ctrl = VideoPlayerController.file(File(path));
      await ctrl.initialize();
      ctrl.addListener(() {
        if (mounted) setState(() {});
      });
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      _controller = ctrl;
      _playingInline = true;
      await ctrl.play();
      setState(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Playback error: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _initializing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.videoPath;
    final hasFile = path != null && path.isNotEmpty && File(path).existsSync();
    final thumbPath = (path != null && path.isNotEmpty)
        ? ImageCompressionService.thumbnailPathForVideo(path)
        : null;
    final hasThumb =
        thumbPath != null && File(thumbPath).existsSync();
    final progress = widget.transferProgress;

    if (_playingInline &&
        _controller != null &&
        _controller!.value.isInitialized) {
      final val = _controller!.value;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: AspectRatio(
              aspectRatio:
                  val.aspectRatio > 0 ? val.aspectRatio : 16 / 9,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  VideoPlayer(_controller!),
                  GestureDetector(
                    onTap: _onPlayTapped,
                    child: Container(
                      color: Colors.black26,
                      padding: const EdgeInsets.all(10),
                      child: Icon(
                        val.isPlaying ? Icons.pause : Icons.play_arrow,
                        color: Colors.white,
                        size: 36,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          VideoProgressIndicator(
            _controller!,
            allowScrubbing: true,
            colors: VideoProgressColors(
              playedColor: widget.foregroundColor,
              bufferedColor: widget.foregroundColor.withValues(alpha: 0.35),
              backgroundColor: widget.foregroundColor.withValues(alpha: 0.15),
            ),
          ),
        ],
      );
    }

    return InkWell(
      onTap: hasFile && progress == null ? _onPlayTapped : null,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 240,
        height: 148,
        decoration: BoxDecoration(
          color: Colors.black87,
          borderRadius: BorderRadius.circular(10),
          image: hasThumb
              ? DecorationImage(
                  image: FileImage(File(thumbPath)),
                  fit: BoxFit.cover,
                  colorFilter: ColorFilter.mode(
                    Colors.black.withValues(alpha: 0.32),
                    BlendMode.darken,
                  ),
                )
              : null,
        ),
        child: Stack(
          children: [
            Center(
              child: progress != null
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: CircularProgressIndicator(
                            value: progress > 0.01 ? progress : null,
                            color: Colors.white,
                            strokeWidth: 3.5,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${widget.isOutgoing ? "Sending" : "Receiving"} ${(progress * 100).round()}%',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    )
                  : _initializing
                      ? const CircularProgressIndicator(color: Colors.white)
                      : CircleAvatar(
                          radius: 26,
                          backgroundColor: Colors.black54,
                          child: Icon(
                            hasFile ? Icons.play_arrow : Icons.videocam,
                            color: Colors.white,
                            size: 32,
                          ),
                        ),
            ),
            Positioned(
              left: 8,
              right: 8,
              bottom: 6,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (progress != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 4,
                          backgroundColor: Colors.white24,
                          color: Colors.lightGreenAccent,
                        ),
                      ),
                    ),
                  Row(
                    children: [
                      const Icon(
                        Icons.videocam,
                        size: 14,
                        color: Colors.white70,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          widget.fileName.isNotEmpty
                              ? widget.fileName
                              : 'Offline Video.mp4',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
