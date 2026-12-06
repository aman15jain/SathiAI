import express, { Router, type RequestHandler } from 'express';
import { AppError } from '../../common/errors/AppError';
import { authenticate } from '../../common/middleware/authenticate';
import { requireRole } from '../../common/middleware/authorize';
import { validate } from '../../common/middleware/validate';
import type { UsersController } from './users.controller';
import { PROFILE_PHOTO_MAX_BYTES, PROFILE_PHOTO_TYPES } from './users.types';
import { notificationPreferencesSchema, updateProfileSchema } from './users.validators';

/**
 * Reads a photo upload as raw bytes (Content-Type image/jpeg, image/png or image/webp). Only this
 * route accepts a body this large; everything else keeps the app-wide 1 MB JSON limit. An
 * oversized body becomes a friendly 413 instead of a generic 500.
 */
function rawPhotoBody(): RequestHandler {
  const parse = express.raw({ type: [...PROFILE_PHOTO_TYPES], limit: PROFILE_PHOTO_MAX_BYTES });
  return (req, res, next) =>
    parse(req, res, (err?: unknown) => {
      if (!err) return next();
      const type = (err as { type?: string }).type;
      if (type === 'entity.too.large') return next(new AppError(413, 'PAYLOAD_TOO_LARGE', 'That photo is too large. Please choose a smaller one.'));
      return next(AppError.badRequest('The photo could not be read. Please try again.'));
    });
}

export function usersRoutes(controller: UsersController, accessSecret: string): Router {
  const router = Router();
  router.use(authenticate(accessSecret));
  router.get('/me', controller.me);
  router.patch('/me', validate(updateProfileSchema), controller.updateProfile);
  // Own photo only (both roles): there is no route to read or change anyone else's.
  router.get('/me/photo', controller.photo);
  router.put('/me/photo', rawPhotoBody(), controller.uploadPhoto);
  router.delete('/me/photo', controller.deletePhoto);
  router.patch(
    '/me/notification-preferences',
    requireRole('CAREGIVER'),
    validate(notificationPreferencesSchema),
    controller.updateNotificationPreferences,
  );
  return router;
}
