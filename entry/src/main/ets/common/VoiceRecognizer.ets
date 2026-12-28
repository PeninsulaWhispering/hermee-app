import { speechRecognizer } from '@kit.CoreSpeechKit';
import { abilityAccessCtrl, Permissions, common } from '@kit.AbilityKit';
import { audio } from '@kit.AudioKit';

/**
 * 语音输入封装（界面设计.md §1.7 第 2 层）：
 * CoreSpeechKit speechRecognizer（zh-CN、离线 online=1、短语音）。
 * 本 SDK 引擎不内置录音：AudioCapturer 采麦克风 PCM(16k/单声道/S16LE) → writeAudio 按 640 字节(20ms) 喂流。
 * callback 接口贯彻；引擎用完 shutdown()，采音器 stop+release，避免泄漏。
 */
export class VoiceRecognizer {
  private engine: speechRecognizer.SpeechRecognitionEngine | null = null;
  private capturer: audio.AudioCapturer | null = null;
  private listening: boolean = false;
  private sessionId: string = '';
  private seq: number = 0;
  // 引擎不可用/权限拒绝 → 置灰（调用方读此标记）
  disabled: boolean = false;

  /** 按下开始：权限 → createEngine → setListener → startListening → 采音喂流 */
  async start(context: common.Context,
    onPartial: (text: string) => void,
    onFinal: (text: string) => void,
    onError: (message: string, fatal: boolean) => void): Promise<boolean> {
    if (this.listening) {
      return false; // 识别期间再次按下忽略
    }
    // ① 运行时权限（首次按下弹窗）
    const atManager = abilityAccessCtrl.createAtManager();
    try {
      const result = await atManager.requestPermissionsFromUser(context,
        ['ohos.permission.MICROPHONE'] as Array<Permissions>);
      let granted = false;
      for (let i = 0; i < result.authResults.length; i++) {
        if (result.authResults[i] === 0) {
          granted = true;
        }
      }
      if (!granted) {
        this.disabled = true;
        onError('麦克风权限被拒绝，请在系统设置中为鹤觅 Hermee 开启麦克风权限', true);
        return false;
      }
    } catch (e) {
      onError('权限请求失败', false);
      return false;
    }
    // ② createEngine（Promise），离线模式；先带 extraParams，失败再退化到最小参数并记录错误码
    // M27：每次识别新建引擎（旧会话的 onComplete/onResult 回调会串到新监听器，曾导致刚开录就报「语音已到 60 秒上限」）
    if (this.engine !== null) {
      try {
        this.engine.shutdown();
      } catch (e) {
        // 忽略
      }
      this.engine = null;
    }
    if (this.engine === null) {
      const tryCreate = async (params: speechRecognizer.CreateEngineParams): Promise<speechRecognizer.SpeechRecognitionEngine | null> => {
        try {
          const eng = await speechRecognizer.createEngine(params);
          return eng !== undefined && eng !== null ? eng : null;
        } catch (e) {
          const ee = e as BusinessError;
          console.info('[voice] createEngine fail code=' + (ee !== undefined && ee !== null ? ee.code : -1)
            + ' msg=' + (ee !== undefined && ee !== null ? ee.message : String(e)));
          return null;
        }
      };
      let eng = await tryCreate({
        language: 'zh-CN',
        online: 1,
        extraParams: { 'locate': 'CN', 'recognizerMode': 'short' } as Record<string, Object>
      } as speechRecognizer.CreateEngineParams);
      if (eng === null) {
        eng = await tryCreate({ language: 'zh-CN', online: 1 } as speechRecognizer.CreateEngineParams);
      }
      if (eng === null) {
        this.disabled = true;
        onError('语音识别引擎不可用，可用输入法麦克风', true);
        return false;
      }
      this.engine = eng;
    }
    // ③ 监听器
    const engine = this.engine!;
    this.seq++;
    this.sessionId = 'voice-' + this.seq + '-' + Date.now().toString();
    const sid = this.sessionId;
    let finalSent = false;
    const listener: speechRecognizer.RecognitionListener = {
      onStart: (sessionId: string, eventMessage: string) => {
      },
      onEvent: (sessionId: string, eventCode: number, eventMessage: string) => {
      },
      onResult: (sessionId: string, result: speechRecognizer.SpeechRecognitionResult) => {
        // M27：只认本次会话的回调（旧引擎 shutdown 的回调曾串进新一次识别的状态）
        if (sessionId !== sid) {
          return;
        }
        const text = result.result;
        if (result.isLast === true) {
          finalSent = true;
          this.listening = false;
          if (text.length > 0) {
            onFinal(text);
          } else {
            onError('未识别到语音内容', false);
          }
        } else if (text.length > 0) {
          onPartial(text);
        }
      },
      onComplete: (sessionId: string, eventMessage: string) => {
        if (sessionId !== sid) {
          return;
        }
        // 短语音到时（≤60s）自动结束
        this.listening = false;
        if (!finalSent) {
          onError('语音已到 60 秒上限', false);
        }
      },
      onError: (sessionId: string, errorCode: number, errorMessage: string) => {
        if (sessionId !== sid) {
          return;
        }
        this.listening = false;
        onError('识别出错 (' + errorCode + ')', false);
      }
    };
    engine.setListener(listener);
    // ④ startListening（pcm 16k/单声道/16bit）
    const startParams: speechRecognizer.StartParams = {
      sessionId: sid,
      audioInfo: {
        audioType: 'pcm',
        sampleRate: 16000,
        soundChannel: 1,
        sampleBit: 16
      } as speechRecognizer.AudioInfo
    };
    try {
      engine.startListening(startParams);
    } catch (e) {
      onError('启动识别失败', false);
      return false;
    }
    // ⑤ AudioCapturer 采音 → writeAudio
    const opts: audio.AudioCapturerOptions = {
      streamInfo: {
        samplingRate: 16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      } as audio.AudioStreamInfo,
      capturerInfo: {
        source: audio.SourceType.SOURCE_TYPE_MIC,
        capturerFlags: 0
      } as audio.AudioCapturerInfo
    };
    let capturer: audio.AudioCapturer | null = null;
    try {
      capturer = await audio.createAudioCapturer(opts);
    } catch (e) {
      onError('麦克风占用失败，关闭其他录音应用后重试', false);
      return false;
    }
    this.capturer = capturer;
    capturer.on('readData', (data: ArrayBuffer) => {
      if (!this.listening || data.byteLength === 0) {
        return;
      }
      // 拆 640 字节(20ms) 块喂引擎
      const buf = new Uint8Array(data);
      for (let off = 0; off < buf.length; off += 640) {
        const end = Math.min(off + 640, buf.length);
        const chunk = buf.slice(off, end);
        try {
          engine.writeAudio(sid, chunk);
        } catch (e) {
          // 引擎已结束则停止采音
          this.listening = false;
          break;
        }
      }
    });
    try {
      await capturer.start();
    } catch (e) {
      this.releaseCapturer();
      onError('无法启动麦克风采集', false);
      return false;
    }
    this.listening = true;
    return true;
  }

  /** 松手结束：停采音 → finish 触发最终结果回调 */
  stop(): void {
    if (!this.listening) {
      return;
    }
    this.listening = false;
    this.releaseCapturer();
    if (this.engine !== null && this.sessionId.length > 0) {
      try {
        this.engine.finish(this.sessionId);
      } catch (e) {
        // 引擎可能已自行结束
      }
    }
  }

  /** 页面隐藏/销毁时释放全部资源 */
  shutdown(): void {
    if (this.listening) {
      this.listening = false;
      this.releaseCapturer();
    }
    if (this.engine !== null) {
      try {
        if (this.sessionId.length > 0) {
          this.engine.cancel(this.sessionId);
        }
        this.engine.shutdown();
      } catch (e) {
        // 忽略 shutdown 异常
      }
      this.engine = null;
      this.sessionId = '';
    }
  }

  private releaseCapturer(): void {
    if (this.capturer !== null) {
      try {
        this.capturer.off('readData');
        this.capturer.stop();
        this.capturer.release();
      } catch (e) {
        // 忽略释放异常
      }
      this.capturer = null;
    }
  }

  isListening(): boolean {
    return this.listening;
  }
}
