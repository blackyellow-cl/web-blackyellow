// Black & Yellow · pago online con Webpay Plus (Transbank)
// Variables de entorno (Netlify → Project configuration → Environment variables):
//   SUPABASE_SERVICE_ROLE_KEY  clave secreta de Supabase (ya configurada)
//   TBK_ENV                    "production" para cobrar de verdad; si falta, se usa el ambiente de PRUEBAS
//   TBK_COMMERCE_CODE          código de comercio que entrega Transbank (solo producción)
//   TBK_API_KEY                llave secreta que entrega Transbank (solo producción)
// Sin esas variables funciona en modo pruebas con las credenciales públicas de integración de Transbank.

const SB_URL = 'https://xgbqatipekvydhgsvezu.supabase.co';
const SITE = 'https://blackyellow.cl';
const RETURN_URL = SITE + '/.netlify/functions/webpay';
const PENDING = 'Webpay (pendiente)';
const PAID = 'Pago online (Webpay)';
const TEST_PAID = 'Prueba Webpay (sin cobro real)'; // ambiente de pruebas: no se cobró dinero, no cuenta como pagado

function tbk() {
  const prod = process.env.TBK_ENV === 'production';
  return {
    prod,
    host: prod ? 'https://webpay3g.transbank.cl' : 'https://webpay3gint.transbank.cl',
    code: prod ? process.env.TBK_COMMERCE_CODE : '597055555532',
    key: prod ? process.env.TBK_API_KEY : '579B532A7440BB0C9079DED94D31EA1615BACEB56610332264630D42D0A36B1C',
  };
}

const json = (status, body) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
const go = (url) => new Response(null, { status: 303, headers: { location: url } });
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

async function sb(path, opts = {}) {
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  const r = await fetch(SB_URL + path, {
    ...opts,
    headers: { apikey: key, ...(key.startsWith('eyJ') ? { Authorization: 'Bearer ' + key } : {}), 'content-type': 'application/json', ...(opts.headers || {}) }
  });
  if (!r.ok) throw new Error('supabase ' + r.status + ' ' + await r.text());
  return r.status === 204 ? null : r.json();
}

async function tbkCall(method, path, body) {
  const t = tbk();
  if (!t.code || !t.key) throw new Error('Faltan TBK_COMMERCE_CODE / TBK_API_KEY');
  const r = await fetch(t.host + '/rswebpaytransaction/api/webpay/v1.2/transactions' + path, {
    method,
    headers: { 'Tbk-Api-Key-Id': t.code, 'Tbk-Api-Key-Secret': t.key, 'Content-Type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined,
  });
  const txt = await r.text();
  let data = {}; try { data = txt ? JSON.parse(txt) : {}; } catch { data = { raw: txt }; }
  if (!r.ok) throw new Error('transbank ' + r.status + ' ' + txt.slice(0, 300));
  return data;
}

const idsIn = list => 'in.(' + list.join(',') + ')';

// 1) La web pide iniciar el pago de una reserva recién creada (y su retorno, si lo hay).
async function create(body) {
  const ids = (Array.isArray(body.ids) ? body.ids : [body.id]).filter(x => UUID.test(String(x || ''))).slice(0, 2);
  if (!ids.length) return json(400, { error: 'reserva inválida' });
  const rows = await sb(`/rest/v1/bookings?id=${idsIn(ids)}&select=id,fare,status,payment,webpay_token`);
  if (rows.length !== ids.length) return json(404, { error: 'reserva no encontrada' });
  if (rows.some(b => b.status === 'cancelada' || b.payment !== PENDING || !(b.fare > 0)))
    return json(409, { error: 'esta reserva no se puede pagar online' });
  const amount = rows.reduce((s, b) => s + b.fare, 0);
  const main = ids[0];
  const buy_order = ('BY' + main.slice(0, 8) + Date.now().toString(36)).toUpperCase().slice(0, 26);
  const tx = await tbkCall('POST', '', { buy_order, session_id: main, amount, return_url: RETURN_URL });
  await sb(`/rest/v1/bookings?id=${idsIn(ids)}`, { method: 'PATCH', headers: { Prefer: 'return=minimal' }, body: JSON.stringify({ webpay_token: tx.token }) });
  return json(200, { url: tx.url, token: tx.token, test: !tbk().prod });
}

async function markFailed(token, note) {
  const rows = await sb(`/rest/v1/bookings?webpay_token=eq.${encodeURIComponent(token)}&select=id,comments,payment`);
  for (const b of rows) {
    if (b.payment === PAID || b.payment === TEST_PAID) continue;
    await sb(`/rest/v1/bookings?id=eq.${b.id}`, {
      method: 'PATCH', headers: { Prefer: 'return=minimal' },
      body: JSON.stringify({ payment: 'Tarjeta a bordo', comments: [b.comments, note].filter(Boolean).join('\n') })
    });
  }
  return rows[0]?.id;
}

// 2) Transbank devuelve al cliente aquí, con el resultado (POST de formulario o GET).
async function back(req) {
  let p = new URL(req.url).searchParams;
  if (req.method === 'POST') {
    const ct = req.headers.get('content-type') || '';
    const raw = await req.text();
    if (ct.includes('application/x-www-form-urlencoded') || raw.includes('=')) p = new URLSearchParams(raw);
  }
  const token = p.get('token_ws'), abort = p.get('TBK_TOKEN');
  // Pago anulado por el cliente, tiempo agotado o error en el formulario
  if (!token || abort) {
    const id = abort ? await markFailed(abort, 'Pago Webpay no completado (anulado por el cliente)') : null;
    return go(`${SITE}/pago?ok=0${id ? '&r=' + id.slice(0, 8).toUpperCase() : ''}`);
  }
  const rows = await sb(`/rest/v1/bookings?webpay_token=eq.${encodeURIComponent(token)}&select=id,fare,payment,comments`);
  if (!rows.length) return go(`${SITE}/pago?ok=0`);
  if (rows.every(b => b.payment === PAID || b.payment === TEST_PAID)) return go(`${SITE}/pago?ok=1&r=${rows[0].id.slice(0, 8).toUpperCase()}`);
  let r;
  try { r = await tbkCall('PUT', '/' + encodeURIComponent(token)); } catch (e) { console.error('commit', e); r = null; }
  const amount = rows.reduce((s, b) => s + (b.fare || 0), 0);
  const ok = r && r.response_code === 0 && r.status === 'AUTHORIZED' && Number(r.amount) === amount;
  if (!ok) {
    const id = await markFailed(token, 'Pago Webpay rechazado' + (r ? ' (código ' + r.response_code + ')' : ''));
    return go(`${SITE}/pago?ok=0${id ? '&r=' + id.slice(0, 8).toUpperCase() : ''}`);
  }
  const now = new Date().toISOString();
  if (!tbk().prod) {
    for (const b of rows) {
      await sb(`/rest/v1/bookings?id=eq.${b.id}`, {
        method: 'PATCH', headers: { Prefer: 'return=minimal' },
        body: JSON.stringify({ payment: TEST_PAID, comments: [b.comments, 'PRUEBA de Webpay (ambiente de integración): no se cobró dinero. Cobrar a bordo.'].filter(Boolean).join('\n') })
      });
    }
    return go(`${SITE}/pago?ok=1&r=${rows[0].id.slice(0, 8).toUpperCase()}`);
  }
  for (const b of rows) {
    await sb(`/rest/v1/bookings?id=eq.${b.id}`, {
      method: 'PATCH', headers: { Prefer: 'return=minimal' },
      body: JSON.stringify({ payment: PAID, paid_at: now, paid_amount: b.fare, webpay_auth: r.authorization_code || null, webpay_card: r.card_detail?.card_number || null })
    });
  }
  return go(`${SITE}/pago?ok=1&r=${rows[0].id.slice(0, 8).toUpperCase()}`);
}

export default async (req) => {
  try {
    const ct = req.headers.get('content-type') || '';
    if (req.method === 'POST' && ct.includes('application/json')) {
      const body = await req.json();
      if (body.action === 'create') return await create(body);
      return json(400, { error: 'acción desconocida' });
    }
    return await back(req);
  } catch (e) {
    console.error('webpay', e);
    if ((req.headers.get('content-type') || '').includes('application/json')) return json(500, { error: 'no se pudo iniciar el pago' });
    return go(`${SITE}/pago?ok=0`);
  }
};
