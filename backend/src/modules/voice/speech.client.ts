import { AppError } from '../../common/errors/AppError';
import { env } from '../../config/env';

export type SpeechLanguage = 'en' | 'hi';

export interface SpeechStatus {
  speechToText: boolean;
  textToSpeech: boolean;
}

/** Cloud speech (Sarvam), reached only through the Python AI service, which holds the key. */
export interface SpeechClient {
  status(): Promise<SpeechStatus>;
  transcribe(audio: Buffer, contentType: string, language: SpeechLanguage): Promise<{ transcript: string; language: SpeechLanguage }>;
  speak(text: string, language: SpeechLanguage): Promise<{ audio: Buffer; contentType: string }>;
}

const UNAVAILABLE = 'The voice service is unavailable right now.';

export class HttpSpeechClient implements SpeechClient {
  constructor(
    private readonly baseUrl = env.AI_SERVICE_URL,
    private readonly apiKey = env.AI_SERVICE_API_KEY,
    private readonly timeoutMs = 20_000,
  ) {}

  private async call(path: string, init: RequestInit, timeoutMs = this.timeoutMs): Promise<Response> {
    let res: Response;
    try {
      res = await fetch(new URL(path, this.baseUrl), {
        ...init,
        headers: { ...(init.headers as Record<string, string> | undefined), ...(this.apiKey ? { 'x-internal-api-key': this.apiKey } : {}) },
        signal: AbortSignal.timeout(timeoutMs),
      });
    } catch {
      throw AppError.serviceUnavailable(UNAVAILABLE);
    }
    if (!res.ok) throw AppError.serviceUnavailable(UNAVAILABLE);
    return res;
  }

  async status(): Promise<SpeechStatus> {
    const data = (await (await this.call('/speech/status', {}, 3_000)).json()) as { speech_to_text: boolean; text_to_speech: boolean };
    return { speechToText: data.speech_to_text === true, textToSpeech: data.text_to_speech === true };
  }

  async transcribe(audio: Buffer, contentType: string, language: SpeechLanguage) {
    const res = await this.call(`/speech/transcribe?language=${language}`, { method: 'POST', headers: { 'content-type': contentType }, body: new Uint8Array(audio) });
    const data = (await res.json()) as { transcript: string; language: SpeechLanguage };
    return { transcript: data.transcript, language: data.language };
  }

  async speak(text: string, language: SpeechLanguage) {
    const res = await this.call('/speech/synthesize', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ text, language }) });
    return { audio: Buffer.from(await res.arrayBuffer()), contentType: res.headers.get('content-type') ?? 'audio/mpeg' };
  }
}
