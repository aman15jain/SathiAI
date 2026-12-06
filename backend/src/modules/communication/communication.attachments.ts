import { createHmac, timingSafeEqual } from 'node:crypto';
import { AppError } from '../../common/errors/AppError';

/**
 * Chat attachments: what may be uploaded, how it is checked, and how it is downloaded.
 *
 * - The type is detected from the file's own bytes (its signature), never from the client's
 *   Content-Type or file name, and must be on the allow-list for the kind of message.
 * - Bytes live in Postgres (message_attachments) — this project has no object storage — and are
 *   only served through a short-lived HMAC-signed URL bound to one viewer and one attachment.
 *   The download handler re-checks that the viewer is a participant with a still-ACCEPTED
 *   family link, so revoking a link stops access to its files too.
 */

export const ATTACHMENT_KINDS = ['IMAGE', 'VIDEO', 'VOICE', 'FILE'] as const;
export type AttachmentKind = (typeof ATTACHMENT_KINDS)[number];

const MB = 1024 * 1024;
export const ATTACHMENT_MAX_BYTES: Record<AttachmentKind, number> = {
  IMAGE: 10 * MB,
  VIDEO: 25 * MB,
  VOICE: 5 * MB,
  FILE: 10 * MB,
};
/** The largest body the upload route reads at all. */
export const MAX_UPLOAD_BYTES = Math.max(...Object.values(ATTACHMENT_MAX_BYTES));
/** Voice notes longer than this are refused (they are meant to be short). */
export const MAX_VOICE_MS = 5 * 60 * 1000;
export const MAX_VIDEO_MS = 10 * 60 * 1000;

const IMAGE_TYPES = ['image/jpeg', 'image/png', 'image/gif', 'image/webp'];
const ALLOWED: Record<AttachmentKind, string[]> = {
  IMAGE: IMAGE_TYPES,
  VIDEO: ['video/mp4', 'video/quicktime', 'video/webm', 'video/3gpp'],
  VOICE: ['audio/mp4', 'audio/webm', 'audio/ogg', 'audio/wav', 'audio/mpeg', 'audio/aac'],
  FILE: [
    'application/pdf',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'text/plain; charset=utf-8',
    ...IMAGE_TYPES,
  ],
};

const OFFICE = {
  docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  pptx: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
} as const;
const officeType = (ext: string): string | null => (Object.prototype.hasOwnProperty.call(OFFICE, ext) ? OFFICE[ext as keyof typeof OFFICE] : null);

const EXTENSION: Record<string, string> = {
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'image/gif': 'gif',
  'image/webp': 'webp',
  'video/mp4': 'mp4',
  'video/quicktime': 'mov',
  'video/webm': 'webm',
  'video/3gpp': '3gp',
  'audio/mp4': 'm4a',
  'audio/webm': 'webm',
  'audio/ogg': 'ogg',
  'audio/wav': 'wav',
  'audio/mpeg': 'mp3',
  'audio/aac': 'aac',
  'application/pdf': 'pdf',
  'text/plain; charset=utf-8': 'txt',
  [OFFICE.docx]: 'docx',
  [OFFICE.xlsx]: 'xlsx',
  [OFFICE.pptx]: 'pptx',
};

const ascii = (d: Buffer, from: number, to: number) => (d.length >= to ? d.toString('latin1', from, to) : '');

function extensionOf(fileName: string): string {
  const i = fileName.lastIndexOf('.');
  return i < 0 ? '' : fileName.slice(i + 1).toLowerCase();
}

/**
 * The content type of `data` by its signature, in the context of the message kind (the same
 * container can be a voice note or a video). Null when it is nothing we accept.
 */
export function detectContentType(kind: AttachmentKind, data: Buffer, fileName: string): string | null {
  if (data.length < 4) return null;
  const b0 = data[0]!;
  const b1 = data[1]!;
  if (b0 === 0xff && b1 === 0xd8 && data[2] === 0xff) return 'image/jpeg';
  if (data.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) return 'image/png';
  if (ascii(data, 0, 6) === 'GIF87a' || ascii(data, 0, 6) === 'GIF89a') return 'image/gif';
  if (ascii(data, 0, 4) === 'RIFF' && ascii(data, 8, 12) === 'WEBP') return 'image/webp';
  if (ascii(data, 0, 4) === 'RIFF' && ascii(data, 8, 12) === 'WAVE') return 'audio/wav';
  if (ascii(data, 4, 8) === 'ftyp') {
    const brand = ascii(data, 8, 12);
    if (kind === 'VOICE' || brand === 'M4A ' || brand === 'M4B ') return 'audio/mp4';
    if (brand === 'qt  ') return 'video/quicktime';
    if (brand.startsWith('3g')) return 'video/3gpp';
    return 'video/mp4';
  }
  if (data.subarray(0, 4).equals(Buffer.from([0x1a, 0x45, 0xdf, 0xa3]))) return kind === 'VOICE' ? 'audio/webm' : 'video/webm';
  if (ascii(data, 0, 4) === 'OggS') return 'audio/ogg';
  if (ascii(data, 0, 3) === 'ID3' || (b0 === 0xff && (b1 & 0xe6) === 0xe2)) return 'audio/mpeg';
  if (b0 === 0xff && (b1 & 0xf6) === 0xf0) return 'audio/aac';
  if (ascii(data, 0, 5) === '%PDF-') return 'application/pdf';
  if (data.subarray(0, 4).equals(Buffer.from([0x50, 0x4b, 0x03, 0x04]))) return officeType(extensionOf(fileName));
  if (extensionOf(fileName) === 'txt' && !data.includes(0) && isUtf8(data)) return 'text/plain; charset=utf-8';
  return null;
}

function isUtf8(data: Buffer): boolean {
  try {
    new TextDecoder('utf-8', { fatal: true }).decode(data);
    return true;
  } catch {
    return false;
  }
}

/** A safe display/download name: no path, no control or quote characters, at most 120 characters. */
export function cleanFileName(raw: string | undefined, mimeType: string, kind: AttachmentKind): string {
  const base = (raw ?? '').split(/[\\/]/).pop() ?? '';
  // eslint-disable-next-line no-control-regex
  let name = base.replace(/[\u0000-\u001f\u007f"<>|*?:]/g, '').trim();
  const ext = EXTENSION[mimeType] ?? 'bin';
  if (!name || name === '.' || name === '..') name = `${kind.toLowerCase()}.${ext}`;
  if (name.length > 120) {
    const e = extensionOf(name);
    name = `${name.slice(0, 120 - e.length - 1)}.${e}`;
  }
  return name;
}

export interface ValidatedUpload {
  mimeType: string;
  fileName: string;
  sizeBytes: number;
  durationMs: number | null;
}

/** Checks an upload for `kind`; throws a friendly 4xx when it isn't acceptable. */
export function validateUpload(kind: AttachmentKind, data: Buffer, fileName: string | undefined, durationMs: number | undefined): ValidatedUpload {
  if (data.length === 0) throw AppError.badRequest('Please choose a file to send.');
  if (data.length > ATTACHMENT_MAX_BYTES[kind]) {
    throw new AppError(413, 'PAYLOAD_TOO_LARGE', `That file is too large. The limit is ${ATTACHMENT_MAX_BYTES[kind] / MB} MB.`);
  }
  const mimeType = detectContentType(kind, data, fileName ?? '');
  if (!mimeType || !ALLOWED[kind].includes(mimeType)) {
    const what = { IMAGE: 'a JPEG, PNG, GIF or WebP photo', VIDEO: 'an MP4, MOV or WebM video', VOICE: 'a voice recording', FILE: 'a PDF, Word, Excel, PowerPoint, text or image file' }[kind];
    throw new AppError(415, 'UNSUPPORTED_MEDIA_TYPE', `This file can't be sent. Please choose ${what}.`);
  }
  let duration: number | null = null;
  if (kind === 'VOICE' || kind === 'VIDEO') {
    if (durationMs !== undefined && (!Number.isFinite(durationMs) || durationMs < 0)) throw AppError.badRequest('Invalid duration');
    const max = kind === 'VOICE' ? MAX_VOICE_MS : MAX_VIDEO_MS;
    if (durationMs !== undefined && durationMs > max) {
      throw AppError.badRequest(kind === 'VOICE' ? 'Voice messages can be up to 5 minutes long.' : 'Videos can be up to 10 minutes long.');
    }
    duration = durationMs === undefined ? null : Math.round(durationMs);
  }
  return { mimeType, fileName: cleanFileName(fileName, mimeType, kind), sizeBytes: data.length, durationMs: duration };
}

/** `Content-Disposition` with a plain ASCII fallback and the exact UTF-8 name (RFC 6266 / 5987). */
export function contentDisposition(type: 'inline' | 'attachment', fileName: string): string {
  const fallback = fileName.replace(/[^\x20-\x7e]/g, '_').replace(/["\\]/g, '_');
  return `${type}; filename="${fallback}"; filename*=UTF-8''${encodeURIComponent(fileName)}`;
}

/** One `bytes=` range of a `size`-byte body, or 'invalid' (→ 416). Null when there is no Range header. */
export function parseRange(header: string | undefined, size: number): { start: number; end: number } | 'invalid' | null {
  if (!header) return null;
  const m = /^bytes=(\d*)-(\d*)$/.exec(header.trim());
  if (!m || (m[1] === '' && m[2] === '')) return 'invalid';
  let start: number;
  let end: number;
  if (m[1] === '') {
    const suffix = Number(m[2]);
    if (suffix === 0) return 'invalid';
    start = Math.max(0, size - suffix);
    end = size - 1;
  } else {
    start = Number(m[1]);
    end = m[2] === '' ? size - 1 : Math.min(Number(m[2]), size - 1);
  }
  if (start > end || start >= size) return 'invalid';
  return { start, end };
}

/**
 * Signs and verifies attachment download URLs. A URL is valid for one attachment and one viewer
 * until `exp`. Expiry is rounded up to the hour so the same URL is reused for a while, which lets
 * the app cache an image instead of downloading it again on every refresh.
 */
export class AttachmentSigner {
  private readonly key: Buffer;

  constructor(
    secret: string,
    private readonly now: () => number = () => Date.now(),
    private readonly ttlMs = 6 * 60 * 60 * 1000,
  ) {
    // A key of its own, derived from the server secret, so these signatures are useless as tokens.
    this.key = createHmac('sha256', secret).update('sathi:message-attachments:v1').digest();
  }

  private mac(attachmentId: string, userId: string, exp: number): string {
    return createHmac('sha256', this.key).update(`${attachmentId}.${userId}.${exp}`).digest('base64url');
  }

  sign(attachmentId: string, userId: string): { url: string; expiresAt: string } {
    const hour = 60 * 60 * 1000;
    const expMs = Math.ceil((this.now() + this.ttlMs) / hour) * hour;
    const exp = Math.floor(expMs / 1000);
    const query = new URLSearchParams({ u: userId, exp: String(exp), sig: this.mac(attachmentId, userId, exp) });
    return { url: `/api/communication/attachments/${attachmentId}/content?${query.toString()}`, expiresAt: new Date(expMs).toISOString() };
  }

  /** True when the signature matches and has not expired. */
  verify(attachmentId: string, userId: string, exp: number, sig: string): boolean {
    if (!Number.isInteger(exp) || exp * 1000 <= this.now()) return false;
    const expected = Buffer.from(this.mac(attachmentId, userId, exp));
    const given = Buffer.from(sig);
    return expected.length === given.length && timingSafeEqual(expected, given);
  }
}
