// Cancels an order whose online payment must be refunded (buyer, the seller of all its items, or admin).
// Unpaid / COD orders are cancelled directly by the app through the cancel_order database function.
// Order of steps: cancel in the database first (it locks the order and re-checks permission and status), then
// refund. If the refund fails the order stays "cancelled, payment paid", and calling this again retries the refund.
import { admin, caller, cashfreeConfigured, cors, fail, json, refundCancelledOrder, rpc } from '../_shared/util.ts';

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  try {
    const db = admin();
    const user = await caller(req, db);
    if (!user) return fail('Please sign in', 401);
    const { orderId } = await req.json();

    const { data: o } = await db.from('orders').select('*').eq('id', orderId).maybeSingle();
    if (!o) return fail('Order not found', 404);
    const [{ data: me }, { data: lines }] = await Promise.all([
      db.from('profiles').select('role, is_active').eq('id', user.id).single(),
      db.from('order_items').select('seller_id').eq('order_id', o.id),
    ]);
    // A seller may cancel only an order whose items are all theirs
    const soleSeller = !!lines?.length && lines.every((l) => l.seller_id === user.id);
    if (!me?.is_active || !(o.buyer_id === user.id || soleSeller || me.role === 'admin')) return fail('Not your order', 403);

    const paidOnline = o.payment_method === 'online' && o.payment_status === 'paid';
    const refundPending = paidOnline && o.order_status === 'cancelled';
    if (paidOnline && !cashfreeConfigured()) return fail('Refunds are not configured', 503);

    let result = null;
    if (!refundPending) {
      // Re-checks permission and status with the order locked; a paid order stays "paid" until refunded below
      result = await rpc(db, 'cancel_order_tx', { p_order_id: o.id, p_actor: user.id, p_refund_id: null });
    }
    if (paidOnline) {
      result = await refundCancelledOrder(db, o.id, Number(o.total), 'Order cancelled on Ecora');
    }
    return json(result);
  } catch (e) {
    return fail((e as Error).message, 500);
  }
});
