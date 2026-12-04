import 'dart:async';
import 'dart:io' show Platform;

import 'package:dsh_app/direct/direct_realtime_call.dart';
import 'package:dsh_app/direct/direct_voice_settings.dart';
import 'package:dsh_app/speech/call/voice_call.dart';
import 'package:dsh_app/speech/realtime/realtime_transport.dart';
import 'package:dsh_app/speech/speech_audio.dart';
import 'package:dsh_app/voice/streaming_pcm.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../speech/speech_fakes.dart';

class FakeTransport implements RealtimeTransport {
  final _state = StreamController<RealtimeState>.broadcast(sync: true);
  final _audio = StreamController<Uint8List>.broadcast(sync: true);
  final _text = StreamController<String>.broadcast(sync: true);
  final _user = StreamController<String>.broadcast(sync: true);

  final sent = <Uint8List>[];
  final sentText = <String>[];
  final muted = <bool>[];
  Map<String, String>? config;
  bool closed = false;
  String? reason;

  @override
  String? get closeReason => reason;

  @override
  Stream<RealtimeState> get state => _state.stream;

  @override
  Stream<String> get incomingUserText => _user.stream;

  @override
  Stream<void> get incomingTurnDone => const Stream<void>.empty();

  @override
  Stream<String> get incomingFullText => const Stream<String>.empty();

  @override
  String get eventTrace => '';
  @override
  Stream<Uint8List> get incomingAudio => _audio.stream;
  @override
  Stream<String> get incomingText => _text.stream;

  @override
  Future<void> connect({
    required String endpoint,
    required String appId,
    required String token,
    required String model,
  }) async {
    config = {'endpoint': endpoint, 'appId': appId, 'token': token, 'model': model};
  }

  @override
  void sendAudio(Uint8List frame) => sent.add(frame);

  @override
  void sendMute(bool on) => muted.add(on);
  @override
  void sendText(String text) => sentText.add(text);

  @override
  Future<void> close() async {
    closed = true;
  }

  void audioIn(List<int> bytes) => _audio.add(Uint8List.fromList(bytes));
  void textIn(String text) => _text.add(text);

  /// 模拟服务端/网关把连接关掉。
  void serverClosed([String? why]) {
    reason = why;
    _state.add(RealtimeState.closed);
  }
}

class FakeMic extends StreamingPcmCapture {
  FakeMic() : super(channel: const MethodChannel('test/voice'), platformEvents: const Stream.empty());

  final _frames = StreamController<Uint8List>.broadcast(sync: true);
  final calls = <String>[];

  @override
  Stream<Uint8List> get frames => _frames.stream;

  @override
  Future<void> start(StreamingPcmSource source) async => calls.add('start:${source.name}');
  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<void> dispose() async {
    calls.add('dispose');
    await _frames.close();
  }

  void frame(Uint8List bytes) => _frames.add(bytes);
}

DirectRealtimeConfig configured() => const DirectRealtimeConfig(
  enabled: true,
  endpoint: 'wss://ai.example.com/realtime',
  token: 'token',
  model: '1.2.6.1',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('未配置：直接结束并提示', () async {
    final call = DirectRealtimeCall(audio: FakeAudio());
    await call.start(const DirectRealtimeConfig());
    expect(call.phase, CallPhase.ended);
    expect(call.ended, DirectCallEnd.notConfigured);
    call.dispose();
  });

  test('接通、送麦克风帧、收声音与文字、挂断', () async {
    final audio = FakeAudio();
    final transport = FakeTransport();
    final mic = FakeMic();
    final call = DirectRealtimeCall(audio: audio, transport: () => transport, microphone: mic);

    await call.start(configured());
    expect(call.phase, CallPhase.listening);
    expect(transport.config, {
      'endpoint': 'wss://ai.example.com/realtime',
      'appId': '',
      'token': 'token',
      'model': '1.2.6.1',
    });
    expect(audio.calls, contains('open:direct-realtime-call:call=true'));
    expect(audio.calls, contains('callStart:bargeIn=true'));
    // iOS / 桌面走通话采集自带的上行帧（callStart 的 pcmSession），
    // 只有 Android 才起 dsh/voice 的 streamingPcm。
    if (!Platform.isAndroid) expect(mic.calls, isNot(contains('start:call')));

    final frame = Uint8List.fromList([1, 2, 3, 4]);
    if (Platform.isAndroid) {
      mic.frame(frame);
    } else {
      audio.pcmIn(frame);
    }
    expect(transport.sent.single, frame);

    transport.audioIn([9, 8, 7]);
    transport.textIn('你好');
    await Future<void>.delayed(Duration.zero);
    expect(audio.written['direct-realtime-call'], [9, 8, 7]);
    expect(call.caption, '你好');
    expect(call.phase, CallPhase.speaking);

    audio.emit(const SpeechStart(over: false));
    expect(call.phase, CallPhase.hearing);
    expect(call.caption, isEmpty);

    await call.hangUp();
    expect(call.phase, CallPhase.ended);
    expect(call.ended, DirectCallEnd.hungUp);
    expect(transport.closed, isTrue);
    expect(mic.calls, containsAllInOrder(['stop', 'dispose']));
    expect(audio.calls, contains('callStop'));
    expect(audio.calls, contains('stop'));
  });

  test('麦克风被拒：通话以权限结束', () async {
    final audio = FakeAudio(start: CallStart.permission);
    final call = DirectRealtimeCall(audio: audio, transport: FakeTransport.new, microphone: FakeMic());
    await call.start(configured());
    expect(call.phase, CallPhase.ended);
    expect(call.ended, DirectCallEnd.permission);
    call.dispose();
  });

  test('通话中连接断开：自动重连，不结束通话', () async {
    final audio = FakeAudio();
    final first = FakeTransport();
    final second = FakeTransport();
    final transports = [first, second];
    var index = 0;
    final call = DirectRealtimeCall(
      audio: audio,
      transport: () => transports[index++],
      microphone: FakeMic(),
      reconnectDelay: Duration.zero,
    );

    await call.start(configured());
    expect(call.phase, CallPhase.listening);

    first.serverClosed('upstream usage unavailable');
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(call.ended, isNull);
    expect(call.reconnecting, isFalse);
    expect(index, 2);
    expect(call.phase, CallPhase.listening);

    await call.hangUp();
    expect(call.phase, CallPhase.ended);
    expect(second.closed, isTrue);
  });
}
