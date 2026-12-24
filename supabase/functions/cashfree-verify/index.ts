// Called by the app after the Cashfree checkout closes: asks Cashfree whether the order is paid.
import { admin, caller, cashfreeConfigured, cors, fail, json, syncPayment } from '../_shared/util.ts';

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  try {
    if (!cashfreeConfigured()) return fail('Online payment is not configured', 503);
    const db = admin();
    const user = await caller(req, db);
    if (!user) return fail('Please sign in', 401);
    const { orderId } = await req.json();
    const { data: o } = await db.from('orders').select('id, buyer_id, payment_status, order_status').eq('id', orderId).maybeSingle();
    if (!o || o.buyer_id !== user.id) return fail('Order not found', 404);
    if (o.payment_status === 'refunded') return json({ paid: false, refunded: true });
    // A paid but cancelled order still owes a refund: syncPayment issues it
    if (o.payment_status === 'paid' && o.order_status !== 'cancelled') return json({ paid: true });
    return json(await syncPayment(db, o.id));
  } catch (e) {
    return fail((e as Error).message, 500);
  }
});
