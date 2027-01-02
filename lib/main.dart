import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter_litert/flutter_litert.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:video_player/video_player.dart';
import 'package:path_provider/path_provider.dart';

import 'package:ffmpeg_kit_flutter_new_full/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_full/return_code.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CopyCutApp());
}

const Color bg = Color(0xFF0B0B12);
const Color panel = Color(0xFF191925);
const Color purple = Color(0xFF8B5CF6);

const MethodChannel processor = MethodChannel('copycut/processor');
const EventChannel processingEvents = EventChannel('copycut/processing_events');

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

class SongCandidate {
  SongCandidate(this.start, this.end, this.score);
  final double start;
  final double end;
  final double score;
  bool selected = false;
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
  bool selectingWatermark = false;
  double progress = 0;

  Rect? watermarkRect;
  final List<Rect> effectRects = [];
  bool mosaicMode = false;
  bool echoEnabled = true;
  double audioVolume = 1.0;
  String muteStart = '';
  String muteEnd = '';
  String audioAnalysis = '';
  bool scanningSongs = false;
  double scanProgress = 0;
  final List<SongCandidate> songCandidates = [];
  final List<SongCandidate> confirmedSongs = [];
  Offset? dragStart;
  Offset? dragCurrent;
  StreamSubscription<dynamic>? _processingSubscription;
  int? _activeSessionId;
  bool _cancelRequested = false;
  bool originalQualityMode = true;
  double playbackSpeed = 1.0;

  @override
  void initState() {
    super.initState();
    _processingSubscription = processingEvents.receiveBroadcastStream().listen((event) {
      if (event == 'cancel' && processing) {
        _cancelRequested = true;
        final sessionId = _activeSessionId;
        if (sessionId != null) {
          FFmpegKit.cancel(sessionId);
        }
        if (mounted) setState(() => status = 'Cancel requested...');
      }
    });
  }

  Future<void> selectVideo() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.video,
        allowMultiple: false,
      );

      if (result == null || result.files.single.path == null) return;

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
        watermarkRect = null;
        effectRects.clear();
        selectingWatermark = false;
        dragStart = null;
        dragCurrent = null;
        errorDetails = null;
      });
    } catch (e) {
      showError('Video selection failed: $e');
    }
  }

  Rect videoRect(Size size) {
    final videoSize = controller!.value.size;
    final videoRatio = videoSize.width / videoSize.height;
    final boxRatio = size.width / size.height;

    double width;
    double height;

    if (videoRatio > boxRatio) {
      width = size.width;
      height = width / videoRatio;
    } else {
      height = size.height;
      width = height * videoRatio;
    }

    return Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2),
      width: width,
      height: height,
    );
  }

  void startSelection(DragStartDetails details, Size size) {
    final rect = videoRect(size);
    final point = details.localPosition;
    if (!rect.contains(point)) return;

    setState(() {
      dragStart = point;
      dragCurrent = point;
      watermarkRect = null;
    });
  }

  void updateSelection(DragUpdateDetails details, Size size) {
    if (dragStart == null) return;

    final rect = videoRect(size);
    final point = Offset(
      details.localPosition.dx.clamp(rect.left, rect.right).toDouble(),
      details.localPosition.dy.clamp(rect.top, rect.bottom).toDouble(),
    );

    setState(() {
      dragCurrent = point;
    });
  }

  void finishSelection(Size size) {
    if (dragStart == null || dragCurrent == null) return;

    final rect = videoRect(size);
    final left = math.min(dragStart!.dx, dragCurrent!.dx);
    final top = math.min(dragStart!.dy, dragCurrent!.dy);
    final right = math.max(dragStart!.dx, dragCurrent!.dx);
    final bottom = math.max(dragStart!.dy, dragCurrent!.dy);

    if (right - left < 8 || bottom - top < 8) {
      setState(() {
        dragStart = null;
        dragCurrent = null;
      });
      return;
    }

    setState(() {
      watermarkRect = Rect.fromLTRB(
        ((left - rect.left) / rect.width).clamp(0.0, 1.0),
        ((top - rect.top) / rect.height).clamp(0.0, 1.0),
        ((right - rect.left) / rect.width).clamp(0.0, 1.0),
        ((bottom - rect.top) / rect.height).clamp(0.0, 1.0),
      );
      dragStart = null;
      dragCurrent = null;
      selectingWatermark = false;
      if (watermarkRect != null) effectRects.add(watermarkRect!);
    });

    showMessage('Effect area added.');
  }

  String buildVideoFilter() {
    final speedFilter = playbackSpeed == 1.0 ? '' : 'setpts=PTS/${playbackSpeed.toStringAsFixed(2)},';
    final zoom = speedFilter + 'scale=iw*1.01:ih*1.01,crop=trunc(iw/1.01/2)*2:trunc(ih/1.01/2)*2';
    if (effectRects.isEmpty) return zoom;

    final size = controller!.value.size;
    final count = effectRects.length;
    final outputs = StringBuffer('[0:v]split=${count + 1}[base0]');
    for (var i = 0; i < count; i++) {
      outputs.write('[patch$i]');
    }
    outputs.write(';');

    for (var i = 0; i < count; i++) {
      final r = effectRects[i];
      final x = math.max(0, ((r.left * size.width).round() ~/ 2) * 2);
      final y = math.max(0, ((r.top * size.height).round() ~/ 2) * 2);
      final w = math.max(2, ((r.width * size.width).round() ~/ 2) * 2);
      final h = math.max(2, ((r.height * size.height).round() ~/ 2) * 2);
      final effect = mosaicMode
          ? 'scale=iw/12:ih/12:flags=neighbor,scale=iw*12:ih*12:flags=neighbor'
          : 'boxblur=luma_radius=12:luma_power=2:chroma_radius=6:chroma_power=1';
      outputs.write('[patch$i]crop=$w:$h:$x:$y,$effect[fx$i];');
      outputs.write('[base$i][fx$i]overlay=$x:$y[base${i + 1}];');
    }
    outputs.write('[base$count]$zoom[vout]');
    return outputs.toString();
  }

  Future<void> scanMovieSongs() async {
    if (videoPath == null || scanningSongs || processing) return;
    if (!mounted) return;
    setState(() {
      scanningSongs = true;
      scanProgress = 0;
      songCandidates.clear();
      confirmedSongs.clear();
      audioAnalysis = 'Scan button tapped. Preparing offline AI scan...';
    });
    await Future<void>.delayed(const Duration(milliseconds: 80));
    File? pcmFile;
    Interpreter? interpreter;
    try {
      final dir = await getTemporaryDirectory();
      pcmFile = File(dir.path + '/copycut_scan_' + DateTime.now().millisecondsSinceEpoch.toString() + '.f32');
      final extract = await FFmpegKit.executeWithArguments(['-y','-i',videoPath!,'-vn','-ac','1','-ar','16000','-f','f32le',pcmFile.path]);
      if (!ReturnCode.isSuccess(await extract.getReturnCode()) || !pcmFile.existsSync()) throw Exception('Audio extraction failed or video has no audio.');
      final csv = await rootBundle.loadString('assets/yamnet_class_map.csv');
      final lines = csv.split(RegExp(r'\r?\n')).where((v) => v.trim().isNotEmpty).toList();
      if (lines.length != 522) throw Exception('Expected 521 YAMNet labels; found ' + (lines.length - 1).toString());
      final labels = lines.skip(1).map((line) {
        final cells = line.split(',');
        return cells.length > 2 ? cells.sublist(2).join(',').replaceAll('"','').trim() : '';
      }).toList();
      final musicIndex = labels.indexWhere((v) => v.toLowerCase() == 'music');
      final singingIndex = labels.indexWhere((v) => v.toLowerCase() == 'singing');
      if (musicIndex < 0 || singingIndex < 0) throw Exception('Music/Singing labels missing.');
      interpreter = await Interpreter.fromAsset('assets/yamnet_classification.tflite');
      interpreter.allocateTensors();
      final inputShape = interpreter.getInputTensor(0).shape;
      final outputs = interpreter.getOutputTensors();
      final scoreIndex = outputs.indexWhere((t) => t.shape.isNotEmpty && t.shape.last == 521);
      final validInputShape = (inputShape.length == 1 && inputShape[0] == 15600) || (inputShape.length == 2 && inputShape[0] == 1 && inputShape[1] == 15600);
      if (!validInputShape || scoreIndex < 0) throw Exception('Unsupported YAMNet tensor shape. Input: ' + inputShape.toString() + ', output: ' + (scoreIndex < 0 ? outputs.map((t) => t.shape.toString()).join(', ') : outputs[scoreIndex].shape.toString()));
      const rate = 16000, windowSize = 15600, hop = 7680;
      final audio = await pcmFile.open(mode: FileMode.read);
      final sampleCount = pcmFile.lengthSync() ~/ 4;
      final totalWindows = math.max(1, ((sampleCount - 1) / hop).ceil());
      final hits = <List<double>>[];
      var maxSingingScore = 0.0;
      var index = 0;
      try {
        while (index * hop < sampleCount) {
          final start = index * hop;
          await audio.setPosition(start * 4);
          final bytes = await audio.read(windowSize * 4);
          final view = ByteData.sublistView(bytes);
          final samples = List<double>.filled(windowSize, 0);
          final count = math.min(windowSize, bytes.length ~/ 4);
          for (var j = 0; j < count; j++) { samples[j] = view.getFloat32(j * 4, Endian.little).clamp(-1.0, 1.0); }
          final shape = outputs[scoreIndex].shape;
          final output = shape.length == 1
              ? List<double>.filled(521, 0)
              : List.generate(shape[0], (_) => List<double>.filled(521, 0));
          interpreter.run(inputShape.length == 1 ? samples : [samples], output);
          final scores = shape.length == 1 ? output as List<double> : (output as List<List<double>>)[0];
          final singing = scores[singingIndex];
          if (singing > maxSingingScore) maxSingingScore = singing;
          // YAMNet's Singing score can be modest on movie mixes; use a lower
          // threshold and keep manual preview/confirmation to control false positives.
          if (singing >= 0.08) hits.add([start / rate, math.min(sampleCount, start + windowSize) / rate, singing]);
          index++;
          if (mounted && index % 5 == 0) setState(() { scanProgress = (index / totalWindows).clamp(0.0,1.0); audioAnalysis = 'AI scanning... ' + (scanProgress * 100).round().toString() + '%'; });
        }
      } finally { await audio.close(); }
      final merged = <SongCandidate>[];
      for (final hit in hits) {
        if (merged.isEmpty || hit[0] - merged.last.end > 1.2) { merged.add(SongCandidate(hit[0],hit[1],hit[2])); }
        else { final last = merged.removeLast(); merged.add(SongCandidate(last.start,math.max(last.end,hit[1]),math.max(last.score,hit[2]))); }
      }
      final candidates = merged.where((v) => v.end - v.start >= 0.5).toList();
      if (!mounted) return;
      setState(() { songCandidates.addAll(candidates); scanProgress = 1; audioAnalysis = candidates.isEmpty ? 'No singing candidates found. Highest Singing score: ' + (maxSingingScore * 100).toStringAsFixed(1) + '%. Try a clearer/louder vocal sample.' : 'Found ' + candidates.length.toString() + ' possible singing sections. Highest score: ' + (maxSingingScore * 100).toStringAsFixed(1) + '%. Preview and confirm each one.'; });
    } catch (e) { if (mounted) setState(() => audioAnalysis = 'AI scan failed: ' + e.toString()); }
    finally {
      interpreter?.close();
      if (pcmFile != null && await pcmFile.exists()) { try { await pcmFile.delete(); } catch (_) {} }
      if (mounted) setState(() => scanningSongs = false);
    }
  }

  String formatCandidateTime(double value) { final n = value.floor(); return (n ~/ 60).toString().padLeft(2,'0') + ':' + (n % 60).toString().padLeft(2,'0'); }
  Future<void> previewSongCandidate(SongCandidate candidate) async { if (controller == null) return; await controller!.seekTo(Duration(milliseconds:(candidate.start * 1000).round())); await controller!.play(); showMessage('Preview started. Listen and pause manually.'); }
  void confirmSongCandidates() { setState(() { confirmedSongs..clear()..addAll(songCandidates.where((v) => v.selected)); }); showMessage(confirmedSongs.length.toString() + ' sections confirmed for mute.'); }

  Future<void> analyzeSilence() async {
    if (videoPath == null || processing) return;
    setState(() => audioAnalysis = 'Checking audio for silent sections...');
    try {
      final args = [
        '-i', videoPath!,
        '-af', 'silencedetect=noise=-35dB:d=0.5',
        '-f', 'null', '-'
      ];
      final session = await FFmpegKit.executeWithArguments(args);
      final output = await session.getOutput() ?? '';
      final matches = RegExp(r'silence_start:.*|silence_end:.*')
          .allMatches(output)
          .map((m) => m.group(0)!)
          .join('\\n');
      if (!mounted) return;
      setState(() {
        audioAnalysis = matches.isEmpty
            ? 'No silent sections detected at -35 dB threshold.'
            : 'Silent sections found:\\n$matches';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => audioAnalysis = 'Audio analysis failed: $e');
    }
  }

  Future<void> autoProcess() async {
    if (processing) return;
    if (videoPath == null) { await selectVideo(); return; }
    final input = File(videoPath!);
    if (!input.existsSync()) { showError('Original video not found.'); return; }
    if (selectingWatermark) { showError('Finish logo area selection first.'); return; }

    setState(() {
      processing = true;
      progress = 0;
      status = 'Preparing video...';
      errorDetails = null;
    });

    File? output;
    _cancelRequested = false;
    _activeSessionId = null;

    try {
      await processor.invokeMethod('startProcessingService', {
        'progress': 0,
        'status': 'Preparing video',
      });
      final directory = await getTemporaryDirectory();
      output = File(directory.path + '/copycut_' +
          DateTime.now().millisecondsSinceEpoch.toString() + '.mp4');
      final durationMs = controller?.value.duration.inMilliseconds ?? 0;
      final sourceDurationSeconds = durationMs / 1000.0;
      final sourceBitrateKbps = sourceDurationSeconds > 0
          ? (input.lengthSync() * 8 / sourceDurationSeconds / 1000).round()
          : 1000;
      final targetVideoBitrateKbps = originalQualityMode
          ? math.max(250, sourceBitrateKbps - 96)
          : 300;
      final arguments = <String>[
        '-y', '-i', input.path,
        '-map', watermarkRect == null ? '0:v:0' : '[vout]',
        '-map', '0:a:0?',
        watermarkRect == null ? '-vf' : '-filter_complex',
        buildVideoFilter(),
        '-c:v', 'libopenh264',
        '-b:v', targetVideoBitrateKbps.toString() + 'k',
        if (!originalQualityMode) ...[
          '-maxrate', '350k', '-bufsize', '600k',
        ],
        '-pix_fmt', 'yuv420p',
        '-c:a', 'aac', '-b:a', '96k',
        '-af',
        [
          // Slightly raise pitch by 3% and compensate duration so timing stays aligned.
          'asetrate=49440,aresample=48000,atempo=0.97087',
          if (playbackSpeed != 1.0) 'atempo=' + playbackSpeed.toStringAsFixed(2),
          'volume=' + audioVolume.toStringAsFixed(2),
          if (echoEnabled) 'aecho=0.8:0.90:180:0.45',
          if ((double.tryParse(muteEnd) ?? 0) > (double.tryParse(muteStart) ?? 0))
            "volume=0:enable='between(t," + (double.tryParse(muteStart) ?? 0).toString() +
            "," + (double.tryParse(muteEnd) ?? 0).toString() + ")'",
          if (confirmedSongs.isNotEmpty)
            "volume=0:enable='" + confirmedSongs
                .map((segment) => 'between(t,'
                    + segment.start.toStringAsFixed(3) + ','
                    + segment.end.toStringAsFixed(3) + ')')
                .join('+') + "'",
        ].join(','),
        '-movflags', '+faststart', output.path,
      ];

      final completer = Completer<void>();
      final ffmpegSession = await FFmpegKit.executeWithArgumentsAsync(
        arguments,
        (session) async {
          try {
            final returnCode = await session.getReturnCode();
            if (ReturnCode.isSuccess(returnCode)) {
              if (!output!.existsSync() || output.lengthSync() == 0) {
                throw Exception('Output video is empty.');
              }
              if (mounted) {
                setState(() { status = 'Saving video...'; progress = 0.95; });
              }
              await processor.invokeMethod('updateProcessingService', {
                'progress': 95, 'status': 'Saving video',
              });
              final saved = await processor.invokeMethod<String>(
                'saveVideo', {'path': output.path},
              );
              if (mounted) {
                setState(() {
                  processing = false;
                  progress = 1;
                  status = 'Export complete! 100%';
                });
                showMessage('Video saved successfully: ' + (saved ?? 'Gallery'));
              }
            } else if (_cancelRequested || ReturnCode.isCancel(returnCode)) {
              if (mounted) {
                setState(() {
                  processing = false;
                  progress = 0;
                  status = 'Processing cancelled';
                });
              }
            } else {
              final logs = await session.getOutput();
              final failTrace = await session.getFailStackTrace();
              showError('FFmpeg failed.\\nReturn code: ' + returnCode.toString() +
                  '\\n' + (logs ?? 'No FFmpeg logs') + '\\n' + (failTrace ?? ''));
            }
          } catch (e) {
            showError('Export failed: ' + e.toString());
          } finally {
            if (!completer.isCompleted) completer.complete();
          }
        },
        (log) { debugPrint(log.getMessage()); },
        (statistics) {
          if (!mounted || !processing || durationMs <= 0) return;
          final value = (statistics.getTime() / durationMs).clamp(0.0, 0.94);
          setState(() {
            progress = value;
            status = 'Processing video... ' + (value * 100).round().toString() + '%';
          });
          processor.invokeMethod('updateProcessingService', {
            'progress': (value * 100).round(), 'status': 'Processing video',
          });
        },
      );
      _activeSessionId = ffmpegSession.getSessionId();
      if (_cancelRequested) await FFmpegKit.cancel(_activeSessionId);
      await completer.future;
    } catch (e) {
      showError('Processing error: ' + e.toString());
    } finally {
      _activeSessionId = null;
      try { await processor.invokeMethod('stopProcessingService'); } catch (_) {}
      if (output != null && output.existsSync()) {
        try { await output.delete(); } catch (_) {}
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

  Widget buildVideoPreview() {
    if (controller == null || !controller!.value.isInitialized) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final rect = videoRect(size);

        return GestureDetector(
          onPanStart: selectingWatermark
              ? (details) => startSelection(details, size)
              : null,
          onPanUpdate: selectingWatermark
              ? (details) => updateSelection(details, size)
              : null,
          onPanEnd: selectingWatermark ? (_) => finishSelection(size) : null,
          child: Stack(
            children: [
              Center(
                child: SizedBox(
                  width: rect.width,
                  height: rect.height,
                  child: VideoPlayer(controller!),
                ),
              ),
              for (final selected in effectRects)
                Positioned(
                  left: rect.left + selected.left * rect.width,
                  top: rect.top + selected.top * rect.height,
                  width: selected.width * rect.width,
                  height: selected.height * rect.height,
                  child: IgnorePointer(
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.greenAccent, width: 2),
                        color: Colors.greenAccent.withValues(alpha: 0.12),
                      ),
                    ),
                  ),
                ),
              if (watermarkRect != null)
                Positioned(
                  left: rect.left + watermarkRect!.left * rect.width,
                  top: rect.top + watermarkRect!.top * rect.height,
                  width: watermarkRect!.width * rect.width,
                  height: watermarkRect!.height * rect.height,
                  child: IgnorePointer(
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Colors.greenAccent,
                          width: 2,
                        ),
                        color: Colors.greenAccent.withValues(alpha: 0.12),
                      ),
                    ),
                  ),
                ),
              if (dragStart != null && dragCurrent != null)
                Positioned(
                  left: math.min(dragStart!.dx, dragCurrent!.dx),
                  top: math.min(dragStart!.dy, dragCurrent!.dy),
                  width: (dragStart!.dx - dragCurrent!.dx).abs(),
                  height: (dragStart!.dy - dragCurrent!.dy).abs(),
                  child: IgnorePointer(
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Colors.orangeAccent,
                          width: 2,
                        ),
                        color: Colors.orangeAccent.withValues(alpha: 0.15),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _processingSubscription?.cancel();
    controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop: !processing,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && processing) {
          processor.invokeMethod<bool>('moveTaskToBack');
        }
      },
      child: Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        title: const Row(
          children: [
            Icon(Icons.content_cut, color: purple, size: 29),
            SizedBox(width: 10),
            Text(
              'CopyCut',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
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
              style: TextStyle(fontSize: 23, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 25),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: panel,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: purple.withValues(alpha: 0.3)),
              ),
              child: videoPath == null
                  ? const Column(
                      children: [
                        SizedBox(height: 35),
                        Icon(Icons.video_library_outlined, size: 75, color: purple),
                        SizedBox(height: 18),
                        Text(
                          'No Video Selected',
                          style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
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
                        SizedBox(
                          height: 230,
                          width: double.infinity,
                          child: buildVideoPreview(),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          videoName ?? 'Selected Video',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                        ),
                        IconButton(
                          onPressed: () async {
                            if (controller == null) return;
                            if (controller!.value.isPlaying) {
                              await controller!.pause();
                            } else {
                              await controller!.play();
                            }
                            if (mounted) setState(() {});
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
            const SizedBox(height: 16),
            if (videoPath != null) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Mosaic effect (off = blur)'),
                value: mosaicMode,
                onChanged: processing ? null : (v) => setState(() => mosaicMode = v),
              ),
              Text('Effect areas selected: ${effectRects.length}'),
              OutlinedButton.icon(
                onPressed: processing ? null : () {
                  setState(() {
                    selectingWatermark = !selectingWatermark;
                    watermarkRect = null;
                    dragStart = null;
                    dragCurrent = null;
                  });
                },
                icon: const Icon(Icons.crop_free),
                label: Text(selectingWatermark ? 'CANCEL SELECTION' : 'ADD BLUR / MOSAIC AREA'),
              ),
              if (selectingWatermark)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('Drag around a logo or area. Tap ADD AREA again to finish each selection.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.orangeAccent)),
                ),
              TextButton.icon(
                onPressed: processing || effectRects.isEmpty ? null : () {
                  setState(() { effectRects.clear(); watermarkRect = null; });
                },
                icon: const Icon(Icons.delete_outline),
                label: const Text('Clear all selected areas'),
              ),
              const Divider(height: 28),
              const Text('Video speed', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              SegmentedButton<double>(
                segments: const [
                  ButtonSegment<double>(value: 0.5, label: Text('0.5×')),
                  ButtonSegment<double>(value: 0.75, label: Text('0.75×')),
                  ButtonSegment<double>(value: 1.0, label: Text('1×')),
                  ButtonSegment<double>(value: 1.5, label: Text('1.5×')),
                  ButtonSegment<double>(value: 2.0, label: Text('2×')),
                ],
                selected: {playbackSpeed},
                onSelectionChanged: processing ? null : (values) async {
                  final speed = values.first;
                  setState(() => playbackSpeed = speed);
                  if (controller != null && controller!.value.isInitialized) {
                    await controller!.setPlaybackSpeed(speed);
                  }
                },
              ),
              const SizedBox(height: 6),
              const Text(
                'Speed applies to video and audio during preview and export.',
                style: TextStyle(color: Colors.white60, fontSize: 12),
              ),
              const Divider(height: 28),
              const Text('Export quality', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment<bool>(value: true, label: Text('Original Quality')),
                  ButtonSegment<bool>(value: false, label: Text('Small Size')),
                ],
                selected: {originalQualityMode},
                onSelectionChanged: processing
                    ? null
                    : (values) => setState(() => originalQualityMode = values.first),
              ),
              const SizedBox(height: 6),
              Text(
                originalQualityMode
                    ? 'Keeps the source resolution and targets a bitrate close to the original file.'
                    : 'Uses a lower video bitrate to reduce the exported file size.',
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
              const SizedBox(height: 18),
              const Text('Audio volume', style: TextStyle(fontWeight: FontWeight.bold)),
              Row(children: [
                const Icon(Icons.volume_down),
                Expanded(child: Slider(
                  value: audioVolume, min: 0, max: 2, divisions: 20,
                  label: '${(audioVolume * 100).round()}%',
                  onChanged: processing ? null : (v) => setState(() => audioVolume = v),
                )),
                Text('${(audioVolume * 100).round()}%'),
              ]),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Echo effect'),
                value: echoEnabled,
                onChanged: processing ? null : (v) => setState(() => echoEnabled = v),
              ),
              const Text('Mute audio between seconds (leave both empty to skip)'),
              Row(children: [
                Expanded(child: TextField(
                  enabled: !processing,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Start seconds'),
                  onChanged: (v) => muteStart = v,
                )),
                const SizedBox(width: 12),
                Expanded(child: TextField(
                  enabled: !processing,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'End seconds'),
                  onChanged: (v) => muteEnd = v,
                )),
              ]),
              const Divider(height: 28),
              const Text('AI Movie Song Scanner', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              const Text('Detects singing vocals only. Instrumental-only music is not targeted. Some non-singing sounds may still be flagged, so preview every section before confirming.', style: TextStyle(color: Colors.white60, fontSize: 12)),
              SizedBox(width: double.infinity, child: OutlinedButton.icon(onPressed: (processing || scanningSongs || videoPath == null) ? null : () { scanMovieSongs(); }, icon: scanningSongs ? const SizedBox(width: 18,height: 18,child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.music_note), label: Text(scanningSongs ? 'SCANNING...' : 'SCAN MOVIE FOR SONGS'))),
              if (scanningSongs) LinearProgressIndicator(value: scanProgress == 0 ? null : scanProgress),
              for (var i = 0; i < songCandidates.length; i++)
                Card(color: panel, child: Column(children: [
                  CheckboxListTile(value: songCandidates[i].selected, onChanged: (v) => setState(() => songCandidates[i].selected = v ?? false), title: Text('Possible music ' + (i + 1).toString()), subtitle: Text(formatCandidateTime(songCandidates[i].start) + ' - ' + formatCandidateTime(songCandidates[i].end) + ' • Score ' + (songCandidates[i].score * 100).round().toString() + '%')),
                  TextButton.icon(onPressed: () => previewSongCandidate(songCandidates[i]), icon: const Icon(Icons.play_arrow), label: const Text('PREVIEW')),
                ])),
              if (songCandidates.isNotEmpty) FilledButton(onPressed: confirmSongCandidates, child: Text('CONFIRM SELECTED (' + songCandidates.where((v) => v.selected).length.toString() + ')')),
              if (confirmedSongs.isNotEmpty) Text('Confirmed sections to mute: ' + confirmedSongs.length.toString(), style: const TextStyle(color: Colors.greenAccent)),
              OutlinedButton.icon(
                onPressed: processing ? null : analyzeSilence,
                icon: const Icon(Icons.graphic_eq),
                label: const Text('DETECT SILENT SECTIONS'),
              ),
              if (audioAnalysis.isNotEmpty)
                SelectableText(audioAnalysis, style: const TextStyle(fontSize: 12, color: Colors.white70)),
            ],
            const SizedBox(height: 18),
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
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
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
                  const Text(
                    'Processing Status',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Progress', style: TextStyle(color: Colors.white60)),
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
                    value: processing && progress == 0 ? null : progress,
                    minHeight: 9,
                    color: purple,
                    backgroundColor: Colors.white12,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    status,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white60, fontSize: 13),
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
                        style: const TextStyle(color: Colors.redAccent, fontSize: 12),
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
                style: TextStyle(color: Colors.white38, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
