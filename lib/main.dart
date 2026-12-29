import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:video_player/video_player.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CopyCutApp());
}

const Color bg = Color(0xFF0B0B12);
const Color panel = Color(0xFF191925);
const Color purple = Color(0xFF8B5CF6);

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
  bool loading = false;
  String status = 'Ready to start';
  double progress = 0;

  Future<void> selectVideo() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.video,
        allowMultiple: false,
        withData: false,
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
        status = 'Video selected';
        progress = 0;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Video error: $e')),
      );
    }
  }

  Future<void> autoProcess() async {
    if (videoPath == null) {
      await selectVideo();
      return;
    }

    // Actual processing engine will be connected next.
    setState(() {
      status = 'Processing engine not connected yet';
    });

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Video selected successfully. Processing engine is next.',
        ),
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
                fontWeight: FontWeight.bold,
                fontSize: 24,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: () {
              showAboutDialog(
                context: context,
                applicationName: 'CopyCut',
                applicationVersion: '1.0.0',
                applicationLegalese: 'Offline Video Editor',
              );
            },
            icon: const Icon(Icons.info_outline),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const SizedBox(height: 12),
            const Text(
              'One Tap. Automatic Editing.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Your video editing workspace',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white54),
            ),
            const SizedBox(height: 30),

            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: panel,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: purple.withValues(alpha: 0.25),
                ),
              ),
              child: videoPath == null
                  ? const Column(
                      children: [
                        SizedBox(height: 30),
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
                          'Select a video to begin editing',
                          style: TextStyle(color: Colors.white54),
                        ),
                        SizedBox(height: 30),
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
                        const SizedBox(height: 14),
                        Text(
                          videoName ?? 'Selected Video',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 10),
                        if (controller != null)
                          IconButton.filled(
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
                              controller!.value.isPlaying
                                  ? Icons.pause
                                  : Icons.play_arrow,
                            ),
                          ),
                      ],
                    ),
            ),

            const SizedBox(height: 25),

            SizedBox(
              height: 58,
              child: FilledButton.icon(
                onPressed: loading ? null : autoProcess,
                icon: const Icon(Icons.auto_fix_high),
                label: Text(
                  videoPath == null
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
                  const Row(
                    children: [
                      Icon(
                        Icons.settings_suggest,
                        color: purple,
                      ),
                      SizedBox(width: 10),
                      Text(
                        'Processing Status',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 17),
                  LinearProgressIndicator(
                    value: progress,
                    backgroundColor: Colors.white12,
                    color: purple,
                    minHeight: 7,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  const SizedBox(height: 12),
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

            const SizedBox(height: 24),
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

