// Starts a Cashfree payment for one of the caller's unpaid online orders; returns the payment session for the app SDK.
import { admin, caller, cashfree, cashfreeConfigured, cashfreeEnv, cors, fail, json, syncPayment } from '../_shared/util.ts';

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  try {
    if (!cashfreeConfigured()) return fail('Online payment is not available yet. Please choose Cash on delivery.', 503);
    const db = admin();
    const user = await caller(req, db);
    if (!user) return fail('Please sign in', 401);
    const { orderId } = await req.json();

    const { data: o } = await db.from('orders').select('*').eq('id', orderId).maybeSingle();
    if (!o || o.buyer_id !== user.id) return fail('Order not found', 404);
    if (o.payment_method !== 'online') return fail('Order is not an online payment');
    if (o.order_status === 'cancelled') return fail('Order is cancelled');
    if (o.payment_status === 'paid') return json({ paid: true });

    const { data: buyer } = await db.from('profiles').select('name, email, phone').eq('id', user.id).single();
    const phone = String(o.shipping_address?.phone || buyer?.phone || '').replace(/\D/g, '').slice(-10);

    let res = await cashfree('/orders', {
      method: 'POST',
      body: {
        order_id: o.id,
        order_amount: Number(o.total),
        order_currency: 'INR',
        customer_details: { customer_id: user.id, customer_name: buyer?.name, customer_email: buyer?.email, customer_phone: phone },
        order_meta: { notify_url: `${Deno.env.get('SUPABASE_URL')}/functions/v1/cashfree-webhook` },
        order_note: `Ecora order ${o.id.slice(-8).toUpperCase()}`,
      },
    });
    // Paying again for the same order: reuse the existing Cashfree order
    if (!res.ok && res.status === 409) res = await cashfree(`/orders/${o.id}`);
    if (!res.ok) return fail(res.data?.message || 'Could not start the payment. Please try again.', 502);
    if (res.data.order_status === 'PAID') {
      await syncPayment(db, o.id);
      return json({ paid: true });
    }

    await db.from('orders')
      .update({ provider_order_id: String(res.data.cf_order_id), payment_session_id: res.data.payment_session_id })
      .eq('id', o.id);
    return json({ cfOrderId: o.id, paymentSessionId: res.data.payment_session_id, environment: cashfreeEnv() });
  } catch (e) {
    return fail((e as Error).message, 500);
  }
});
