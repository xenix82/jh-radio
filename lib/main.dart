import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';

// 스파이크용(Task 2): 실행 시 --dart-define=STREAM_URL=<url> 로 주입. Task 3에서 제거.
const _url = String.fromEnvironment('STREAM_URL');

void main() => runApp(const MaterialApp(home: SpikePage()));

class SpikePage extends StatefulWidget {
  const SpikePage({super.key});
  @override
  State<SpikePage> createState() => _SpikePageState();
}

class _SpikePageState extends State<SpikePage> {
  final _player = AudioPlayer();
  String _status = 'idle';

  Future<void> _toggle() async {
    try {
      if (_player.playing) {
        await _player.stop();
        setState(() => _status = 'stopped');
      } else {
        await _player.setUrl(_url);
        setState(() => _status = 'playing');
        await _player.play();
      }
    } catch (e) {
      setState(() => _status = 'error: $e');
    }
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_url.isEmpty ? 'STREAM_URL 없음' : _status),
              ElevatedButton(onPressed: _toggle, child: const Text('재생/정지')),
            ],
          ),
        ),
      );
}
