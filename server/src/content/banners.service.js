// Home banners: staff upload a picture + text, the customer app's home carousel shows the live ones.
//   home_banners/{bnr_…}    = { bannerId, title, subtitle, badgeText, ctaLabel, ctaRoute, active, order, startsAt, endsAt,
//                               imageVersion, imageMime, imageBytes, createdBy, updatedBy, createdAt, updatedAt }
//   banner_images/{bnr_…}   = { data: Bytes, mime, bytes, version, updatedAt }   (kept apart so lists stay light)
// The picture lives in Firestore (≤ 700 KB, under the 1 MiB document limit) and is served by the API from a versioned,
// cacheable URL: no extra storage bucket to configure, same behaviour on the emulator and in production.
const { z } = require('zod');
const { db, Timestamp } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { newId, ID } = require('../loans/common');

const MAX_IMAGE_BYTES = 700 * 1024;
const MAX_BANNERS = 20;
const MAGIC = [
  ['image/jpeg', (b) => b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff],
  ['image/png', (b) => b.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))],
  ['image/webp', (b) => b.subarray(0, 4).toString('latin1') === 'RIFF' && b.subarray(8, 12).toString('latin1') === 'WEBP'],
];
const sniff = (buf) => MAGIC.find(([, is]) => is(buf))?.[0] ?? null;

const col = () => db().collection('home_banners');
const images = () => db().collection('banner_images');
const idOf = (id) => { if (typeof id !== 'string' || !ID('bnr').test(id)) throw new AppError(404, 'NOT_FOUND'); return id; };
const iso = (t) => (t?.toDate ? t.toDate().toISOString() : t ?? null);

// In-app destinations a banner button may open (the customer app maps them to its routes). No free URLs: a banner can't
// send customers to an outside site.
const CTA_ROUTES = ['products', 'loans', 'repayments', 'rewards', 'help', 'profile'];
const optText = (max) => z.string().trim().max(max).optional().default('');
const body = z.object({
  title: z.string().trim().min(1).max(60),
  subtitle: optText(140),
  badgeText: optText(24), // small pill on the banner, e.g. NEW / LIMITED OFFER
  ctaLabel: optText(24),
  ctaRoute: z.enum(CTA_ROUTES).nullable().optional().default(null),
  active: z.boolean().default(false),
  order: z.number().int().min(0).max(1000).default(100),
  startsAt: z.iso.datetime().nullable().optional().default(null),
  endsAt: z.iso.datetime().nullable().optional().default(null),
}).strict()
  .refine((b) => !b.ctaLabel === !b.ctaRoute, { message: 'a button needs both a label and a destination', path: ['ctaRoute'] })
  .refine((b) => !b.startsAt || !b.endsAt || b.startsAt < b.endsAt, { message: 'the end must be after the start', path: ['endsAt'] });

const imageUrl = (b) => (b.imageVersion ? `/api/banners/${b.bannerId}/image?v=${b.imageVersion}` : null);
const view = (b) => ({
  bannerId: b.bannerId, title: b.title, subtitle: b.subtitle, badgeText: b.badgeText ?? '', ctaLabel: b.ctaLabel, ctaRoute: b.ctaRoute,
  active: b.active, order: b.order, startsAt: iso(b.startsAt), endsAt: iso(b.endsAt),
  imageUrl: imageUrl(b), imageMime: b.imageMime ?? null, imageBytes: b.imageBytes ?? null, updatedAt: iso(b.updatedAt),
});
const toTs = (s) => (s ? Timestamp.fromDate(new Date(s)) : null);

async function adminList() {
  const snap = await col().orderBy('order').limit(MAX_BANNERS * 2).get();
  return { banners: snap.docs.map((d) => view(d.data())) };
}

async function create(adminId, raw) {
  const b = body.parse(raw);
  const bannerId = newId('bnr');
  await db().runTransaction(async (tx) => {
    const count = (await tx.get(col().select())).size;
    if (count >= MAX_BANNERS) throw new AppError(409, 'TOO_MANY_BANNERS', undefined, { max: MAX_BANNERS });
    const now = new Date();
    // A new banner has no picture yet, so it can't be live until one is uploaded.
    tx.create(col().doc(bannerId), {
      bannerId, ...b, active: false, startsAt: toTs(b.startsAt), endsAt: toTs(b.endsAt),
      imageVersion: 0, createdBy: adminId, updatedBy: adminId, createdAt: now, updatedAt: now,
    });
    audit(tx, { type: 'banner_created', uid: adminId, meta: { bannerId } });
  });
  return view((await col().doc(bannerId).get()).data());
}

async function update(adminId, id, raw) {
  const bannerId = idOf(id);
  const b = body.parse(raw);
  await db().runTransaction(async (tx) => {
    const ref = col().doc(bannerId);
    const cur = await tx.get(ref);
    if (!cur.exists) throw new AppError(404, 'NOT_FOUND');
    if (b.active && !cur.data().imageVersion) throw new AppError(409, 'BANNER_IMAGE_REQUIRED');
    tx.update(ref, { ...b, startsAt: toTs(b.startsAt), endsAt: toTs(b.endsAt), updatedBy: adminId, updatedAt: new Date() });
    audit(tx, { type: 'banner_updated', uid: adminId, meta: { bannerId, active: b.active } });
  });
  return view((await col().doc(bannerId).get()).data());
}

async function remove(adminId, id) {
  const bannerId = idOf(id);
  await db().runTransaction(async (tx) => {
    const ref = col().doc(bannerId);
    if (!(await tx.get(ref)).exists) throw new AppError(404, 'NOT_FOUND');
    tx.delete(ref);
    tx.delete(images().doc(bannerId));
    audit(tx, { type: 'banner_deleted', uid: adminId, meta: { bannerId } });
  });
  return { deleted: true };
}

// The bytes are checked, not trusted: the declared type must match what the file really is.
async function setImage(adminId, id, buf) {
  const bannerId = idOf(id);
  if (!Buffer.isBuffer(buf) || !buf.length) throw new AppError(400, 'FILE_NOT_UPLOADED');
  if (buf.length > MAX_IMAGE_BYTES) throw new AppError(413, 'FILE_TOO_LARGE', undefined, { maxBytes: MAX_IMAGE_BYTES });
  const mime = sniff(buf);
  if (!mime) throw new AppError(415, 'UNSUPPORTED_FILE_TYPE');
  await db().runTransaction(async (tx) => {
    const ref = col().doc(bannerId);
    const cur = await tx.get(ref);
    if (!cur.exists) throw new AppError(404, 'NOT_FOUND');
    const version = (cur.data().imageVersion ?? 0) + 1;
    const now = new Date();
    tx.set(images().doc(bannerId), { data: buf, mime, bytes: buf.length, version, updatedAt: now });
    tx.update(ref, { imageVersion: version, imageMime: mime, imageBytes: buf.length, updatedBy: adminId, updatedAt: now });
    audit(tx, { type: 'banner_image_set', uid: adminId, meta: { bannerId, bytes: buf.length, mime } });
  });
  return view((await col().doc(bannerId).get()).data());
}

// Customer carousel: live banners with a picture, inside their date window, in order.
async function liveList(now = new Date()) {
  const snap = await col().where('active', '==', true).limit(MAX_BANNERS).get();
  const banners = snap.docs.map((d) => d.data())
    .filter((b) => b.imageVersion && (!b.startsAt || b.startsAt.toDate() <= now) && (!b.endsAt || b.endsAt.toDate() > now))
    .sort((a, b) => a.order - b.order)
    .map((b) => ({ bannerId: b.bannerId, title: b.title, subtitle: b.subtitle, badgeText: b.badgeText ?? '', ctaLabel: b.ctaLabel, ctaRoute: b.ctaRoute, imageUrl: imageUrl(b) }));
  return { banners };
}

async function image(id) {
  const snap = await images().doc(idOf(id)).get();
  if (!snap.exists) throw new AppError(404, 'NOT_FOUND');
  const d = snap.data();
  return { mime: d.mime, data: Buffer.from(d.data) };
}

module.exports = { adminList, create, update, remove, setImage, liveList, image, MAX_IMAGE_BYTES, CTA_ROUTES };
