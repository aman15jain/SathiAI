import { createHmac } from 'node:crypto';

export interface IceServer {
  urls: string[];
  username?: string;
  credential?: string;
}

export interface IceConfig {
  /** Comma-separated stun: URLs. Empty is fine on one machine or one Wi-Fi network. */
  stunUrls: string;
  /** Comma-separated turn:/turns: URLs (e.g. a self-hosted coturn). Needed across most networks. */
  turnUrls: string;
  turnUsername: string;
  turnCredential: string;
  /** coturn `static-auth-secret`: when set, short-lived credentials are generated per user. */
  turnSecret: string;
  /**
   * Testing switch: tell the apps to use only TURN relay candidates, so a call between two
   * devices on the same network still proves the TURN server works (WEBRTC_FORCE_RELAY).
   */
  forceRelay?: boolean;
}

/** The RTCPeerConnection `iceTransportPolicy` the apps should use. */
export function iceTransportPolicy(config: IceConfig): 'all' | 'relay' {
  return config.forceRelay && split(config.turnUrls).length > 0 ? 'relay' : 'all';
}

const split = (s: string) =>
  s
    .split(',')
    .map((u) => u.trim())
    .filter(Boolean);

/**
 * ICE servers for the app's RTCPeerConnection. With a TURN secret, credentials follow coturn's
 * REST API scheme (username = "<expiry>:<userId>", password = base64(HMAC-SHA1(secret, username)))
 * and expire after `ttlSeconds`, so no long-lived TURN password is handed to clients.
 */
export function iceServersFor(userId: string, config: IceConfig, now = Date.now(), ttlSeconds = 6 * 3600): IceServer[] {
  const servers: IceServer[] = [];
  const stun = split(config.stunUrls);
  if (stun.length) servers.push({ urls: stun });
  const turn = split(config.turnUrls);
  if (turn.length) {
    if (config.turnSecret) {
      const username = `${Math.floor(now / 1000) + ttlSeconds}:${userId}`;
      const credential = createHmac('sha1', config.turnSecret).update(username).digest('base64');
      servers.push({ urls: turn, username, credential });
    } else if (config.turnUsername && config.turnCredential) {
      servers.push({ urls: turn, username: config.turnUsername, credential: config.turnCredential });
    }
  }
  return servers;
}
