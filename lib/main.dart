
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:video_player/video_player.dart';
import 'package:path_provider/path_provider.dart';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';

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

  String? videoPath;
  String? videoName;
  String status = 'Select a video to begin';
  String? errorDetails;

  bool processing = false;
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
      final newController = VideoPlayerController.file(File(path));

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
        errorDetails = null;
      });
    } catch (e) {
      showError('Video selection failed: $e');
    }
  }

  Future<void> autoProcess() async {
    if (processing) return;

    if (videoPath == null) {
      await selectVideo();
      return;
    }

    final input = File(videoPath!);

    if (!input.existsSync()) {
      showError('Original video not found.');
      return;
    }

    setState(() {
      processing = true;
      progress = 0;
      status = 'Preparing video...';
      errorDetails = null;
    });

    File? output;

    try {
      final directory = await getTemporaryDirectory();

      output = File(
        '${directory.path}/copycut_${DateTime.now().millisecondsSinceEpoch}.mp4',
      );

      final durationMs =
          controller?.value.duration.inMilliseconds ?? 0;

      // Video stream is copied unchanged.
      // Audio is decoded and converted to AAC.
      final arguments = <String>[
        '-y',
        '-i',
        input.path,
        '-map',
        '0:v:0',
        '-map',
        '0:a?',
        '-c:v',
        'copy',
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-movflags',
        '+faststart',
        output.path,
      ];

      final completer = Completer<void>();

      await FFmpegKit.executeWithArgumentsAsync(
        arguments,
        (session) async {
          try {
            final returnCode = await session.getReturnCode();

            if (ReturnCode.isSuccess(returnCode)) {
              if (!output!.existsSync() ||
                  output.lengthSync() == 0) {
                throw Exception('Output video is empty.');
              }

              if (mounted) {
                setState(() {
                  status = 'Saving video...';
                  progress = 0.95;
                });
              }

              final saved =
                  await processor.invokeMethod<String>(
                'saveVideo',
                {'path': output.path},
              );

              if (mounted) {
                setState(() {
                  processing = false;
                  progress = 1;
                  status = 'Export complete! 100%';
                });

                showMessage(
                  'Video saved successfully: $saved',
                );
              }
            } else {
              final logs = await session.getOutput();
              final failTrace = await session.getFailStackTrace();

              showError(
                'FFmpeg failed.\n'
                'Return code: $returnCode\n'
                '${logs ?? "No FFmpeg logs"}\n'
                '${failTrace ?? ""}',
              );
            }
          } catch (e) {
            showError('Export failed: $e');
          } finally {
            if (!completer.isCompleted) {
              completer.complete();
            }
          }
        },
        (log) {
          debugPrint(log.getMessage());
        },
        (statistics) {
          if (!mounted || !processing || durationMs <= 0) {
            return;
          }

          final currentMs = statistics.getTime();
          final value =
              (currentMs / durationMs).clamp(0.0, 0.94);

          setState(() {
            progress = value;
            status =
                'Processing video... ${(value * 100).round()}%';
          });
        },
      );

      await completer.future;
    } catch (e) {
      showError('Processing error: $e');
    } finally {
      if (output != null && output.existsSync()) {
        try {
          await output.delete();
        } catch (_) {}
      }
    }
  }

  void showError(String message) {
    if (!mounted) return;

    setState(() {
      processing = false;
      status = 'Processing failed';
      errorDetails = message;
    });
  }

  void showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 5),
      ),
    );
  }

  @override
  void dispose() {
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
                  disabledBackgroundColor:
                      purple.withValues(alpha: 0.5),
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
                    mainAxisAlignment:
                        MainAxisAlignment.spaceBetween,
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
                  if (errorDetails != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.red.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: SelectableText(
                        errorDetails!,
                        style: const TextStyle(
                          color: Colors.redAccent,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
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
