import type { RequestHandler } from 'express';
import { AppError } from '../../common/errors/AppError';
import type { UsersService } from './users.service';
import type { UpdateProfileInput } from './users.types';

export class UsersController {
  constructor(private readonly service: UsersService) {}

  me: RequestHandler = async (req, res, next) => {
    try {
      // req.auth is guaranteed by the `authenticate` middleware mounted on this router.
      const profile = await this.service.me(req.auth!.userId);
      res.json({ success: true, ...profile });
    } catch (e) {
      next(e);
    }
  };

  updateProfile: RequestHandler = async (req, res, next) => {
    try {
      const profile = await this.service.updateProfile(req.auth!.userId, req.body as UpdateProfileInput);
      res.json({ success: true, ...profile });
    } catch (e) {
      next(e);
    }
  };

  updateNotificationPreferences: RequestHandler = async (req, res, next) => {
    try {
      const { notifyOnMissedDose } = req.body as { notifyOnMissedDose: boolean };
      const preferences = await this.service.updateNotificationPreferences(req.auth!.userId, req.auth!.role, { notifyOnMissedDose });
      res.json({ success: true, ...preferences });
    } catch (e) {
      next(e);
    }
  };

  photo: RequestHandler = async (req, res, next) => {
    try {
      const photo = await this.service.getPhoto(req.auth!.userId);
      // Private to this account: never stored by a shared cache. The app refetches when the
      // profile's photoUpdatedAt changes, so no client-side caching rules are needed either.
      res.set({ 'Content-Type': photo.mimeType, 'Cache-Control': 'private, no-store', 'Content-Length': String(photo.data.length) });
      res.send(photo.data);
    } catch (e) {
      next(e);
    }
  };

  uploadPhoto: RequestHandler = async (req, res, next) => {
    try {
      // express.raw only fills req.body with a Buffer for an image Content-Type (see users.routes.ts).
      if (!Buffer.isBuffer(req.body)) throw new AppError(415, 'UNSUPPORTED_MEDIA_TYPE', 'Please choose a JPEG, PNG or WebP photo.');
      const profile = await this.service.setPhoto(req.auth!.userId, req.body);
      res.json({ success: true, ...profile });
    } catch (e) {
      next(e);
    }
  };

  deletePhoto: RequestHandler = async (req, res, next) => {
    try {
      const profile = await this.service.deletePhoto(req.auth!.userId);
      res.json({ success: true, ...profile });
    } catch (e) {
      next(e);
    }
  };
}
