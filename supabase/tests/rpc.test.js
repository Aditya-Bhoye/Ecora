// End-to-end tests for the shop API (Postgres functions), run against the throwaway database from testdb.sh.
// Each call runs as anon / authenticated / service_role with JWT claims, the same way PostgREST calls them.
// Usage: bash supabase/tests/testdb.sh && node supabase/tests/rpc.test.js
const path = require('path');
const crypto = require('crypto');
const { Client } = require(path.join(__dirname, '..', 'tools', 'node_modules', 'pg'));

const db = new Client('postgres://postgres:test@127.0.0.1:55432/postgres');
let fails = 0;
const check = (name, cond, extra) => {
  console.log((cond ? 'PASS ' : 'FAIL ') + name + (cond ? '' : ' ' + JSON.stringify(extra).slice(0, 400)));
  if (!cond) fails++;
};

async function rpc(user, fn, args = {}) {
  const role = user === 'service' ? 'service_role' : user ? 'authenticated' : 'anon';
  const provider = user && user !== 'service' ? user.provider || 'google' : null;
  const claims = provider ? JSON.stringify({ sub: user.id, role, app_metadata: { provider, providers: [provider] } }) : '';
  const keys = Object.keys(args);
  const sql = `select public.${fn}(${keys.map((k, i) => `${k} => $${i + 1}`).join(', ')}) as r`;
  try {
    await db.query('begin');
    await db.query(`set local role ${role}`);
    await db.query(`select set_config('request.jwt.claims', $1, true)`, [claims]);
    const { rows } = await db.query(sql, keys.map((k) => (args[k] !== null && typeof args[k] === 'object' ? JSON.stringify(args[k]) : args[k])));
    await db.query('commit');
    return { ok: true, r: rows[0].r };
  } catch (e) {
    await db.query('rollback');
    return { ok: false, err: e.message };
  }
}

async function mkUser(email, provider = 'google') {
  const id = crypto.randomUUID();
  await db.query('insert into auth.users (id, email, raw_user_meta_data) values ($1, $2, $3)', [
    id, email, { full_name: email.split('@')[0] + ' Real', avatar_url: 'https://x/a.png' },
  ]);
  return { id, email, provider };
}

(async () => {
  await db.connect();
  await db.query('truncate profiles, products, orders, order_items, cart_items, reviews, addresses, email_outbox, cart_reminders, wishlist_items cascade');
  await db.query("delete from categories where slug not in ('bags', 'fashion')");
  const admin = await mkUser('ecora247@gmail.com');
  const seller = await mkUser('maker@gmail.com');
  const buyer = await mkUser('shopper@gmail.com');
  const emailUser = await mkUser('pw@x.com', 'email');
  let r;

  // Accounts and roles
  r = await rpc(null, 'me'); check('anon cannot call me()', !r.ok && /permission denied/.test(r.err), r);
  r = await rpc(null, 'get_cart'); check('anon cannot read cart', !r.ok && /permission denied/.test(r.err), r);
  r = await rpc(emailUser, 'me'); check('non-google rejected', !r.ok && /Google/.test(r.err), r);
  r = await rpc(admin, 'me'); check('admin role from app_admins', r.ok && r.r.user.role === 'admin', r);
  r = await rpc(buyer, 'me'); check('profile auto-created with google name+avatar', r.ok && r.r.user.role === 'buyer' && r.r.user.name === 'shopper Real' && r.r.user.avatarUrl, r);
  r = await rpc(buyer, 'create_product', { p_data: { title: 'x' } }); check('buyer cannot create product', !r.ok && /permission/.test(r.err), r);
  r = await rpc(seller, 'become_seller', { p_store_name: '' }); check('store name required', !r.ok, r);
  r = await rpc(seller, 'become_seller', { p_store_name: 'Leaf Co', p_phone: '9999999999' }); check('become seller', r.ok && r.r.user.role === 'seller' && r.r.user.sellerInfo.storeName === 'Leaf Co', r);

  // Catalogue and moderation
  const cats = (await rpc(null, 'list_categories')).r.categories; check('anon lists categories', cats.length >= 2, cats);
  r = await rpc(seller, 'create_product', { p_data: { title: 'Bamboo Brush', description: 'Real brush', price: 200, mrp: 150, stock: 3, category: cats[0]._id, images: ['https://x/y.jpg'],
    ecoAttributes: { materials: 'bamboo', certifications: ['FSC', 'Vegan'], recyclable: true, biodegradable: true, plasticFree: true, carbonFootprintKg: 0.5 } } });
  check('create product pending + ecoScore 80 + mrp fixed, no seller email leak', r.ok && r.r.product.status === 'pending' && r.r.product.ecoScore === 80 && r.r.product.mrp === 200 && !('email' in r.r.product.seller), r);
  const pid = r.ok && r.r.product._id;
  r = await rpc(seller, 'create_product', { p_data: { title: 'Bad', description: 'd', price: 5, stock: 1, category: cats[0]._id, ecoAttributes: { certifications: ['Fake'] } } }); check('bad cert rejected', !r.ok && /certification/.test(r.err), r);
  r = await rpc(null, 'list_products', {}); check('pending not public', r.ok && r.r.total === 0, r);
  r = await rpc(buyer, 'get_product', { p_id: pid }); check('pending hidden from buyer', !r.ok, r);
  r = await rpc(null, 'get_product', { p_id: pid }); check('pending hidden from anon', !r.ok, r);
  r = await rpc(seller, 'get_product', { p_id: pid }); check('pending visible to owner', r.ok, r);
  r = await rpc(buyer, 'admin_set_product_status', { p_id: pid, p_status: 'approved' }); check('buyer cannot approve', !r.ok, r);
  r = await rpc(admin, 'admin_set_product_status', { p_id: pid, p_status: 'approved' }); check('admin approves (sees seller email)', r.ok && r.r.product.status === 'approved' && r.r.product.seller.email, r);
  r = await rpc(null, 'list_products', { p_q: 'bamb', p_category: cats[0].slug, p_min_eco: 50, p_sort: 'eco' }); check('anon search/filter', r.ok && r.r.total === 1 && r.r.pages === 1 && r.r.products[0].seller.sellerInfo.storeName === 'Leaf Co', r);
  r = await rpc(null, 'home_feed'); check('home feed', r.ok && r.r.sections.length === 1 && r.r.sections[0].total === 1, r);

  // Cart and COD order
  r = await rpc(buyer, 'cart_add', { p_product_id: pid, p_qty: 5 }); check('cart over stock rejected', !r.ok && /left in stock/.test(r.err), r);
  r = await rpc(buyer, 'cart_add', { p_product_id: pid, p_qty: 2 }); check('cart add', r.ok && r.r.cart.count === 2 && r.r.cart.subtotal === 400, r);
  r = await rpc(buyer, 'place_order', { p_address_id: crypto.randomUUID(), p_payment_method: 'cod' }); check('order w/o address rejected', !r.ok, r);
  r = await rpc(buyer, 'add_address', { p_full_name: 'S', p_phone: '9', p_line1: 'l', p_city: 'c', p_state: 's', p_pincode: '5600' }); check('bad pincode rejected', !r.ok, r);
  r = await rpc(buyer, 'add_address', { p_full_name: 'S', p_phone: '9', p_line1: 'l', p_city: 'c', p_state: 's', p_pincode: '560001' }); check('address added default', r.ok && r.r.addresses[0].isDefault, r);
  const addr = r.r.addresses[0]._id;
  r = await rpc(seller, 'place_order', { p_address_id: addr, p_payment_method: 'cod' }); check("can't use someone else's address", !r.ok, r);
  r = await rpc(buyer, 'place_order', { p_address_id: addr, p_payment_method: 'cod' });
  check('COD order from cart', r.ok && r.r.order.amounts.total === 440 && r.r.order.items.length === 1 && r.r.order.statusHistory[0].status === 'placed', r);
  const oid = r.r.order._id;
  r = await rpc(buyer, 'get_cart'); check('cart cleared after COD', r.ok && r.r.cart.count === 0, r);
  r = await rpc(null, 'get_product', { p_id: pid }); check('stock reserved (3->1)', r.r.product.stock === 1, r);
  r = await rpc(buyer, 'place_order', { p_address_id: addr, p_payment_method: 'cod', p_items: [{ productId: pid, qty: 2 }] }); check('buy-now oversell blocked', !r.ok && /left in stock/.test(r.err), r);
  let ob = (await db.query('select kind, to_email from email_outbox order by id')).rows;
  check('COD order queues confirmation email', ob.length === 1 && ob[0].kind === 'order_confirmed' && ob[0].to_email === 'shopper@gmail.com', ob);

  // Fulfilment
  r = await rpc(seller, 'seller_orders'); check('seller sees order w/ sellerTotal', r.ok && r.r.orders.length === 1 && r.r.orders[0].sellerTotal === 400, r);
  r = await rpc(buyer, 'update_order_status', { p_id: oid, p_status: 'confirmed' }); check('buyer cannot set status', !r.ok, r);
  r = await rpc(admin, 'get_order', { p_id: oid }); check('admin can view order', r.ok, r);
  const stranger = await mkUser('stranger@gmail.com');
  r = await rpc(stranger, 'get_order', { p_id: oid }); check('stranger cannot view order', !r.ok, r);
  for (const st of ['confirmed', 'shipped']) {
    r = await rpc(seller, 'update_order_status', { p_id: oid, p_status: st }); check('seller -> ' + st, r.ok && r.r.order.orderStatus === st, r);
  }
  r = await rpc(buyer, 'add_review', { p_product_id: pid, p_rating: 5 }); check('review before delivery blocked', !r.ok, r);
  r = await rpc(buyer, 'cancel_order', { p_id: oid }); check('cannot cancel shipped', !r.ok && /shipped/.test(r.err), r);
  r = await rpc(seller, 'update_order_status', { p_id: oid, p_status: 'delivered' }); check('delivered + COD paid', r.ok && r.r.order.payment.status === 'paid' && r.r.order.statusHistory.length === 4, r);
  ob = (await db.query('select kind from email_outbox order by id')).rows.map((x) => x.kind);
  check('shipped + delivered emails queued', JSON.stringify(ob) === '["order_confirmed","order_shipped","order_delivered"]', ob);
  r = await rpc(buyer, 'add_review', { p_product_id: pid, p_rating: 4, p_comment: 'nice' }); check('review ok', r.ok, r);
  r = await rpc(buyer, 'add_review', { p_product_id: pid, p_rating: 2 }); check('review upsert', r.ok, r);
  r = await rpc(null, 'get_product', { p_id: pid }); check('rating recalculated', r.r.product.ratingAvg === 2 && r.r.product.ratingCount === 1, r);
  r = await rpc(null, 'list_reviews', { p_product_id: pid }); check('reviews list w/ name', r.ok && r.r.reviews[0].user.name === 'shopper Real', r);

  // Cancellation releases stock
  r = await rpc(buyer, 'place_order', { p_address_id: addr, p_payment_method: 'cod', p_items: [{ productId: pid, qty: 1 }] });
  const o2 = r.r.order._id;
  r = await rpc(null, 'get_product', { p_id: pid }); check('stock 0 after buy-now', r.r.product.stock === 0, r);
  r = await rpc(buyer, 'cancel_order', { p_id: o2 }); check('cancel placed COD order', r.ok && r.r.order.orderStatus === 'cancelled', r);
  r = await rpc(null, 'get_product', { p_id: pid }); check('stock released', r.r.product.stock === 1, r);

  // Online payment path (Edge Functions use the service role)
  r = await rpc(buyer, 'place_order', { p_address_id: addr, p_payment_method: 'online', p_items: [{ productId: pid, qty: 1 }] });
  const o3 = r.r.order._id;
  r = await rpc(seller, 'seller_orders'); check('unpaid online hidden from seller', r.ok && !r.r.orders.some((o) => o._id === o3), r);
  r = await rpc(seller, 'update_order_status', { p_id: o3, p_status: 'confirmed' }); check('cannot confirm unpaid online', !r.ok && /awaiting payment/.test(r.err), r);
  r = await rpc(buyer, 'mark_order_paid', { p_order_id: o3, p_payment_id: 'pay_1' }); check('app cannot mark paid itself', !r.ok && /permission denied/.test(r.err), r);
  r = await rpc('service', 'mark_order_paid', { p_order_id: o3, p_payment_id: 'pay_1' }); check('service marks paid+confirmed', r.ok && r.r.order.payment.status === 'paid' && r.r.order.orderStatus === 'confirmed', r);
  r = await rpc('service', 'mark_order_paid', { p_order_id: o3, p_payment_id: 'pay_1' }); check('mark paid idempotent', r.ok && r.r.order.statusHistory.length === 2, r);
  r = await rpc(buyer, 'cancel_order', { p_id: o3 }); check('paid online cancel needs refund', !r.ok && /REFUND_REQUIRED/.test(r.err), r);
  r = await rpc('service', 'cancel_order_tx', { p_order_id: o3, p_actor: stranger.id, p_refund_id: 'rf_1' }); check('refund-cancel checks actor', !r.ok && /Not your order/.test(r.err), r);
  r = await rpc('service', 'cancel_order_tx', { p_order_id: o3, p_actor: buyer.id, p_refund_id: 'rf_1' }); check('refund-cancel works', r.ok && r.r.order.payment.status === 'refunded' && r.r.order.payment.refundId === 'rf_1', r);
  ob = (await db.query('select kind from email_outbox order by id')).rows.map((x) => x.kind);
  check('cancel + online-paid emails queued', ob.filter((k) => k === 'order_cancelled').length === 2 && ob.filter((k) => k === 'order_confirmed').length === 3, ob);

  // Seller edits and admin tools
  r = await rpc(seller, 'update_product', { p_id: pid, p_data: { stock: 10 } }); check('stock edit keeps approval', r.ok && r.r.product.status === 'approved' && r.r.product.stock === 10, r);
  r = await rpc(seller, 'update_product', { p_id: pid, p_data: { title: 'Bamboo Brush v2' } }); check('content edit -> pending', r.ok && r.r.product.status === 'pending', r);
  r = await rpc(buyer, 'update_product', { p_id: pid, p_data: { title: 'hack' } }); check('buyer cannot edit', !r.ok, r);
  await rpc(admin, 'admin_set_product_status', { p_id: pid, p_status: 'approved' });
  r = await rpc(admin, 'admin_stats'); check('admin stats', r.ok && r.r.stats.orders === 3 && r.r.stats.sellers === 1 && r.r.stats.revenue === 440, r);
  r = await rpc(admin, 'admin_users', { p_role: 'seller' });
  const sid = r.r.users[0]._id;
  r = await rpc(admin, 'admin_update_user', { p_id: sid, p_seller_verified: true }); check('verify seller', r.ok && r.r.user.sellerInfo.verified === true, r);
  r = await rpc(admin, 'admin_orders', { p_status: 'cancelled' }); check('admin orders filter', r.ok && r.r.orders.length === 2, r);
  r = await rpc(buyer, 'admin_stats'); check('buyer blocked from admin', !r.ok, r);
  r = await rpc(admin, 'admin_update_user', { p_id: admin.id, p_is_active: false }); check('admin cannot lock self', !r.ok, r);

  // Email sender helpers (service role only)
  r = await rpc(buyer, 'claim_emails', {}); check('app cannot read outbox', !r.ok, r);
  r = await rpc('service', 'claim_emails', { p_limit: 2 }); check('claim emails with full order payload', r.ok && r.r.length === 2 && r.r[0].payload.order.items.length === 1 && r.r[0].payload.order.amounts.total === 440, r);
  const [e1, e2] = r.r.map((x) => x.id);
  await rpc('service', 'finish_email', { p_id: e1, p_ok: true });
  await rpc('service', 'finish_email', { p_id: e2, p_ok: false, p_error: 'smtp down' });
  ob = (await db.query('select id, status, last_error from email_outbox where id = any($1) order by id', [[e1, e2]])).rows;
  check('finish_email sent/retry', ob[0].status === 'sent' && ob[1].status === 'pending' && ob[1].last_error === 'smtp down', ob);

  // Cart reminders: idle 6h -> one reminder, not repeated until the cart changes
  await rpc(buyer, 'cart_add', { p_product_id: pid, p_qty: 1 });
  r = await rpc('service', 'queue_cart_reminders', {}); check('fresh cart: no reminder', r.ok && r.r === 0, r);
  await db.query('alter table cart_items disable trigger cart_items_touch');
  await db.query("update cart_items set updated_at = now() - interval '7 hours'");
  await db.query('alter table cart_items enable trigger cart_items_touch');
  r = await rpc('service', 'queue_cart_reminders', {}); check('idle cart: reminder queued', r.ok && r.r === 1, r);
  r = await rpc('service', 'queue_cart_reminders', {}); check('reminder not repeated', r.ok && r.r === 0, r);
  const rem = (await db.query("select payload from email_outbox where kind = 'cart_reminder'")).rows;
  check('reminder payload has cart', rem.length === 1 && rem[0].payload.cart.items.length === 1, rem);

  // Wishlist
  r = await rpc(null, 'wishlist_ids'); check('anon cannot read wishlist', !r.ok, r);
  r = await rpc(buyer, 'wishlist_toggle', { p_product_id: pid }); check('wishlist add', r.ok && r.r.wishlisted === true && r.r.ids.includes(pid), r);
  r = await rpc(buyer, 'get_wishlist'); check('wishlist lists product', r.ok && r.r.products.length === 1 && r.r.products[0]._id === pid, r);
  r = await rpc(stranger, 'get_wishlist'); check('wishlists are private', r.ok && r.r.products.length === 0, r);
  r = await rpc(buyer, 'wishlist_toggle', { p_product_id: pid }); check('wishlist remove', r.ok && r.r.wishlisted === false && r.r.ids.length === 0, r);

  // Misc
  r = await rpc(null, 'app_config'); check('app config public', r.ok && r.r.onlinePayments === false && r.r.freeShippingAbove === 499, r);
  r = await rpc(buyer, 'remove_address', { p_address_id: addr }); check('remove address', r.ok && r.r.addresses.length === 0, r);
  await rpc(admin, 'admin_update_user', { p_id: sid, p_is_active: false });
  r = await rpc(seller, 'me'); check('deactivated blocked', !r.ok && /deactivated/.test(r.err), r);
  r = await rpc(buyer, 'product_meta'); check('product meta', r.ok && r.r.certifications.length === 8, r);
  await rpc(admin, 'admin_set_product_status', { p_id: pid, p_status: 'rejected' });
  r = await rpc(buyer, 'wishlist_toggle', { p_product_id: pid }); check('cannot wishlist unlisted product', !r.ok, r);

  // Order fixes (016): fresh sellers and products, since the earlier seller is deactivated by now
  const makerA = await mkUser('maker-a@gmail.com');
  const makerB = await mkUser('maker-b@gmail.com');
  for (const m of [makerA, makerB]) await rpc(m, 'become_seller', { p_store_name: 'Store ' + m.email });
  const mkProduct = async (m, stock) => {
    const p = (await rpc(m, 'create_product', { p_data: { title: 'Clay Cup', description: 'd', price: 100, stock, category: cats[0]._id } })).r.product._id;
    await rpc(admin, 'admin_set_product_status', { p_id: p, p_status: 'approved' });
    return p;
  };
  const pA = await mkProduct(makerA, 2);
  const pB = await mkProduct(makerB, 5);
  const addr2 = (await rpc(buyer, 'add_address', { p_full_name: 'S', p_phone: '9', p_line1: 'l', p_city: 'c', p_state: 's', p_pincode: '560001' })).r.addresses[0]._id;
  const stockOf = async (p) => (await rpc(null, 'get_product', { p_id: p })).r.product.stock;

  // Unpaid online orders expire and give their stock back
  const late = (await rpc(buyer, 'place_order', { p_address_id: addr2, p_payment_method: 'online', p_items: [{ productId: pA, qty: 2 }] })).r.order._id;
  const fresh = (await rpc(buyer, 'place_order', { p_address_id: addr2, p_payment_method: 'online', p_items: [{ productId: pB, qty: 1 }] })).r.order._id;
  check('unpaid online order reserves stock', (await stockOf(pA)) === 0);
  r = await rpc(buyer, 'expire_unpaid_orders'); check('app cannot expire orders', !r.ok && /permission denied/.test(r.err), r);
  await db.query("update orders set created_at = now() - interval '31 minutes' where id = $1", [late]);
  const expired = (await db.query('select public.expire_unpaid_orders() as n')).rows[0].n;
  r = await rpc(buyer, 'get_order', { p_id: late });
  check('old unpaid order expires', expired === 1 && r.r.order.orderStatus === 'cancelled', { expired, r });
  r = await rpc(buyer, 'get_order', { p_id: fresh }); check('recent unpaid order kept', r.r.order.orderStatus === 'placed', r);
  check('expired order releases stock', (await stockOf(pA)) === 2);

  // A payment that lands after the cancel is recorded and flagged for refund, then marked refunded
  const mails = async (o) => (await db.query("select kind from email_outbox where payload ->> 'orderId' = $1 order by id", [o])).rows.map((x) => x.kind);
  r = await rpc('service', 'mark_order_paid', { p_order_id: late, p_payment_id: 'pay_late' });
  check('late payment: stays cancelled, needs refund', r.ok && r.r.refundNeeded === true && r.r.order.orderStatus === 'cancelled' && r.r.order.payment.status === 'paid' && r.r.order.payment.paymentId === 'pay_late', r);
  check('late payment: no confirmation email', !(await mails(late)).includes('order_confirmed'), await mails(late));
  r = await rpc(buyer, 'mark_order_refunded', { p_order_id: late, p_refund_id: 'x' }); check('app cannot mark refunded', !r.ok && /permission denied/.test(r.err), r);
  r = await rpc('service', 'mark_order_refunded', { p_order_id: late, p_refund_id: 'refund-late' });
  check('late payment refunded', r.ok && r.r.order.payment.status === 'refunded' && r.r.order.payment.refundId === 'refund-late', r);
  check('refund email queued', JSON.stringify(await mails(late)) === '["order_cancelled","order_cancelled"]', await mails(late));
  r = await rpc('service', 'mark_order_paid', { p_order_id: late, p_payment_id: 'pay_late' });
  check('webhook retry after refund is a no-op', r.ok && r.r.refundNeeded === false && r.r.order.payment.status === 'refunded', r);
  r = await rpc('service', 'mark_order_paid', { p_order_id: fresh, p_payment_id: 'pay_ok' });
  check('normal payment still confirms', r.ok && r.r.refundNeeded === false && r.r.order.orderStatus === 'confirmed', r);

  // Orders with several sellers: each seller sees only their lines; only an admin moves the order
  const mixed = (await rpc(buyer, 'place_order', { p_address_id: addr2, p_payment_method: 'cod', p_items: [{ productId: pA, qty: 1 }, { productId: pB, qty: 1 }] })).r.order._id;
  r = await rpc(makerB, 'get_order', { p_id: mixed });
  check('seller sees only own lines of mixed order', r.ok && r.r.order.items.length === 1 && r.r.order.items[0].product === pB && r.r.order.otherSellers === true, r);
  r = await rpc(buyer, 'get_order', { p_id: mixed }); check('buyer sees all lines', r.ok && r.r.order.items.length === 2, r);
  r = await rpc(makerB, 'update_order_status', { p_id: mixed, p_status: 'cancelled' }); check('seller cannot cancel mixed order', !r.ok && /other sellers/.test(r.err), r);
  r = await rpc(makerB, 'update_order_status', { p_id: mixed, p_status: 'confirmed' }); check('seller cannot confirm mixed order', !r.ok && /other sellers/.test(r.err), r);
  r = await rpc(makerB, 'cancel_order', { p_id: mixed }); check('seller cannot cancel_order mixed order', !r.ok && /other sellers/.test(r.err), r);
  r = await rpc('service', 'cancel_order_tx', { p_order_id: mixed, p_actor: makerB.id, p_refund_id: null }); check('refund-cancel blocks partial seller', !r.ok && /other sellers/.test(r.err), r);
  r = await rpc(admin, 'update_order_status', { p_id: mixed, p_status: 'confirmed' }); check('admin moves mixed order', r.ok && r.r.order.orderStatus === 'confirmed', r);
  const solo = (await rpc(buyer, 'place_order', { p_address_id: addr2, p_payment_method: 'cod', p_items: [{ productId: pB, qty: 1 }] })).r.order._id;
  r = await rpc(makerB, 'get_order', { p_id: solo }); check('sole seller order: otherSellers false', r.ok && r.r.order.otherSellers === false, r);
  r = await rpc(makerB, 'update_order_status', { p_id: solo, p_status: 'confirmed' }); check('sole seller still moves own order', r.ok && r.r.order.orderStatus === 'confirmed', r);
  r = await rpc(makerA, 'get_order', { p_id: solo }); check('other seller cannot view order', !r.ok, r);

  // Cancel-then-refund (017): the database cancels first, the refund is recorded after
  const pC = await mkProduct(makerB, 3);
  const paidOrder = async () => {
    const id = (await rpc(buyer, 'place_order', { p_address_id: addr2, p_payment_method: 'online', p_items: [{ productId: pC, qty: 1 }] })).r.order._id;
    await rpc('service', 'mark_order_paid', { p_order_id: id, p_payment_id: 'pay_' + id.slice(0, 4) });
    return id;
  };
  const toRefund = await paidOrder();
  r = await rpc('service', 'cancel_order_tx', { p_order_id: toRefund, p_actor: buyer.id, p_refund_id: null });
  check('cancel before refund: cancelled, payment still paid', r.ok && r.r.order.orderStatus === 'cancelled' && r.r.order.payment.status === 'paid', r);
  check('cancel before refund releases stock', (await stockOf(pC)) === 3);
  r = await rpc('service', 'mark_order_refunded', { p_order_id: toRefund, p_refund_id: 'refund-x' });
  check('refund recorded after cancel', r.ok && r.r.order.payment.status === 'refunded', r);
  check('one cancellation email (no duplicate on refund)', JSON.stringify(await mails(toRefund)) === '["order_confirmed","order_cancelled"]', await mails(toRefund));
  const shipped = await paidOrder();
  await rpc(makerB, 'update_order_status', { p_id: shipped, p_status: 'shipped' });
  r = await rpc('service', 'cancel_order_tx', { p_order_id: shipped, p_actor: buyer.id, p_refund_id: null });
  check('shipped order refused before any refund', !r.ok && /shipped/.test(r.err), r);
  r = await rpc(buyer, 'get_order', { p_id: shipped }); check('shipped order untouched', r.r.order.payment.status === 'paid' && r.r.order.orderStatus === 'shipped', r);

  // Offer emails (018): welcome offer, wishlist nudge, admin campaign, consent
  const fresh2 = await mkUser('newbie@gmail.com');
  await rpc(fresh2, 'me');
  const optedOut = await mkUser('nooffers@gmail.com');
  await rpc(optedOut, 'me');
  await db.query("update profiles set created_at = now() - interval '8 days' where id = any($1)", [[fresh2.id, optedOut.id, buyer.id]]);
  r = await rpc(optedOut, 'set_offer_emails', { p_on: false }); check('buyer can turn offers off', r.ok && r.r.offerEmails === false, r);
  r = await rpc(optedOut, 'my_notifications'); check('inbox reports offer switch', r.ok && r.r.offerEmails === false && r.r.emailReminders === true, r);
  r = await rpc(fresh2, 'my_picks'); check('my_picks still works', r.ok && Array.isArray(r.r.products), r);
  r = await rpc(buyer, 'queue_offer_emails'); check('app cannot queue offers', !r.ok && /permission denied/.test(r.err), r);
  const offerMails = async (kind) => (await db.query('select to_email, payload from email_outbox where kind = $1 order by id', [kind])).rows;
  r = await rpc('service', 'queue_offer_emails');
  let wel = await offerMails('welcome_offer');
  check('welcome offer: new buyer without orders, with WELCOME10 + picks',
    wel.length === 1 && wel[0].to_email === 'newbie@gmail.com' && wel[0].payload.coupon.code === 'WELCOME10' && wel[0].payload.products.length > 0 && wel[0].payload.userId === fresh2.id, wel);
  check('no welcome offer for buyers with orders or opted out', !wel.some((m) => m.to_email === 'shopper@gmail.com' || m.to_email === 'nooffers@gmail.com'), wel);
  await rpc(fresh2, 'wishlist_toggle', { p_product_id: pC });
  await db.query("update wishlist_items set created_at = now() - interval '4 days' where user_id = $1", [fresh2.id]);
  await rpc('service', 'queue_offer_emails');
  wel = await offerMails('welcome_offer'); check('welcome offer sent once', wel.length === 1, wel);
  let nudge = await offerMails('wishlist_nudge');
  check('wishlist nudge with the saved item and best coupon',
    nudge.length === 1 && nudge[0].payload.products[0]._id === pC && nudge[0].payload.coupon?.code === 'WELCOME10' && nudge[0].payload.coupon.saving === 10, nudge);
  await rpc('service', 'queue_offer_emails');
  nudge = await offerMails('wishlist_nudge'); check('wishlist nudge not repeated within 14 days', nudge.length === 1, nudge);
  r = await rpc(buyer, 'admin_send_offer', { p_subject: 'Hi', p_message: 'x' }); check('buyer cannot send offers', !r.ok, r);
  r = await rpc(admin, 'admin_send_offer', { p_subject: 'Diwali', p_message: 'Gifts', p_coupon: 'NOPE' }); check('campaign rejects unknown coupon', !r.ok && /not active/.test(r.err), r);
  r = await rpc(admin, 'admin_offer_campaigns'); const audience = r.r.audience;
  check('campaign audience excludes opted-out', r.ok && audience > 0 && r.r.coupons.length >= 3, r);
  r = await rpc(admin, 'admin_send_offer', { p_subject: 'Diwali gifts, naturally', p_message: 'Natural gifts for everyone.', p_coupon: 'welcome10' });
  check('campaign queued for every opted-in buyer', r.ok && r.r.campaign.recipients === audience, r);
  const camp = await offerMails('offer_campaign');
  check('campaign: opted-out buyer skipped', camp.length === audience && !camp.some((m) => m.to_email === 'nooffers@gmail.com'), camp.map((m) => m.to_email));
  check('campaign: first-order coupon only for buyers who can use it',
    camp.find((m) => m.to_email === 'newbie@gmail.com').payload.coupon?.code === 'WELCOME10' && camp.find((m) => m.to_email === 'shopper@gmail.com').payload.coupon === null, camp);
  r = await rpc('service', 'unsubscribe_offers', { p_user: fresh2.id });
  r = await rpc(fresh2, 'my_notifications'); check('unsubscribe link turns offers off', r.ok && r.r.offerEmails === false, r);

  // Gift finder ranks before cutting to 200 candidates
  r = await rpc(buyer, 'gift_ideas', { p_max_price: 1000 });
  check('gift ideas', r.ok && r.r.products.length > 0, r);

  // Ask Ecora was removed: its quota table and function are gone
  r = await db.query("select to_regclass('public.ai_usage') as t, to_regprocedure('public.ai_take_quota(uuid, int)') as f");
  check('Ask Ecora quota removed', !r.rows[0].t && !r.rows[0].f, r.rows[0]);

  console.log(fails ? `\n${fails} FAILED` : '\nALL PASSED');
  await db.end();
  process.exitCode = fails ? 1 : 0;
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
