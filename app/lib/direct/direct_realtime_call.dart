// 直连模式的实时通话：把豆包 Realtime 传输、原生麦克风与通话播放接在一起。
//
// 麦克风：原生通话采集（dsh/speech 的 callStart，带回声消除与降噪）负责开麦；
// 连续帧来自 dsh/voice 的 streamingPcm 抽取（source=call），20 ms 16 kHz PCM
// 直接送实时接口，由服务端自己判停、自己回答（全双工）。
//
// 播放：incomingAudio（24 kHz PCM）交给 dsh/speech 的 call 流边收边播；人说话
// 盖过它时原生会先把它压低并通知 speechStart(over)，这里稍后恢复音量。
//
// 连接断了（网关上游不可用、网络切换等）不结束通话：保留麦克风与播放，
// 退避重连；几轮都连不上才把原因交给通话页。

import 'dart:async';
import 'dart:io' show Platform;

import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../speech/call/voice_call.dart' show CallPhase;
import '../speech/realtime/realtime_transport.dart';
import '../speech/speech_audio.dart';
import '../voice/streaming_pcm.dart';
import 'direct_voice_settings.dart';
import 'doubao_realtime.dart';

enum DirectCallEnd { hungUp, notConfigured, permission, microphone, failed }

class DirectRealtimeCall extends ChangeNotifier {
  DirectRealtimeCall({
    required this.audio,
    RealtimeTransport Function()? transport,
    StreamingPcmCapture? microphone,
    this.reconnectDelay = const Duration(milliseconds: 600),
  }) : _transportFactory = transport ?? DoubaoRealtimeTransport.new,
       _mic = microphone ?? StreamingPcmCapture();

  static const _streamId = 'direct-realtime-call';

  /// 通话上行 PCM 的会话号，非 0 时原生才会把采集帧发过来。
  static const _pcmSession = 1;

  /// 诊断计数：上行帧 / 收到的文字增量 / 收到的音频块。挂断时落盘，方便事后查。
  int _sentFrames = 0;
  int _gotTexts = 0;
  int _gotAudio = 0;
  int _gotUserTexts = 0;

  /// 断线后最多重连几轮（约 18 秒，够一次网络切换回来）。
  static const _reconnectRounds = 8;

  final SpeechAudio audio;
  final RealtimeTransport Function() _transportFactory;
  final StreamingPcmCapture _mic;

  /// 每轮重连前的等待基数（第 n 轮等 n 倍）。
  final Duration reconnectDelay;

  DirectRealtimeConfig? _settings;
  RealtimeTransport? _transport;

  CallPhase _phase = CallPhase.starting;
  DirectCallEnd? _ended;
  bool _muted = false;
  bool _speaker = true;
  double _micLevel = 0;
  double _voiceLevel = 0;
  String _caption = '';

  /// 人这一句的识别结果（整句快照）。模型开口后仍保留在界面上，
  /// 方便对不上话时一眼看出是"没听到我说的"还是"听到了没回"。
  String _userCaption = '';
  String? _error;
  DateTime? _since;
  bool _ending = false;
  bool _disposed = false;
  bool _reconnecting = false;
  String? _closeReason;

  /// 这一轮人说话之后，模型是否已经开始出声/出字（决定 utterance 后要不要显示想一想）。
  bool _answered = false;

  Timer? _idle;
  Timer? _duck;

  /// 人说完后补发的静音帧：服务端靠 VAD 判停才回答，采集的静音不够长时
  /// 会一直等下去（这正是一说话页面就卡在"在想"的原因）。
  Timer? _silence;
  int _silenceLeft = 0;

  /// 下行音频的写入队列（保序）。
  Future<void> _writes = Future<void>.value();

  StreamSubscription<SpeechAudioEvent>? _audioSub;
  StreamSubscription<Uint8List>? _framesSub;
  StreamSubscription<Uint8List>? _micSub;
  StreamSubscription<Uint8List>? _inAudioSub;
  StreamSubscription<String>? _textSub;
  StreamSubscription<String>? _userSub;
  StreamSubscription<void>? _doneSub;
  StreamSubscription<String>? _fullTextSub;
  StreamSubscription<RealtimeState>? _stateSub;

  CallPhase get phase => _phase;
  DirectCallEnd? get ended => _ended;
  bool get muted => _muted;
  bool get speaker => _speaker;
  double get micLevel => _micLevel;
  double get voiceLevel => _voiceLevel;

  /// 连接断了，正在退避重连。
  bool get reconnecting => _reconnecting;

  /// 模型这次回家说了什么（当前这一轮，人开口时清空）。
  String get caption => _caption;

  /// 人刚说的那一句（服务端识别结果）；没识别出来时为空。
  String get userCaption => _userCaption;

  /// 最近一次出错（连不上、连接中断）；通话结束前都可以展示。
  String? get error => _error;

  /// 接通的那一刻，通话页用它走计时。
  DateTime? get since => _since;

  Future<void> start(DirectRealtimeConfig settings) async {
    _settings = settings;
    if (!settings.configured) {
      _end(DirectCallEnd.notConfigured);
      return;
    }
    _audioSub = audio.events.listen(_onAudio);
    // 上行音频用通话自己那路采集（带回声消除），iOS 与 Android 都在 callStart 里
    // 打开；原来是 dsh/voice 的 streamingPcm，iOS 没实现会抛 MissingPluginException。
    _framesSub = audio.pcm.listen((frame) {
      _sentFrames++;
      _transport?.sendAudio(frame);
    });
    // Android 的上行仍走 dsh/voice 的 streamingPcm（通话那路不发帧）。
    if (Platform.isAndroid) {
      _micSub = _mic.frames.listen((frame) => _transport?.sendAudio(frame));
    }
    try {
      // 上一通异常退出可能留下通话租约，先收干净再开新的。
      await _quietly(audio.stopCall);
      await audio.stop();
      // 先进入通话态：原生只允许在通话里开播放流（call 模式的 open 会校验
      // callActive），所以麦克风先就位，再开播放，最后连线。
      var called = await audio.startCall(bargeIn: true, pcmSession: _pcmSession);
      if (called == CallStart.permission && await _requestMicrophone()) {
        called = await audio.startCall(bargeIn: true, pcmSession: _pcmSession);
      }
      // 上一通残留或系统刚释放麦克风时，第一次可能拿不到；复位后重试一次。
      if (called != CallStart.ok && called != CallStart.permission) {
        await _quietly(audio.stopCall);
        await Future<void>.delayed(const Duration(milliseconds: 400));
        called = await audio.startCall(bargeIn: true, pcmSession: _pcmSession);
      }
      if (_disposed || _phase == CallPhase.ended) {
        if (called == CallStart.ok) await audio.stopCall();
        return;
      }
      if (called != CallStart.ok) {
        await _end(called == CallStart.permission ? DirectCallEnd.permission : DirectCallEnd.microphone);
        return;
      }
      // 播放流建在连接之前：有的会话一连上就打招呼，早到的音频也能排队播出来。
      if (!await audio.open(_streamId, rate: 24000, call: true, levels: true)) {
        throw StateError('audio channel busy');
      }
      // 通话默认外放：playAndRecord 不走这一步会一直从听筒出很小的声音。
      _speaker = await audio.speaker(_speaker);
      await _connect(settings);
      if (_ending || _disposed) {
        await _closeTransport();
        return;
      }
      if (Platform.isAndroid) await _mic.start(StreamingPcmSource.call);
      if (_disposed || _phase == CallPhase.ended) return;
      _since = DateTime.now();
      _set(CallPhase.listening);
    } on Object catch (e) {
      _error = _friendly(e);
      await _end(DirectCallEnd.failed);
    }
  }

  /// 建立一个实时会话，并把它的音频、文字与状态接进来。
  Future<void> _connect(DirectRealtimeConfig settings) async {
    final transport = _transportFactory();
    _transport = transport;
    _inAudioSub = transport.incomingAudio.listen(_onAudioDelta);
    _textSub = transport.incomingText.listen(_onText);
    _userSub = transport.incomingUserText.listen(_onUserText);
    _doneSub = transport.incomingTurnDone.listen(_onTurnDone);
    _fullTextSub = transport.incomingFullText.listen(_onFullText);
    _stateSub = transport.state.listen(_onTransportState, onError: (Object error, StackTrace _) => _onTransportError(error));
    await transport.connect(
      endpoint: settings.endpoint,
      appId: settings.appId,
      token: settings.token,
      model: settings.model,
    );
  }

  void _onTransportState(RealtimeState state) {
    if (state == RealtimeState.error || state == RealtimeState.closed) _dropConnection();
  }

  void _onTransportError(Object error) {
    _closeReason = '$error';
    _dropConnection();
  }

  /// 通话中的连接断了：不挂断，退避重连。
  void _dropConnection() {
    if (_phase == CallPhase.ended || _ending || _disposed) return;
    // 还没接通就失败：交给 start() 的 catch 结束，不在后台反复重连。
    if (_since == null) {
      _lastCloseReason = _transport?.closeReason;
      return;
    }
    if (_reconnecting) return;
    _closeReason = _transport?.closeReason;
    _reconnecting = true;
    _error = null;
    _phase = CallPhase.starting;
    notifyListeners();
    unawaited(_reconnect());
  }

  String? _lastCloseReason;

  Future<void> _reconnect() async {
    for (var round = 1; round <= _reconnectRounds; round++) {
      await Future<void>.delayed(reconnectDelay * (round > 5 ? 5 : round));
      if (_ending || _disposed || _phase == CallPhase.ended) return;
      await _closeTransport();
      try {
        await _connect(_settings!);
        if (_ending || _disposed || _phase == CallPhase.ended) {
          await _closeTransport();
          return;
        }
        _reconnecting = false;
        _error = null;
        _caption = '';
        _answered = false;
        _set(CallPhase.listening);
        return;
      } on Object catch (e) {
        _closeReason = '$e';
      }
    }
    _reconnecting = false;
    final reason = _closeReason ?? _lastCloseReason;
    _error = reason == null || reason.trim().isEmpty ? '实时语音连接已断开' : '实时语音连接已断开（${_friendly(reason)}）';
    await _end(DirectCallEnd.failed);
  }

  /// 网络类异常（DNS、断网、超时）换成人话；服务端给的原因原样保留。
  static String _friendly(Object? error) {
    final text = '$error';
    final lower = text.toLowerCase();
    if (lower.contains('upstream usage unavailable')) return '上游语音服务暂时不可用';
    if (lower.contains('audio channel busy')) return '音频通道打不开，可能被其他通话占用，稍后再试';
    if (lower.contains('socketexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('network is unreachable') ||
        lower.contains('connection refused') ||
        lower.contains('connection reset') ||
        lower.contains('timed out') ||
        lower.contains('timeout')) {
      // 附上原始原因：握手被拒、域名不可达、超时，处理方式完全不同。
      final raw = text.length > 140 ? '${text.substring(0, 140)}…' : text;
      return '网络不可用，请检查连接（$raw）';
    }
    return text;
  }

  /// Android: 麦克风被拒时补一次系统授权。
  Future<bool> _requestMicrophone() async {
    try {
      return await const MethodChannel('dsh/voice').invokeMethod<String>('requestPermission') == 'granted';
    } on Object {
      return false;
    }
  }

  void _onAudio(SpeechAudioEvent event) {
    if (_phase == CallPhase.ended) return;
    switch (event) {
      case SpeechStart(:final over):
        // 人开口：上一轮的字幕让位。
        _caption = '';
        _answered = false;
        _idle?.cancel();
        _set(CallPhase.hearing);
        if (over) {
          // 原生已经把它压低；服务端会自己判断是否打断回答。
          _duck?.cancel();
          _duck = Timer(const Duration(milliseconds: 1600), () => audio.duck(_streamId, false));
        }
      case MicLevel(:final value):
        _micLevel = value;
      case PlayLevel(:final value):
        _voiceLevel = value;
      case Utterance():
        // 人这边一句话说完：服务端要听到足够长的静音才判停并回答，
        // 采集里的环境音不够干净时补 600 ms 静音帧（服务端判停约需 0.8 秒），别让回答一直等。
        _flushSilence(frames: 30);
        if (!_answered && (_phase == CallPhase.hearing || _phase == CallPhase.listening)) {
          _set(CallPhase.thinking);
          _idle?.cancel();
          _idle = Timer(const Duration(seconds: 3), () {
            if (_phase == CallPhase.thinking) _set(CallPhase.listening);
          });
        }
      case CallActionEvent(:final action, :final muted):
        // 系统通话通知上的按钮，和页面按钮同一套语义。
        switch (action) {
          case 'hangUp':
            unawaited(hangUp());
          case 'mute' when muted != null:
            setMuted(muted);
        }
      case CallBackgroundEvent():
        // 上游给系统通话通知用的后台保活信号；直连通话自己维持会话，忽略。
        break;
      case CallError(:final reason):
        _error = reason.isEmpty ? '音频会话被中断' : '音频会话被中断（$reason）';
        unawaited(_end(DirectCallEnd.failed));
      case PlayEvent():
        break;
    }
  }

  /// 写一块下行 PCM；播放流被上一轮 end 收掉时重开再写。
  Future<void> _writeAudio(Uint8List bytes) async {
    if (await audio.write(_streamId, bytes) < 0) {
      if (await audio.open(_streamId, rate: 24000, call: true, levels: true)) {
        await audio.write(_streamId, bytes);
      }
    }
  }

  /// 一轮回答的整句文本（有的会话只发 done，不发 delta）。
  void _onFullText(String text) {
    if (_phase == CallPhase.ended || _reconnecting || text.isEmpty) return;
    // 已经有逐段字幕时不再用整句覆盖，避免字幕跳变。
    if (_caption.isEmpty) _caption = text;
    _answered = true;
    if (_phase != CallPhase.speaking) _set(CallPhase.speaking);
    _idle?.cancel();
    notifyListeners();
  }

  /// 服务端一轮回答结束：回「在听」，不等本地计时器。
  void _onTurnDone(void _) {
    if (_phase == CallPhase.ended || _reconnecting) return;
    // 收掉这一轮的播放流：把缓冲播完再停，下一轮重开。
    _writes = _writes.then((_) => audio.end(_streamId));
    _idle?.cancel();
    if (_phase == CallPhase.speaking || _phase == CallPhase.thinking) _set(CallPhase.listening);
  }

  /// 按 20 ms 节奏补一段静音（16 kHz 单声道 s16le，640 字节一帧）。
  void _flushSilence({int frames = 30}) {
    final transport = _transport;
    if (transport == null) return;
    _silence?.cancel();
    _silenceLeft = frames;
    final silence = Uint8List(640);
    _silence = Timer.periodic(const Duration(milliseconds: 20), (timer) {
      if (_silenceLeft-- <= 0 || _phase == CallPhase.ended || _transport != transport) {
        timer.cancel();
        return;
      }
      transport.sendAudio(silence);
    });
  }

  void _onAudioDelta(Uint8List bytes) {
    if (_phase == CallPhase.ended || bytes.isEmpty || _reconnecting) return;
    _gotAudio++;
    // 写入按到达顺序排队：跨 await 交错会让 PCM 顺序错乱，听感上就是杂音。
    _writes = _writes.then((_) => _writeAudio(bytes));
    _answered = true;
    _set(CallPhase.speaking);
    _idle?.cancel();
    _idle = Timer(const Duration(milliseconds: 3000), _heardNothing);
  }

  /// 人这一句的识别结果：协议里是整句快照，直接替换，不做累加。
  void _onUserText(String text) {
    if (_phase == CallPhase.ended || _reconnecting) return;
    if (text.isEmpty) {
      _userCaption = '';
      notifyListeners();
      return;
    }
    _gotUserTexts++;
    // 新的一句开始：上一轮回答的字幕让位，避免新旧两段拼在一起。
    _caption = '';
    _answered = false;
    _userCaption = text;
    // 服务端已经把话收进去了：这时至少该从「在听」切到「听你说」，
    // 用户看着界面才知道麦克风确实在采。
    if (_phase == CallPhase.listening) _set(CallPhase.hearing);
    notifyListeners();
  }

  void _onText(String text) {
    if (_phase == CallPhase.ended || text.isEmpty || _reconnecting) return;
    _gotTexts++;
    _caption += text;
    _answered = true;
    if (_phase != CallPhase.speaking) _set(CallPhase.speaking);
    _idle?.cancel();
    _idle = Timer(const Duration(milliseconds: 3000), _heardNothing);
    notifyListeners();
  }

  void _heardNothing() {
    if (_phase == CallPhase.speaking) _set(CallPhase.listening);
  }

  /// 静音 = 只是听不到回答：关掉播放音量，麦克风照采、对话照走。
  /// （麦克风静音会让服务端按静默判停去回答，反而更乱。）
  void setMuted(bool on) {
    if (_muted == on || _phase == CallPhase.ended) return;
    _muted = on;
    unawaited(audio.outputMute(on));
    notifyListeners();
  }

  Future<void> setSpeaker(bool on) async {
    if (_phase == CallPhase.ended) return;
    _speaker = await audio.speaker(on);
    notifyListeners();
  }

  Future<void> hangUp() => _end(DirectCallEnd.hungUp);

  void _set(CallPhase phase) {
    if (_phase == phase || _phase == CallPhase.ended) return;
    _phase = phase;
    notifyListeners();
  }

  Future<void> _end(DirectCallEnd reason) async {
    if (_ending) return;
    _ending = true;
    unawaited(_recordDiagnostics(reason));
    _reconnecting = false;
    _ended = reason;
    if (_phase != CallPhase.ended) {
      _phase = CallPhase.ended;
      notifyListeners();
    }
    await _teardown();
  }

  /// 挂断时把这一通的收发计数落到 prefs（direct.realtime.lastCall），
  /// 连不上、听不到时不用抓 Xcode 日志也能判断是上行没发还是下行没回。
  Future<void> _recordDiagnostics(DirectCallEnd reason) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'direct.realtime.lastCall',
        'end=${reason.name} sent=$_sentFrames gotText=$_gotTexts gotUser=$_gotUserTexts gotAudio=$_gotAudio '
            'endpoint=${_settings?.endpoint ?? ''} model=${_settings?.model ?? ''} '
            'appId=${(_settings?.appId ?? '').isEmpty ? 'empty' : 'set'} '
            'token=${(_settings?.token ?? '').isEmpty ? 'empty' : 'set'} error=${_error ?? _closeReason ?? ''} '
            'trace=${_transport?.eventTrace ?? ''}',
      );
    } on Object {
      // 诊断不该影响通话收尾。
    }
  }

  Future<void> _closeTransport() async {
    await _inAudioSub?.cancel();
    await _textSub?.cancel();
    await _userSub?.cancel();
    await _doneSub?.cancel();
    await _fullTextSub?.cancel();
    _userSub = null;
    _doneSub = null;
    _fullTextSub = null;
    await _stateSub?.cancel();
    _inAudioSub = null;
    _textSub = null;
    _stateSub = null;
    final transport = _transport;
    _transport = null;
    await transport?.close();
  }

  Future<void> _teardown() async {
    _idle?.cancel();
    _duck?.cancel();
    _silence?.cancel();
    // 每一步都独立兜住：任何一步抛异常/卡住，都不能挡住 stopCall ——
    // 通话租约没归还，播放（试听、朗读）和下一通都会判「被占用」。
    await _quietly(_mic.stop);
    await _quietly(() async {
      await _audioSub?.cancel();
      await _framesSub?.cancel();
      await _micSub?.cancel();
    });
    _audioSub = null;
    _framesSub = null;
    _userSub = null;
    await _quietly(_closeTransport);
    await _quietly(_mic.dispose);
    await _quietly(audio.stopCall);
    await _quietly(audio.stop);
  }

  /// 收尾动作单独限时执行，失败只记不给上层抛。
  Future<void> _quietly(Future<void> Function() action) async {
    try {
      await action().timeout(const Duration(milliseconds: 1500));
    } on Object catch (e) {
      _closeReason ??= '$e';
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _idle?.cancel();
    _duck?.cancel();
    _silence?.cancel();
    if (!_ending) {
      _ending = true;
      _ended = DirectCallEnd.hungUp;
      _phase = CallPhase.ended;
      unawaited(_teardown());
    }
    super.dispose();
  }
}
