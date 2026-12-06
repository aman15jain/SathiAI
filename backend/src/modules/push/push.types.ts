export interface PushPayload {
  title: string;
  body: string;
  /** Flat string map (FCM requires string values). `type` tells the app what the push is. */
  data: Record<string, string>;
  /** Android channel; call/emergency use the high-importance one so they ring and wake the screen. */
  urgent?: boolean;
}

export interface PushSender {
  /** Sends to every token; resolves with the tokens FCM says are permanently invalid. */
  send(tokens: string[], payload: PushPayload): Promise<string[]>;
}

export interface DeviceTokenRepository {
  /** Insert-or-move: a token always belongs to exactly one user. */
  upsert(userId: string, token: string, platform: string): Promise<void>;
  remove(userId: string, token: string): Promise<void>;
  removeTokens(tokens: string[]): Promise<void>;
  listTokens(userId: string): Promise<string[]>;
}
