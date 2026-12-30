
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:video_player/video_player.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CopyCutApp());
}

const Color bg = Color(0xFF0B0B12);
const Color panel = Color(0xFF191925);
const Color purple = Color(0xFF8B5CF6);

const MethodChannel processor = MethodChannel('copycut/processor');

class CopyCutApp extends StatelessWidget {
  const CopyCutApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'CopyCut',
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: bg,
        colorScheme: ColorScheme.fromSeed(
          seedColor: purple,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const CopyCutHome(),
    );
  }
}

class CopyCutHome extends StatefulWidget {
  const CopyCutHome({super.key});

  @override
  State<CopyCutHome> createState() => _CopyCutHomeState();
}

class _CopyCutHomeState extends State<CopyCutHome> {
  VideoPlayerController? controller;
  Timer? progressTimer;

  String? videoPath;
  String? videoName;
  String status = 'Select a video to begin';

  bool processing = false;
  bool polling = false;
  double progress = 0;

  Future<void> selectVideo() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.video,
        allowMultiple: false,
      );

      if (result == null || result.files.single.path == null) {
        return;
      }

      final path = result.files.single.path!;
      final newController =
          VideoPlayerController.file(File(path));

      await newController.initialize();
      await controller?.dispose();

      if (!mounted) {
        await newController.dispose();
        return;
      }

      setState(() {
        controller = newController;
        videoPath = path;
        videoName = result.files.single.name;
        status = 'Video ready';
        progress = 0;
      });
    } catch (e) {
      if (!mounted) return;
      showMessage('Video selection failed: $e');
    }
  }

  void startProgressPolling() {
    progressTimer?.cancel();

    progressTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => readProgress(),
    );
  }

  Future<void> readProgress() async {
    if (!processing || polling) return;

    polling = true;

    try {
      final value = await processor.invokeMethod<int>('getProgress');

      if (!mounted || !processing || value == null) return;

      if (value >= 0 && value <= 100) {
        setState(() {
          progress = value / 100;
          status = 'Processing video... $value%';
        });
      } else if (progress == 0) {
        setState(() {
          status = 'Preparing video...';
        });
      }
    } catch (_) {
      // Keep waiting for the native progress response.
    } finally {
      polling = false;
    }
  }

  Future<void> autoProcess() async {
    if (processing) return;

    if (videoPath == null) {
      await selectVideo();
      return;
    }

    if (!File(videoPath!).existsSync()) {
      showMessage('Original video not found.');
      return;
    }

    setState(() {
      processing = true;
      progress = 0;
      status = 'Starting video processing...';
    });

    startProgressPolling();

    try {
      final output = await processor.invokeMethod<String>(
        'processVideo',
        {'inputPath': videoPath},
      );

      progressTimer?.cancel();

      if (!mounted) return;

      setState(() {
        processing = false;
        progress = 1;
        status = 'Export complete! 100%';
      });

      showMessage('Video saved successfully: $output');
    } on PlatformException catch (e) {
      progressTimer?.cancel();

      if (!mounted) return;

      setState(() {
        processing = false;
        status = 'Processing failed';
      });

      showMessage(e.message ?? 'Video export failed');
    } catch (e) {
      progressTimer?.cancel();

      if (!mounted) return;

      setState(() {
        processing = false;
        status = 'Processing failed';
      });

      showMessage('Error: $e');
    }
  }

  void showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 5),
      ),
    );
  }

  @override
  void dispose() {
    progressTimer?.cancel();
    controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        title: const Row(
          children: [
            Icon(Icons.content_cut, color: purple, size: 29),
            SizedBox(width: 10),
            Text(
              'CopyCut',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const SizedBox(height: 15),

            const Text(
              'One Tap. Automatic Editing.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.bold,
              ),
            ),

            const SizedBox(height: 25),

            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: panel,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: purple.withValues(alpha: 0.3),
                ),
              ),
              child: videoPath == null
                  ? const Column(
                      children: [
                        SizedBox(height: 35),
                        Icon(
                          Icons.video_library_outlined,
                          size: 75,
                          color: purple,
                        ),
                        SizedBox(height: 18),
                        Text(
                          'No Video Selected',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Select a video to begin',
                          style: TextStyle(color: Colors.white54),
                        ),
                        SizedBox(height: 35),
                      ],
                    )
                  : Column(
                      children: [
                        if (controller != null &&
                            controller!.value.isInitialized)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: AspectRatio(
                              aspectRatio:
                                  controller!.value.aspectRatio,
                              child: VideoPlayer(controller!),
                            ),
                          ),
                        const SizedBox(height: 12),
                        Text(
                          videoName ?? 'Selected Video',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                        ),
                        IconButton(
                          onPressed: () {
                            setState(() {
                              if (controller!.value.isPlaying) {
                                controller!.pause();
                              } else {
                                controller!.play();
                              }
                            });
                          },
                          icon: Icon(
                            controller?.value.isPlaying == true
                                ? Icons.pause_circle
                                : Icons.play_circle,
                            size: 42,
                            color: purple,
                          ),
                        ),
                      ],
                    ),
            ),

            const SizedBox(height: 25),

            SizedBox(
              height: 58,
              child: FilledButton.icon(
                onPressed: processing ? null : autoProcess,
                icon: processing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.auto_fix_high),
                label: Text(
                  processing
                      ? 'PROCESSING...'
                      : videoPath == null
                          ? 'SELECT VIDEO'
                          : 'AUTO PROCESS',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: purple,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: purple.withValues(alpha: 0.5),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
            ),

            const SizedBox(height: 25),

            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: panel,
                borderRadius: BorderRadius.circular(17),
              ),
              child: Column(
                children: [
                  const Text(
                    'Processing Status',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 17,
                    ),
                  ),
                  const SizedBox(height: 18),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Progress',
                        style: TextStyle(color: Colors.white60),
                      ),
                      Text(
                        '${(progress * 100).round()}%',
                        style: const TextStyle(
                          color: purple,
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 12),

                  LinearProgressIndicator(
                    value: processing && progress == 0
                        ? null
                        : progress,
                    minHeight: 9,
                    color: purple,
                    backgroundColor: Colors.white12,
                    borderRadius: BorderRadius.circular(10),
                  ),

                  const SizedBox(height: 14),

                  Text(
                    status,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 25),

            const Center(
              child: Text(
                'CopyCut • Version 1.0.0',
                style: TextStyle(
                  color: Colors.white38,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
