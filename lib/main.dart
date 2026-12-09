import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:permission_handler/permission_handler.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PixelBeatApp());
}

class PixelBeatApp extends StatefulWidget {
  const PixelBeatApp({super.key});
  @override
  State<PixelBeatApp> createState() => _PixelBeatAppState();
}

class _PixelBeatAppState extends State<PixelBeatApp> {
  ColorScheme _darkScheme = ColorScheme.fromSeed(seedColor: const Color(0xFF6750A4), brightness: Brightness.dark);

  Future<void> updateDynamicPalette(Uint8List? artBytes) async {
    if (artBytes == null || artBytes.isEmpty) {
      setState(() {
        _darkScheme = ColorScheme.fromSeed(seedColor: const Color(0xFF6750A4), brightness: Brightness.dark);
      });
      return;
    }
    try {
      final scheme = await ColorScheme.fromImageProvider(
        provider: MemoryImage(artBytes),
        brightness: Brightness.dark,
      );
      if (mounted) setState(() => _darkScheme = scheme);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PixelBeat',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorScheme: _darkScheme),
      home: PlayerHomeScreen(onArtworkChanged: updateDynamicPalette),
    );
  }
}

class PlayerHomeScreen extends StatefulWidget {
  final Future<void> Function(Uint8List?) onArtworkChanged;
  const PlayerHomeScreen({super.key, required this.onArtworkChanged});

  @override
  State<PlayerHomeScreen> createState() => _PlayerHomeScreenState();
}

class _PlayerHomeScreenState extends State<PlayerHomeScreen> with SingleTickerProviderStateMixin {
  final OnAudioQuery _audioQuery = OnAudioQuery();
  final AudioPlayer _player = AudioPlayer();
  late final AnimationController _waveCtrl;

  List<SongModel> _songs = [];
  int _currentIndex = -1;
  Uint8List? _currentArt;
  bool _loading = true;
  bool _playing = false;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;

  @override
  void initState() {
    super.initState();
    _waveCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();
    _initLibrary();

    _player.playingStream.listen((p) {
      if (mounted) setState(() => _playing = p);
    });
    _player.positionStream.listen((p) {
      if (mounted) setState(() => _pos = p);
    });
    _player.durationStream.listen((d) {
      if (mounted && d != null) setState(() => _dur = d);
    });
    _player.playerStateStream.listen((st) {
      if (st.processingState == ProcessingState.completed && _songs.isNotEmpty) {
        _playAt((_currentIndex + 1) % _songs.length);
      }
    });
  }

  Future<void> _initLibrary() async {
    await [Permission.audio, Permission.storage].request();
    final list = await _audioQuery.querySongs(
      sortType: SongSortType.DATE_ADDED,
      orderType: OrderType.DESC_OR_GREATER,
      uriType: UriType.EXTERNAL,
    );
    if (mounted) {
      setState(() {
        _songs = list.where((s) => (s.duration ?? 0) > 15000).toList();
        _loading = false;
      });
    }
  }

  Future<void> _playAt(int idx) async {
    if (idx < 0 || idx >= _songs.length) return;
    HapticFeedback.lightImpact();
    final song = _songs[idx];
    setState(() => _currentIndex = idx);
    final art = await _audioQuery.queryArtwork(song.id, ArtworkType.AUDIO, size: 512);
    if (mounted) setState(() => _currentArt = art);
    await widget.onArtworkChanged(art);
    await _player.setAudioSource(AudioSource.uri(Uri.parse(song.uri!)));
    await _player.play();
  }

  @override
  void dispose() {
    _waveCtrl.dispose();
    _player.dispose();
    super.dispose();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  void _openFullPlayer() {
    if (_currentIndex < 0) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
      builder: (_) => StreamBuilder<Duration>(
        stream: _player.positionStream,
        builder: (ctx, _) {
          final cs = Theme.of(ctx).colorScheme;
          final song = _songs[_currentIndex];
          final progress = _dur.inMilliseconds > 0 ? (_pos.inMilliseconds / _dur.inMilliseconds).clamp(0.0, 1.0) : 0.0;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(26, 20, 26, 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(width: 40, height: 4, decoration: BoxDecoration(color: cs.outlineVariant, borderRadius: BorderRadius.circular(4))),
                  const SizedBox(height: 28),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 500),
                    width: 260,
                    height: 260,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(_playing ? 56 : 28),
                      image: _currentArt != null ? DecorationImage(image: MemoryImage(_currentArt!), fit: BoxFit.cover) : null,
                    ),
                    child: _currentArt == null ? Icon(Icons.music_note_rounded, size: 96, color: cs.onPrimaryContainer) : null,
                  ),
                  const SizedBox(height: 28),
                  Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 4),
                  Text(song.artist ?? 'Неизвестный исполнитель', maxLines: 1, style: TextStyle(fontSize: 15, color: cs.onSurfaceVariant)),
                  const SizedBox(height: 24),
                  GestureDetector(
                    onTapDown: (d) {
                      final box = ctx.findRenderObject() as RenderBox?;
                      if (box != null && _dur.inMilliseconds > 0) {
                        final rel = (d.localPosition.dx / (box.size.width - 52)).clamp(0.0, 1.0);
                        _player.seek(Duration(milliseconds: (_dur.inMilliseconds * rel).round()));
                      }
                    },
                    child: AnimatedBuilder(
                      animation: _waveCtrl,
                      builder: (_, __) => SizedBox(
                        height: 18,
                        width: double.infinity,
                        child: CustomPaint(
                          painter: _PixelWavyPainter(
                            progress: progress,
                            phase: _playing ? _waveCtrl.value * 2 * pi : 0,
                            active: _playing,
                            color: cs.primary,
                            track: cs.surfaceContainerHighest,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(_fmt(_pos), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                      Text(_fmt(_dur), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton.filledTonal(iconSize: 32, onPressed: () => _playAt((_currentIndex - 1 + _songs.length) % _songs.length), icon: const Icon(Icons.skip_previous_rounded)),
                      const SizedBox(width: 20),
                      FilledButton(
                        style: FilledButton.styleFrom(minimumSize: const Size(78, 78), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(_playing ? 26 : 39))),
                        onPressed: () => _playing ? _player.pause() : _player.play(),
                        child: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 40),
                      ),
                      const SizedBox(width: 20),
                      IconButton.filledTonal(iconSize: 32, onPressed: () => _playAt((_currentIndex + 1) % _songs.length), icon: const Icon(Icons.skip_next_rounded)),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('PixelBeat', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 24)),
        actions: [IconButton(onPressed: _initLibrary, icon: const Icon(Icons.refresh_rounded))],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : (_songs.isEmpty
              ? const Center(child: Text('Музыка на телефоне не найдена'))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
                  itemCount: _songs.length,
                  itemBuilder: (_, idx) {
                    final s = _songs[idx];
                    final isCur = idx == _currentIndex;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(color: isCur ? cs.secondaryContainer : cs.surfaceContainerLow, borderRadius: BorderRadius.circular(22)),
                      child: ListTile(
                        onTap: () => _playAt(idx),
                        leading: QueryArtworkWidget(
                          id: s.id,
                          type: ArtworkType.AUDIO,
                          artworkBorder: BorderRadius.circular(14),
                          nullArtworkWidget: CircleAvatar(backgroundColor: cs.primaryContainer, child: Icon(Icons.music_note_rounded, color: cs.onPrimaryContainer)),
                        ),
                        title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(s.artist ?? 'Неизвестен', maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: isCur ? Icon(_playing ? Icons.graphic_eq_rounded : Icons.pause_rounded, color: cs.primary) : null,
                      ),
                    );
                  },
                )),
      bottomNavigationBar: _currentIndex < 0
          ? null
          : GestureDetector(
              onTap: _openFullPlayer,
              child: Container(
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(28)),
                child: Row(
                  children: [
                    CircleAvatar(radius: 22, backgroundImage: _currentArt != null ? MemoryImage(_currentArt!) : null, child: _currentArt == null ? const Icon(Icons.music_note_rounded) : null),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_songs[_currentIndex].title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w800, color: cs.onPrimaryContainer)),
                          Text(_songs[_currentIndex].artist ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onPrimaryContainer.withOpacity(0.8))),
                        ],
                      ),
                    ),
                    IconButton.filled(onPressed: () => _playing ? _player.pause() : _player.play(), icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded)),
                  ],
                ),
              ),
            ),
    );
  }
}

class _PixelWavyPainter extends CustomPainter {
  final double progress;
  final double phase;
  final bool active;
  final Color color;
  final Color track;
  _PixelWavyPainter({required this.progress, required this.phase, required this.active, required this.color, required this.track});

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height / 2;
    final activeW = size.width * progress;
    canvas.drawLine(Offset(activeW, midY), Offset(size.width, midY), Paint()..color = track..strokeWidth = 3.5..strokeCap = StrokeCap.round);
    if (activeW > 2) {
      final path = Path();
      for (double x = 0; x <= activeW; x += 2) {
        final y = active ? midY + sin((x * 0.24) - phase) * 3.5 : midY;
        x == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      canvas.drawPath(path, Paint()..color = color..strokeWidth = 4.0..strokeCap = StrokeCap.round..style = PaintingStyle.stroke);
    }
  }

  @override
  bool shouldRepaint(_PixelWavyPainter old) => old.phase != phase || old.progress != progress || old.active != active;
}
