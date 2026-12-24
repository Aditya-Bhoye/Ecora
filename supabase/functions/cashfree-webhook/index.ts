// Cashfree payment webhook: confirms orders even if the app was closed right after paying.
// Signature: base64(HMAC-SHA256(timestamp + rawBody, CASHFREE_SECRET_KEY)).
import { admin, cashfreeConfigured, json, syncPayment } from '../_shared/util.ts';

async function validSignature(raw: string, timestamp: string, signature: string) {
  const key = await crypto.subtle.importKey(
    'raw', new TextEncoder().encode(Deno.env.get('CASHFREE_SECRET_KEY')!), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign'],
  );
  const mac = new Uint8Array(await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(timestamp + raw)));
  const expected = btoa(String.fromCharCode(...mac));
  if (expected.length !== signature.length) return false;
  let diff = 0;
  for (let i = 0; i < expected.length; i++) diff |= expected.charCodeAt(i) ^ signature.charCodeAt(i);
  return diff === 0;
}

Deno.serve(async (req) => {
  if (!cashfreeConfigured()) return json({ ok: false }, 503);
  const raw = await req.text();
  const ok = await validSignature(raw, req.headers.get('x-webhook-timestamp') || '', req.headers.get('x-webhook-signature') || '');
  if (!ok) return json({ message: 'Invalid signature' }, 401);

  const event = JSON.parse(raw);
  const orderId = event?.data?.order?.order_id;
  if (event?.type === 'PAYMENT_SUCCESS_WEBHOOK' && orderId) {
    // Don't trust the payload alone: re-check the order with Cashfree before marking it paid
    try {
      await syncPayment(admin(), orderId);
    } catch (e) {
      // A non-2xx answer makes Cashfree retry the webhook (e.g. a refund of a late payment failed)
      console.error('webhook sync failed', orderId, e);
      return json({ ok: false }, 500);
    }
  }
  return json({ ok: true });
});
