import { Router } from 'express';
import { authenticate } from '../../common/middleware/authenticate';
import { requireRole } from '../../common/middleware/authorize';
import { validate } from '../../common/middleware/validate';
import type { FindCaregiversController } from './findCaregivers.controller';
import {
  availabilitySchema,
  bookingIdSchema,
  cancelSchema,
  createBookingSchema,
  lastAddressSchema,
  listBookingsSchema,
  professionalIdSchema,
  rescheduleSchema,
  reviewSchema,
  reviewsQuerySchema,
  searchSchema,
  servicesSchema,
  slotsQuerySchema,
  updateBookingSchema,
  updateMyProfileSchema,
  verificationSchema,
} from './findCaregivers.validators';

const family = requireRole('ELDER', 'CAREGIVER');
const browse = requireRole('ELDER', 'CAREGIVER', 'PROFESSIONAL', 'ADMIN');

/**
 * /api/professionals — Find Caregivers listings.
 * Families search, view, save; a professional manages their own listing (/me); admins verify.
 * Literal paths (/me, /verification-queue) are declared before /:id.
 */
export function professionalsRoutes(controller: FindCaregiversController, accessSecret: string): Router {
  const router = Router();
  router.use(authenticate(accessSecret));

  router.get('/', family, validate(searchSchema), controller.search);
  router.get('/me', requireRole('PROFESSIONAL'), controller.me);
  router.patch('/me', requireRole('PROFESSIONAL'), validate(updateMyProfileSchema), controller.updateMe);
  router.put('/me/services', requireRole('PROFESSIONAL'), validate(servicesSchema), controller.setServices);
  router.put('/me/availability', requireRole('PROFESSIONAL'), validate(availabilitySchema), controller.setAvailability);
  router.get('/verification-queue', requireRole('ADMIN'), controller.verificationQueue);

  router.get('/:id', browse, validate(professionalIdSchema), controller.detail);
  router.get('/:id/reviews', browse, validate(reviewsQuerySchema), controller.reviews);
  router.get('/:id/slots', browse, validate(slotsQuerySchema), controller.slots);
  router.get('/:id/photo', browse, validate(professionalIdSchema), controller.photo);
  router.put('/:id/favorite', family, validate(professionalIdSchema), controller.addFavorite);
  router.delete('/:id/favorite', family, validate(professionalIdSchema), controller.removeFavorite);
  router.patch('/:id/verification', requireRole('ADMIN'), validate(verificationSchema), controller.setVerification);
  return router;
}

/**
 * /api/care-bookings — booking a professional's slot and everything after it.
 * Families create, change, reschedule, cancel and review; the professional cancels, completes and
 * confirms payment. The service re-checks which side of the booking the caller is on.
 */
export function careBookingsRoutes(controller: FindCaregiversController, accessSecret: string): Router {
  const router = Router();
  router.use(authenticate(accessSecret));
  const party = requireRole('ELDER', 'CAREGIVER', 'PROFESSIONAL');

  router.post('/', family, validate(createBookingSchema), controller.createBooking);
  router.get('/', party, validate(listBookingsSchema), controller.listBookings);
  router.get('/last-address', family, validate(lastAddressSchema), controller.lastAddress);
  router.get('/:id', party, validate(bookingIdSchema), controller.getBooking);
  router.patch('/:id', family, validate(updateBookingSchema), controller.updateBooking);
  router.post('/:id/reschedule', family, validate(rescheduleSchema), controller.reschedule);
  router.post('/:id/cancel', party, validate(cancelSchema), controller.cancel);
  router.post('/:id/complete', requireRole('PROFESSIONAL'), validate(bookingIdSchema), controller.complete);
  router.post('/:id/paid', requireRole('PROFESSIONAL'), validate(bookingIdSchema), controller.markPaid);
  router.post('/:id/review', family, validate(reviewSchema), controller.review);
  return router;
}
