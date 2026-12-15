import 'dart:convert';

import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';

import 'audio_handler.dart' show songChannel;
import 'channel.dart';

/// 예약 재생 한 건. 저장/알람은 Android 쪽(Reserve.kt)이 맡고, 여기는 목록 편집만.
class Reserve {
  String id;
  int hour, minute;
  Set<int> days; // 월=1 … 일=7
  String channel; // 채널 id
  int volume; // 시스템 미디어 볼륨의 %
  bool on;

  Reserve({
    required this.id,
    this.hour = 7,
    this.minute = 0,
    Set<int>? days,
    required this.channel,
    this.volume = 60,
    this.on = true,
  }) : days = days ?? {1, 2, 3, 4, 5, 6, 7};

  factory Reserve.fromJson(Map<String, dynamic> j) => Reserve(
        id: j['id'] as String,
        hour: j['h'] as int,
        minute: j['m'] as int,
        days: (j['days'] as List).cast<int>().toSet(),
        channel: j['ch'] as String,
        volume: j['vol'] as int,
        on: j['on'] as bool? ?? true,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'h': hour,
        'm': minute,
        'days': (days.toList()..sort()),
        'ch': channel,
        'vol': volume,
        'on': on,
      };

  String get time =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}

const _dayNames = ['월', '화', '수', '목', '금', '토', '일'];

/// 매일 / 평일 / 주말 / 월·수·금
String daysLabel(Set<int> days) {
  if (days.length == 7) return '매일';
  if (days.isEmpty) return '요일 없음';
  if (days.length == 5 && days.containsAll({1, 2, 3, 4, 5})) return '평일';
  if (days.length == 2 && days.containsAll({6, 7})) return '주말';
  return (days.toList()..sort()).map((d) => _dayNames[d - 1]).join('·');
}

/// 지금 걸려 있는 다음 알람 (Android가 실제로 등록한 것). 없으면 null.
class NextReserve {
  final DateTime at;
  final String channel;
  const NextReserve(this.at, this.channel);
}

final nextReserve = ValueNotifier<NextReserve?>(null);

/// 앱을 켤 때/돌아올 때/예약을 고친 뒤/알람이 울린 뒤에 다시 읽는다.
Future<void> refreshNextReserve() async {
  try {
    final s = await songChannel.invokeMethod<String>('reserveNext');
    final j = s == null ? null : jsonDecode(s) as Map<String, dynamic>;
    nextReserve.value = j == null
        ? null
        : NextReserve(DateTime.fromMillisecondsSinceEpoch(j['at'] as int), j['ch'] as String);
  } catch (_) {
    nextReserve.value = null;
  }
}

/// '07:00' / '내일 07:00' / '금요일 07:00'
String nextTimeLabel(DateTime at, DateTime now) {
  final hm = '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
  final days = DateTime(at.year, at.month, at.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  return days <= 0 ? hm : days == 1 ? '내일 $hm' : '${_dayNames[at.weekday - 1]}요일 $hm';
}

/// 설정 메뉴 줄 설명: '다음 · 내일 07:00 · KBS 쿨FM' / '켜진 예약이 없어요'
String reserveSummary(NextReserve? n, List<Channel> channels, DateTime now) {
  if (n == null) return '켜진 예약이 없어요';
  final name = channels.where((c) => c.id == n.channel).firstOrNull?.name ?? '';
  return ['다음', nextTimeLabel(n.at, now), if (name.isNotEmpty) name].join(' · ');
}

Future<List<Reserve>> loadReserves() async {
  try {
    final s = await songChannel.invokeMethod<String>('reserveGet') ?? '[]';
    return [for (final j in jsonDecode(s) as List) Reserve.fromJson(j as Map<String, dynamic>)];
  } catch (_) {
    return []; // 손상됐으면 빈 목록
  }
}

/// 저장하고 알람을 건다. 성공하면 null, 실패하면 이유.
Future<String?> saveReserves(List<Reserve> l) async {
  try {
    await songChannel.invokeMethod<bool>('reserveSet', jsonEncode([for (final r in l) r.toJson()]));
    await refreshNextReserve();
    return null;
  } on PlatformException catch (e) {
    return e.message ?? e.code;
  }
}

class ReservePage extends StatefulWidget {
  final List<Channel> channels;
  const ReservePage({super.key, required this.channels});
  @override
  State<ReservePage> createState() => _ReservePageState();
}

class _ReservePageState extends State<ReservePage> {
  List<Reserve>? _list;

  @override
  void initState() {
    super.initState();
    loadReserves().then((l) => setState(() => _list = l));
  }

  String _name(String id) =>
      widget.channels.where((c) => c.id == id).firstOrNull?.name ?? '(없어진 채널)';

  Future<void> _commit() async {
    setState(() {});
    final err = await saveReserves(_list!);
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('저장하지 못했습니다: $err')));
    }
  }

  /// 새로 만들거나(old == null) 고친다. 편집 창이 저장=true, 삭제=false, 닫기=null로 닫힌다.
  Future<void> _edit(Reserve? old) async {
    if (widget.channels.isEmpty) return;
    final r = old == null
        ? Reserve(id: DateTime.now().microsecondsSinceEpoch.toString(), channel: widget.channels.first.id)
        : Reserve.fromJson(old.toJson());
    final res = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ReserveEditor(r, widget.channels, canDelete: old != null),
    );
    if (res == null) return;
    if (!res) {
      _list!.removeWhere((x) => x.id == r.id);
    } else if (old == null) {
      _list!.add(r);
    } else {
      _list![_list!.indexOf(old)] = r;
    }
    await _commit();
  }

  @override
  Widget build(BuildContext context) {
    final l = _list;
    return Scaffold(
      appBar: AppBar(title: const Text('정해진 시간에 켜기')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _edit(null),
        child: const Icon(Icons.add),
      ),
      body: l == null
          ? const SizedBox()
          : l.isEmpty
              ? const Center(child: Text('정해진 시간에 채널을 자동으로 켭니다\n+ 를 눌러 추가하세요', textAlign: TextAlign.center))
              : ListView(children: [
                  for (final r in l)
                    ListTile(
                      title: Text(r.time, style: Theme.of(context).textTheme.headlineMedium),
                      subtitle: Text('${daysLabel(r.days)} · ${_name(r.channel)} · 볼륨 ${r.volume}%'),
                      trailing: Switch(
                        value: r.on,
                        onChanged: (v) {
                          r.on = v;
                          _commit();
                        },
                      ),
                      onTap: () => _edit(r),
                    ),
                ]),
    );
  }
}

class _ReserveEditor extends StatefulWidget {
  final Reserve r;
  final List<Channel> channels;
  final bool canDelete;
  const _ReserveEditor(this.r, this.channels, {required this.canDelete});
  @override
  State<_ReserveEditor> createState() => _ReserveEditorState();
}

class _ReserveEditorState extends State<_ReserveEditor> {
  Reserve get r => widget.r;

  Future<void> _pickTime() async {
    final t = await showTimePicker(
        context: context, initialTime: TimeOfDay(hour: r.hour, minute: r.minute));
    if (t == null) return;
    setState(() {
      r.hour = t.hour;
      r.minute = t.minute;
    });
  }

  @override
  Widget build(BuildContext context) {
    final chIds = widget.channels.map((c) => c.id).toSet();
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextButton(
            onPressed: _pickTime,
            child: Text(r.time, style: Theme.of(context).textTheme.displaySmall),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 6, children: [
            ChoiceChip(
              label: const Text('매일'),
              selected: r.days.length == 7,
              onSelected: (_) => setState(() => r.days = {1, 2, 3, 4, 5, 6, 7}),
            ),
            for (var d = 1; d <= 7; d++)
              FilterChip(
                label: Text(_dayNames[d - 1]),
                selected: r.days.contains(d),
                onSelected: (v) => setState(() => v ? r.days.add(d) : r.days.remove(d)),
              ),
          ]),
          const SizedBox(height: 12),
          DropdownButton<String>(
            isExpanded: true,
            value: chIds.contains(r.channel) ? r.channel : null,
            hint: const Text('채널'),
            items: [for (final c in widget.channels) DropdownMenuItem(value: c.id, child: Text(c.name))],
            onChanged: (v) => setState(() => r.channel = v ?? r.channel),
          ),
          Row(children: [
            const Icon(Icons.volume_up_outlined),
            Expanded(
              child: Slider(
                value: r.volume.toDouble(),
                min: 10,
                max: 100,
                divisions: 9,
                label: '${r.volume}%',
                onChanged: (v) => setState(() => r.volume = v.round()),
              ),
            ),
            Text('${r.volume}%'),
          ]),
          const Text('울릴 때 폰의 미디어 볼륨을 이 값으로 맞추고, 소리를 서서히 키웁니다.',
              style: TextStyle(fontSize: 12)),
          const SizedBox(height: 12),
          Row(children: [
            if (widget.canDelete)
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('삭제')),
            const Spacer(),
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
            FilledButton(
              onPressed: r.days.isEmpty || !chIds.contains(r.channel)
                  ? null
                  : () => Navigator.pop(context, true),
              child: const Text('저장'),
            ),
          ]),
        ]),
      ),
    );
  }
}
