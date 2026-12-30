// Black & Yellow · avisos por correo
// Variables de entorno (Netlify → Project configuration → Environment variables):
//   SUPABASE_SERVICE_ROLE_KEY  clave secreta de Supabase (nunca en el código)
//   RESEND_API_KEY             clave de Resend
//   NOTIFY_TO                  correo que recibe las reservas (ej. reservasblackyellow@gmail.com)
//   MAIL_FROM                  remitente verificado en Resend (ej. "Black & Yellow <reservas@blackyellow.cl>")
//   FCM_SERVICE_ACCOUNT        (opcional) JSON de la cuenta de servicio de Firebase, para avisar a la app con notificaciones

import { buildPdf, closeMonth, monthTrips, pdfName } from '../lib/comisiones.mjs';
import { createSign } from 'node:crypto';

const SB_URL = 'https://xgbqatipekvydhgsvezu.supabase.co';
const SITE = 'https://blackyellow.cl';

const json = (status, body) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const clp = n => n ? '$' + Number(n).toLocaleString('es-CL') : 'por confirmar';
const fdate = d => { const [y, m, dd] = String(d).split('-'); return `${dd}-${m}-${y}`; };

async function sb(path, opts = {}) {
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  const r = await fetch(SB_URL + path, {
    ...opts,
    headers: { apikey: key, ...(key.startsWith('eyJ') ? { Authorization: 'Bearer ' + key } : {}), 'content-type': 'application/json', ...(opts.headers || {}) }
  });
  if (!r.ok) throw new Error('supabase ' + r.status + ' ' + await r.text());
  return r.status === 204 ? null : r.json();
}

async function sendRatings(b, rows) {
  const sent = { pasajero: false, conductor: false }, why = {};
      for (const [n, r] of rows.entries()) {
        if (n) await new Promise(x => setTimeout(x, 700));
        const url = `${SITE}/valorar.html?t=${r.token}`;
        try {
          if (r.role === 'pasajero') {
            if (!/@/.test(b.email || '')) { why.pasajero = 'sin correo'; continue; }
            const L = lng(b), t = RT[L];
            const inner = `<p style="font-size:15px;color:#333">${esc(t.p(b.name.split(' ')[0], fdate(b.trip_date), b.driver ? b.driver.name.split(' ')[0] : ''))}</p>${btn(url, t.b)}`;
            await send(b.email, `${t.s} · ${fdate(b.trip_date)}`, shellL(L, t.t, inner), process.env.NOTIFY_TO);
            sent.pasajero = true;
          } else if (!b.driver?.email) { why.conductor = 'sin correo'; } else {
            const inner = `<p style="font-size:15px;color:#333">Hola ${esc(b.driver.name.split(' ')[0])}, gracias por el servicio del ${fdate(b.trip_date)} a las ${esc(b.trip_time)} con ${esc(b.name)}. ¿Cómo te fue? Cuéntanos si todo salió bien (puntualidad del pasajero, trato, pago). Te toma 10 segundos.</p>${btn(url, 'Valorar el servicio')}`;
            await send(b.driver.email, `¿Cómo te fue con el servicio? · ${fdate(b.trip_date)} ${b.trip_time}`, shell('¿Cómo te fue con el servicio?', inner), process.env.NOTIFY_TO);
            sent.conductor = true;
          }
        } catch (e) { console.error('rating mail', r.role, e); why[r.role] = 'error: ' + String(e.message || e).slice(0, 160); }
      }
  return { sent, why };
}

const PBY = b => /online|paga b&y|transferencia|cortes|factura mensual/i.test(b.payment || '');
const CORT = b => /cortes/i.test(b.payment || '');
const FACT = b => /factura mensual/i.test(b.payment || '');

async function send(to, subject, html, replyTo, tries = 0) {
  const r = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: { Authorization: 'Bearer ' + process.env.RESEND_API_KEY, 'content-type': 'application/json' },
    body: JSON.stringify({ from: process.env.MAIL_FROM, to: Array.isArray(to) ? to : [to], subject, html, ...(replyTo ? { reply_to: replyTo } : {}) })
  });
  if (r.status === 429 && tries < 2) { await new Promise(x => setTimeout(x, 1200)); return send(to, subject, html, replyTo, tries + 1); }
  if (!r.ok) throw new Error('resend ' + r.status + ' ' + await r.text());
}

const row = (k, v) => `<tr><td style="padding:6px 12px 6px 0;color:#8a8270">${esc(k)}</td><td style="padding:6px 0;color:#111;font-weight:600">${esc(v)}</td></tr>`;
const shell = (title, inner) => `<div style="font-family:Arial,sans-serif;max-width:560px;margin:auto;border:1px solid #e3d9bf;border-radius:12px;overflow:hidden">
<div style="background:#0b0a08;padding:18px 22px"><img src="${SITE}/logo.png" alt="Black &amp; Yellow" height="40"></div>
<div style="padding:22px"><h2 style="margin:0 0 14px;color:#111">${esc(title)}</h2>${inner}</div>
<div style="background:#f5f0e4;padding:12px 22px;font-size:12px;color:#6b6455">Black &amp; Yellow · Traslados al Aeropuerto de Santiago · ${SITE}</div></div>`;

// ---- Textos para clientes en español, inglés y portugués ----
const TX = {
  es: { svc:'Servicio', veh:'Vehículo', dir:'Trayecto', fl:'N° de vuelo', from:'Desde', to:'Hacia', date:'Fecha', time:'Hora', pax:'Pasajeros', bags:'Maletas', fare:'Valor', pay:'Pago', quote:'por confirmar',
    foot:'Traslados al Aeropuerto de Santiago', mv:'Ver mi viaje y mi conductor', ref:'N° de reserva', drv:'Conductor', tel:'Teléfono', plate:'Patente', trip:'Tu viaje',
    ackT:'Recibimos tu reserva', ackS:'Recibimos tu reserva', ackP:(n,f)=>`Hola ${n}, recibimos tu solicitud. ${f?'Te enviaremos otro correo con los datos de tu conductor apenas quede asignado.':'Te responderemos con un precio fijo a la brevedad.'}`,
    help:'¿Dudas o cambios? Escríbenos por WhatsApp al +56 9 5016 0664. Atención 24/7.',
    okT:'Tu traslado está confirmado', okS:'Traslado confirmado', okP:n=>`Hola ${n}, tu traslado está confirmado. Estos son los datos de tu conductor:`,
    vT:'Tu vale está listo', vS:'Tu vale de rendición está listo', vP:(n,d)=>`Hola ${n}, tu comprobante de viaje del ${d} ya está disponible.`, vB:'Descargar en Mi cuenta', vH:'Ingresa a Mi cuenta, busca el viaje en "Mis viajes" y toca "Descargar vale".',
    nT:'Solicitud de vale', nS:'Sobre tu solicitud de vale', nP:(n,d)=>`Hola ${n}, no pudimos emitir el vale del viaje del ${d}. Escríbenos por WhatsApp al +56 9 5016 0664 o responde este correo y lo revisamos contigo.` },
  en: { svc:'Service', veh:'Vehicle', dir:'Direction', fl:'Flight number', from:'From', to:'To', date:'Date', time:'Time', pax:'Passengers', bags:'Bags', fare:'Fare', pay:'Payment', quote:'to be confirmed',
    foot:'Private transfers to Santiago Airport', mv:'See my trip and driver', ref:'Booking ref.', drv:'Driver', tel:'Phone', plate:'Plate', trip:'Your trip',
    ackT:'We received your booking', ackS:'We received your booking', ackP:(n,f)=>`Hi ${n}, we received your request. ${f?'We will send you another email with your driver details as soon as one is assigned.':'We will reply shortly with a fixed price.'}`,
    help:'Questions or changes? Message us on WhatsApp at +56 9 5016 0664. Available 24/7.',
    okT:'Your transfer is confirmed', okS:'Transfer confirmed', okP:n=>`Hi ${n}, your transfer is confirmed. Here are your driver's details:`,
    vT:'Your receipt is ready', vS:'Your expense receipt is ready', vP:(n,d)=>`Hi ${n}, your trip receipt for ${d} is now available.`, vB:'Download in My account', vH:'Sign in to My account, find the trip under "My trips" and tap "Download receipt".',
    nT:'Receipt request', nS:'About your receipt request', nP:(n,d)=>`Hi ${n}, we could not issue the receipt for your trip on ${d}. Message us on WhatsApp at +56 9 5016 0664 or reply to this email and we will look into it.` },
  pt: { svc:'Serviço', veh:'Veículo', dir:'Trajeto', fl:'Número do voo', from:'De', to:'Para', date:'Data', time:'Horário', pax:'Passageiros', bags:'Malas', fare:'Valor', pay:'Pagamento', quote:'a confirmar',
    foot:'Transfers privados no Aeroporto de Santiago', mv:'Ver minha viagem e motorista', ref:'Nº da reserva', drv:'Motorista', tel:'Telefone', plate:'Placa', trip:'Sua viagem',
    ackT:'Recebemos sua reserva', ackS:'Recebemos sua reserva', ackP:(n,f)=>`Olá ${n}, recebemos sua solicitação. ${f?'Enviaremos outro e-mail com os dados do seu motorista assim que ele for designado.':'Responderemos em breve com um preço fixo.'}`,
    help:'Dúvidas ou alterações? Fale conosco pelo WhatsApp +56 9 5016 0664. Atendimento 24/7.',
    okT:'Seu transfer está confirmado', okS:'Transfer confirmado', okP:n=>`Olá ${n}, seu transfer está confirmado. Estes são os dados do seu motorista:`,
    vT:'Seu comprovante está pronto', vS:'Seu comprovante de despesas está pronto', vP:(n,d)=>`Olá ${n}, o comprovante da sua viagem de ${d} já está disponível.`, vB:'Baixar em Minha conta', vH:'Entre em Minha conta, encontre a viagem em "Minhas viagens" e toque em "Baixar comprovante".',
    nT:'Pedido de comprovante', nS:'Sobre seu pedido de comprovante', nP:(n,d)=>`Olá ${n}, não foi possível emitir o comprovante da viagem de ${d}. Fale conosco pelo WhatsApp +56 9 5016 0664 ou responda este e-mail.` }
};
// Punto de encuentro en el aeropuerto SCL (retiros desde el aeropuerto)
const MEET = {
  es: { t: 'Dónde encontrar a tu conductor', nat: 'Vuelos nacionales: sal por la Puerta 3 y dirígete a Expreso 1.', int: 'Vuelos internacionales: sal por la Puerta 5 y dirígete a Expreso 1.', fbo: 'Tu conductor te esperará en Aviasur - FBO - AeroCardal.',
    s: ['Cuando aterrices, escríbele a tu conductor por el chat de tu viaje.', 'Avísale cuando ya tengas tu equipaje y vayas saliendo.', 'Tu conductor sigue tu vuelo y te espera hasta 30 minutos desde el aterrizaje. Si te demoras en migraciones o equipaje, avísale por el chat.'] },
  en: { t: 'Where to meet your driver', nat: 'Domestic flights: exit through Door 3 and head to Expreso 1.', int: 'International flights: exit through Door 5 and head to Expreso 1.', fbo: 'Your driver will wait for you at Aviasur - FBO - AeroCardal.',
    s: ['Once you land, message your driver in your trip chat.', 'Let them know when you have your luggage and are on your way out.', 'Your driver tracks your flight and waits up to 30 minutes after landing. If immigration or baggage claim takes longer, let them know in the chat.'] },
  pt: { t: 'Onde encontrar seu motorista', nat: 'Voos nacionais: saia pela Porta 3 e vá até o Expreso 1.', int: 'Voos internacionais: saia pela Porta 5 e vá até o Expreso 1.', fbo: 'Seu motorista vai esperar você na Aviasur - FBO - AeroCardal.',
    s: ['Quando pousar, escreva ao seu motorista pelo chat da viagem.', 'Avise quando já estiver com a bagagem e saindo.', 'Seu motorista acompanha o seu voo e espera até 30 minutos após o pouso. Se demorar na imigração ou na bagagem, avise pelo chat.'] }
};
const airPick = b => b.service === 'Aeropuerto' && /desde/i.test(b.direction || '');
const meetBlock = (b, L) => {
  if (!airPick(b)) return '';
  const m = MEET[L] || MEET.es, o = String(b.origin || ''), where = /FBO|Aviasur/i.test(o) ? m.fbo : /Internacional/i.test(o) ? m.int : m.nat;
  return `<div style="background:#fbf6ea;border:1px solid #e8d3a0;border-radius:10px;padding:12px 14px;margin:14px 0"><p style="margin:0 0 6px;font-weight:700;color:#1a1814">📍 ${esc(m.t)}</p><p style="margin:0 0 8px;color:#333">${esc(where)}</p><ol style="margin:0;padding-left:20px;color:#333">${(/FBO|Aviasur/i.test(o) ? m.s.slice(0, 1).concat(m.s.slice(2)) : m.s).map(x => `<li style="margin:2px 0">${esc(x)}</li>`).join('')}</ol></div>`;
};

const RT = {
  es: { s:'¿Cómo estuvo tu viaje?', t:'¿Cómo estuvo tu viaje?', p:(n,d,dr)=>`Hola ${n}, gracias por viajar con Black & Yellow. ¿Cómo estuvo tu traslado del ${d}${dr?' con '+dr:''}? Tu opinión nos ayuda a mejorar y nos toma 10 segundos.`, b:'Valorar mi viaje', h:'Toca una estrella para empezar.' },
  en: { s:'How was your trip?', t:'How was your trip?', p:(n,d,dr)=>`Hi ${n}, thank you for riding with Black & Yellow. How was your transfer on ${d}${dr?' with '+dr:''}? Your feedback helps us improve and takes 10 seconds.`, b:'Rate my trip', h:'Tap a star to start.' },
  pt: { s:'Como foi sua viagem?', t:'Como foi sua viagem?', p:(n,d,dr)=>`Olá ${n}, obrigado por viajar com a Black & Yellow. Como foi seu transfer de ${d}${dr?' com '+dr:''}? Sua opinião nos ajuda a melhorar e leva 10 segundos.`, b:'Avaliar minha viagem', h:'Toque em uma estrela para começar.' }
};
const starsRow = url => `<p style="margin:16px 0 6px;font-size:0">${[1,2,3,4,5].map(n=>`<a href="${url}&s=${n}" style="display:inline-block;text-decoration:none;font-size:34px;line-height:1;color:#e8b860;padding:0 4px">★</a>`).join('')}</p>`;
const btn = (url, label) => `<p style="margin:16px 0"><a href="${url}" style="background:#e8b860;color:#000;padding:12px 18px;border-radius:8px;text-decoration:none;font-weight:700">${esc(label)}</a></p>`;

// Perfil principal (dueño): el único que agrega o desactiva administradores
async function ownerId(req) {
  const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  if (!token) return null;
  const u = await fetch(SB_URL + '/auth/v1/user', { headers: { apikey: process.env.SUPABASE_SERVICE_ROLE_KEY, Authorization: 'Bearer ' + token } });
  if (!u.ok) return null;
  const user = await u.json();
  const adm = await sb(`/rest/v1/admins?user_id=eq.${user.id}&active=eq.true&is_owner=eq.true&select=user_id,name,email`);
  return adm.length ? adm[0] : null;
}

async function isAdmin(req) {
  const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  if (!token) return false;
  const u = await fetch(SB_URL + '/auth/v1/user', { headers: { apikey: process.env.SUPABASE_SERVICE_ROLE_KEY, Authorization: 'Bearer ' + token } });
  if (!u.ok) return false;
  const user = await u.json();
  const adm = await sb(`/rest/v1/admins?user_id=eq.${user.id}&select=user_id`);
  return adm.length > 0;
}

async function isDriverOf(req, b) {
  const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  if (!token || !b.driver?.email) return false;
  const u = await fetch(SB_URL + '/auth/v1/user', { headers: { apikey: process.env.SUPABASE_SERVICE_ROLE_KEY, Authorization: 'Bearer ' + token } });
  if (!u.ok) return false;
  const user = await u.json();
  return !!user.email_confirmed_at && String(user.email || '').toLowerCase() === String(b.driver.email).toLowerCase();
}

const VAL = { en: { 'Aeropuerto':'Airport', 'Evento':'Event', 'Turismo / viaje fuera de la ciudad':'Tourism / out-of-town trip', 'Sedán':'Sedan', 'Hacia el aeropuerto':'To the airport', 'Desde el aeropuerto':'From the airport', 'Efectivo':'Cash', 'Tarjeta a bordo':'Card on board' },
  pt: { 'Aeropuerto':'Aeroporto', 'Taxi':'Táxi', 'Turismo / viaje fuera de la ciudad':'Turismo / viagem fora da cidade', 'Sedán':'Sedã', 'Hacia el aeropuerto':'Para o aeroporto', 'Desde el aeropuerto':'Do aeroporto', 'Efectivo':'Dinheiro', 'Tarjeta a bordo':'Cartão a bordo' } };
const lng = b => (TX[b.lang] ? b.lang : 'es');
// Enlace al seguimiento: con el N° de reserva y los 4 últimos dígitos del teléfono, el pasajero ve su viaje sin escribir nada
const tripUrl = b => { const d = String(b.phone || '').replace(/\D/g, '').slice(-4); return `${SITE}/viaje?r=${b.id.slice(0, 8).toUpperCase()}${d.length === 4 ? '&d=' + d : ''}`; };
const tripBtn = (b, t) => `<p style="margin:18px 0 4px"><a href="${tripUrl(b)}" style="background:#e8b860;color:#000;padding:12px 18px;border-radius:8px;text-decoration:none;font-weight:700">${esc(t.mv)}</a></p>`;
const tv = (L, v) => (VAL[L] && VAL[L][v]) || v;
const shellL = (L, title, inner) => shell(title, inner).replace('Traslados al Aeropuerto de Santiago', TX[L].foot);
function tripTableL(b, L) {
  const t = TX[L], money = CORT(b) ? ({ es: 'Sin costo (cortesía de Black & Yellow)', en: 'Free of charge (courtesy of Black & Yellow)', pt: 'Sem custo (cortesia da Black & Yellow)' })[L] : b.fare ? clp(b.fare) : t.quote;
  return `<table style="border-collapse:collapse;font-size:14px">
${row(t.svc, tv(L, b.service))}${row(t.veh, tv(L, b.vehicle))}${b.direction ? row(t.dir, tv(L, b.direction)) : ''}${b.flight ? row(t.fl, b.flight) : ''}
${row(t.from, b.origin)}${row(t.to, b.destination)}${row(t.date, fdate(b.trip_date))}${row(t.time, b.trip_time)}
${row(t.pax, b.pax)}${row(t.bags, b.bags)}${row(t.fare, money)}${b.payment ? row(t.pay, PBY(b) ? (CORT(b) ? ({ es: 'Cortesía (no se cobra a bordo)', en: 'Courtesy (nothing to pay on board)', pt: 'Cortesia (nada a pagar a bordo)' })[L] : FACT(b) ? ({ es: 'Factura mensual de tu empresa (no se cobra a bordo)', en: 'Monthly invoice to your company (nothing to pay on board)', pt: 'Fatura mensal da sua empresa (nada a pagar a bordo)' })[L] : ({ es: 'Pagado (no se cobra a bordo)', en: 'Paid (nothing to pay on board)', pt: 'Pago (nada a pagar a bordo)' })[L]) || 'Pagado' : tv(L, b.payment)) : ''}</table>`;
}

function tripTable(b) {
  return `<table style="border-collapse:collapse;font-size:14px">
${row('Servicio', b.service)}${row('Vehículo', b.vehicle)}${b.direction ? row('Trayecto', b.direction) : ''}${b.flight ? row('N° de vuelo', b.flight) : ''}
${row('Desde', b.origin)}${row('Hacia', b.destination)}${row('Fecha', fdate(b.trip_date))}${row('Hora', b.trip_time)}
${row('Pasajeros', b.pax)}${row('Maletas', b.bags)}${row('Valor', clp(b.fare))}${b.payment ? row('Pago', PBY(b) ? 'Paga B&Y (pagado online)' : b.payment) : ''}</table>`;
}


// ---- Notificaciones a la app (Firebase Cloud Messaging v1). Sin FCM_SERVICE_ACCOUNT no hace nada. ----
let FCM_TOK = null;
async function fcmToken(sa) {
  if (FCM_TOK && FCM_TOK.exp > Date.now() + 60e3) return FCM_TOK.t;
  const now = Math.floor(Date.now() / 1000), b64 = o => Buffer.from(JSON.stringify(o)).toString('base64url');
  const unsigned = b64({ alg: 'RS256', typ: 'JWT' }) + '.' + b64({ iss: sa.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging', aud: 'https://oauth2.googleapis.com/token', iat: now, exp: now + 3600 });
  const sig = createSign('RSA-SHA256').update(unsigned).sign(sa.private_key, 'base64url');
  const r = await fetch('https://oauth2.googleapis.com/token', { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: unsigned + '.' + sig }) });
  const j = await r.json(); if (!j.access_token) throw new Error('fcm auth');
  FCM_TOK = { t: j.access_token, exp: Date.now() + (j.expires_in || 3600) * 1000 }; return FCM_TOK.t;
}
async function pushTo(tokens, title, text, data = {}) {
  if (!process.env.FCM_SERVICE_ACCOUNT || !tokens.length) return { sent: 0, skipped: !process.env.FCM_SERVICE_ACCOUNT };
  const sa = JSON.parse(process.env.FCM_SERVICE_ACCOUNT), at = await fcmToken(sa);
  let sent = 0;
  await Promise.all(tokens.map(async token => {
    const r = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, { method: 'POST', headers: { authorization: 'Bearer ' + at, 'content-type': 'application/json' },
      body: JSON.stringify({ message: { token, notification: { title, body: text }, data, android: { priority: 'high', notification: { channel_id: 'reservas', sound: 'default', color: '#E8B860' } } } }) });
    if (r.ok) sent++;
    else if (r.status === 404 || r.status === 400) await sb(`/rest/v1/drivers?push_token=eq.${encodeURIComponent(token)}`, { method: 'PATCH', body: JSON.stringify({ push_token: null }), headers: { Prefer: 'return=minimal' } }).catch(() => {});
  }));
  return { sent };
}

export default async (req) => {
  if (req.method !== 'POST') return json(405, { error: 'method' });
  if (!process.env.SUPABASE_SERVICE_ROLE_KEY || !process.env.RESEND_API_KEY || !process.env.MAIL_FROM) return json(200, { skipped: 'not configured' });
  let body; try { body = await req.json(); } catch { return json(400, { error: 'json' }); }

  // Informe de comisiones (solo administradores): descargar PDF, enviarlo a un conductor o cerrar el mes completo
  if (['commission_pdf', 'commission_send', 'close_month'].includes(body.action)) {
    if (!(await isAdmin(req))) return json(403, { error: 'forbidden' });
    const month = String(body.month || '');
    if (!/^\d{4}-(0[1-9]|1[0-2])$/.test(month)) return json(400, { error: 'month' });
    try {
      if (body.action === 'close_month') return json(200, await closeMonth(month, { force: !!body.force }));
      const id = String(body.driver || '');
      if (!/^[0-9a-f-]{36}$/i.test(id)) return json(400, { error: 'driver' });
      if (body.action === 'commission_send') { const r = await closeMonth(month, { force: true, onlyDriver: id, adminCopy: false }); return json(200, r); }
      const [d] = await sb(`/rest/v1/drivers?id=eq.${id}&select=id,name,phone,email,vehicle,plate,vehicle_type`);
      if (!d) return json(404, { error: 'driver' });
      const pdf = await buildPdf(d, month, await monthTrips(month, id));
      return new Response(pdf, { status: 200, headers: { 'content-type': 'application/pdf', 'content-disposition': `attachment; filename*=UTF-8''${encodeURIComponent(pdfName(d, month))}` } });
    } catch (e) { console.error('commission', e); return json(500, { error: 'No se pudo generar el informe' }); }
  }


  // Reservas lanzadas a la app → notificación a los conductores con ese tipo de vehículo (solo con prioridad)
  if (body.action === 'offer_push') {
    if (!(await isAdmin(req))) return json(403, { error: 'not admin' });
    const ids = (Array.isArray(body.ids) ? body.ids : []).filter(x => /^[0-9a-f-]{36}$/i.test(x)).slice(0, 50);
    if (!ids.length || !process.env.FCM_SERVICE_ACCOUNT) return json(200, { ok: true, sent: 0 });
    try {
      const bks = await sb(`/rest/v1/bookings?id=in.(${ids.join(',')})&select=id,service,vehicle,trip_date,trip_time,origin,destination,fare,driver_id,offered_at&driver_id=is.null&offered_at=not.is.null`);
      const drs = await sb(`/rest/v1/drivers?active=eq.true&push_token=not.is.null&select=id,vehicle_type,vehicles,push_token`);
      const types = d => new Set([d.vehicle_type || 'Sedán', ...((Array.isArray(d.vehicles) ? d.vehicles : []).map(v => v && v.t === 'Van' ? 'Van' : 'Sedán'))]);
      let sent = 0;
      for (const veh of [...new Set(bks.map(b => b.vehicle))]) {
        const list = bks.filter(b => b.vehicle === veh), toks = drs.filter(d => types(d).has(veh) || (veh === 'Sedán' && types(d).has('Van') && list.some(b => b.service !== 'Taxi'))).map(d => d.push_token);
        const b = list[0], title = list.length > 1 ? `${list.length} reservas nuevas disponibles` : 'Nueva reserva disponible';
        const text = list.length > 1 ? `${veh} · toca para verlas` : `${fdate(b.trip_date)} ${String(b.trip_time).slice(0, 5)} · ${b.origin} → ${b.destination}${b.fare ? ' · ' + clp(b.fare) : ''}`;
        sent += (await pushTo(toks, title, text, { tab: 'av' })).sent;
      }
      return json(200, { ok: true, sent });
    } catch (e) { console.error('offer_push', e); return json(200, { ok: false }); }
  }

  // Solicitud de cuenta empresa desde blackyellow.cl/empresas
  if (body.action === 'lead') {
    const f = k => String(body[k] || '').trim().slice(0, k === 'comments' ? 800 : 150);
    if (!f('company') || !f('rut') || !f('name') || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(f('email')) || !f('phone')) return json(400, { error: 'datos' });
    const inner = `<p style="font-size:15px;color:#333">Nueva solicitud de <b>cuenta empresa</b> desde la web.</p>
<table style="border-collapse:collapse;font-size:14px;margin-top:10px">${row('Empresa', f('company'))}${row('RUT', f('rut'))}${row('Contacto', f('name'))}${row('Cargo', f('position') || '—')}${row('Correo', f('email'))}${row('Teléfono', f('phone'))}${row('Viajes al mes', f('trips') || '—')}${row('Idioma', f('lang') || 'es')}${f('comments') ? row('Comentarios', f('comments')) : ''}</table>
<p style="font-size:13px;color:#6b6455;margin-top:14px">Responde este correo para escribirle directamente. Para crear la empresa: panel → pestaña Empresas.</p>`;
    try { await send([...new Set([process.env.NOTIFY_TO, 'contactoblackyellow@gmail.com'].filter(Boolean))], `Solicitud cuenta empresa: ${f('company')}`, shell('Solicitud de cuenta empresa', inner), f('email')); }
    catch (e) { console.error('lead', e); return json(502, { error: 'send' }); }
    return json(200, { ok: true });
  }

  // Agregar un administrador o reenviarle el acceso (solo el perfil principal)
  if (body.action === 'admin_add' || body.action === 'admin_access') {
    const owner = await ownerId(req);
    if (!owner) return json(403, { error: 'Solo el perfil principal puede agregar administradores' });
    const email = String(body.email || '').trim().toLowerCase(), name = String(body.name || '').trim().slice(0, 60);
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return json(400, { error: 'Correo no válido' });
    if (body.action === 'admin_add' && name.length < 3) return json(400, { error: 'Escribe el nombre y apellido' });
    const key = process.env.SUPABASE_SERVICE_ROLE_KEY, H = { apikey: key, ...(key.startsWith('eyJ') ? { Authorization: 'Bearer ' + key } : {}), 'content-type': 'application/json' };
    const back = encodeURIComponent(SITE + '/admin.html');
    let kind = 'invite', uid = null;
    let r = await fetch(`${SB_URL}/auth/v1/invite?redirect_to=${back}`, { method: 'POST', headers: H, body: JSON.stringify({ email, data: { role: 'admin', name } }) });
    if (r.ok) { const j = await r.json().catch(() => ({})); uid = j.id || (j.user && j.user.id) || null; }
    else {
      const txt = await r.text();
      if (!(r.status === 422 || /already|registered|exists/i.test(txt))) { console.error('admin invite', r.status, txt); return json(502, { error: 'No se pudo enviar el acceso' }); }
      kind = 'reset';
      r = await fetch(`${SB_URL}/auth/v1/recover?redirect_to=${back}`, { method: 'POST', headers: H, body: JSON.stringify({ email }) });
      if (!r.ok) { console.error('admin recover', r.status, await r.text()); return json(502, { error: 'No se pudo enviar el acceso' }); }
    }
    if (!uid) { const q = await fetch(`${SB_URL}/rest/v1/rpc/auth_user_id`, { method: 'POST', headers: H, body: JSON.stringify({ p_email: email }) }); if (q.ok) uid = await q.json(); }
    if (!uid) return json(502, { error: 'No se encontró el usuario creado' });
    if (body.action === 'admin_add') {
      const up = await fetch(`${SB_URL}/rest/v1/admins?on_conflict=user_id`, { method: 'POST', headers: { ...H, Prefer: 'resolution=merge-duplicates,return=minimal' }, body: JSON.stringify({ user_id: uid, email, name, active: true }) });
      if (!up.ok) { console.error('admin upsert', up.status, await up.text()); return json(502, { error: 'No se pudo guardar el administrador' }); }
      await fetch(`${SB_URL}/rest/v1/audit_log`, { method: 'POST', headers: { ...H, Prefer: 'return=minimal' }, body: JSON.stringify({ actor_id: owner.user_id, actor_name: owner.name || owner.email, actor_role: 'admin', entity: 'administrador', entity_id: uid, action: 'Agregó al administrador ' + name + ' (' + email + ')' }) }).catch(() => {});
    }
    return json(200, { ok: true, kind });
  }

  // Invitación de un conductor a la app (solo administradores)
  if (body.action === 'invite') {
    if (!(await isAdmin(req))) return json(403, { error: 'not admin' });
    const did = String(body.driver || '');
    if (!/^[0-9a-f-]{36}$/i.test(did)) return json(400, { error: 'driver' });
    const [d] = await sb(`/rest/v1/drivers?id=eq.${did}&select=id,name,email,active`);
    if (!d || !d.active || !/@/.test(d.email || '')) return json(400, { error: 'El conductor no tiene correo o no está activo' });
    const key = process.env.SUPABASE_SERVICE_ROLE_KEY, H = { apikey: key, ...(key.startsWith('eyJ') ? { Authorization: 'Bearer ' + key } : {}), 'content-type': 'application/json' };
    const back = encodeURIComponent(SITE + '/conductor.html');
    let r = await fetch(`${SB_URL}/auth/v1/invite?redirect_to=${back}`, { method: 'POST', headers: H, body: JSON.stringify({ email: d.email, data: { role: 'conductor', name: d.name } }) });
    if (r.ok) return json(200, { ok: true, kind: 'invite' });
    const txt = await r.text();
    if (r.status === 422 || /already|registered|exists/i.test(txt)) {
      r = await fetch(`${SB_URL}/auth/v1/recover?redirect_to=${back}`, { method: 'POST', headers: H, body: JSON.stringify({ email: d.email }) });
      if (r.ok) return json(200, { ok: true, kind: 'reset' });
    }
    console.error('invite', r.status, txt);
    return json(502, { error: 'No se pudo enviar el acceso' });
  }

  // Valoración recibida → alerta al equipo si algo salió mal
  if (body.action === 'rated') {
    const tk = String(body.token || '');
    if (!/^[0-9a-f-]{36}$/i.test(tk)) return json(400, { error: 'token' });
    try {
      const [r] = await sb(`/rest/v1/ratings?token=eq.${tk}&select=*,booking:bookings(id,name,phone,email,trip_date,trip_time,origin,destination,driver:drivers(name,phone))`);
      if (!r || !r.rated_at || r.alert_sent || Date.now() - new Date(r.rated_at).getTime() > 30 * 60 * 1000) return json(200, { ok: true });
      if (r.stars > 3 && r.ok !== false) return json(200, { ok: true });
      const b = r.booking, who = r.role === 'pasajero' ? 'El pasajero ' + b.name : 'El conductor ' + (b.driver?.name || '');
      const inner = `<p style="font-size:15px;color:#333">${esc(who)} valoró el viaje con <b>${'★'.repeat(r.stars)}${'☆'.repeat(5 - r.stars)}</b>${r.ok === false ? ' e indicó que <b>algo no salió bien</b>' : ''}.</p>
<table style="border-collapse:collapse;font-size:14px">${row('Comentario', r.comment || '(sin comentario)')}${row('Fecha', fdate(b.trip_date) + ' ' + b.trip_time)}${row('Desde', b.origin)}${row('Hacia', b.destination)}${row('Pasajero', b.name + ' · ' + b.phone)}${row('Conductor', b.driver ? b.driver.name + ' · ' + b.driver.phone : '—')}${row('N° de reserva', b.id.slice(0, 8).toUpperCase())}</table>
${btn(SITE + '/admin.html', 'Abrir el panel')}`;
      await send(process.env.NOTIFY_TO, `⚠️ Valoración baja: ${fdate(b.trip_date)} · ${b.name}`, shell('Revisar este viaje', inner));
      await sb(`/rest/v1/ratings?id=eq.${r.id}`, { method: 'PATCH', body: JSON.stringify({ alert_sent: true }), headers: { Prefer: 'return=minimal' } });
      return json(200, { ok: true, alert: true });
    } catch (e) { console.error(e); return json(500, { error: 'server' }); }
  }

  const id = String(body.id || '');
  if (!/^[0-9a-f-]{36}$/i.test(id)) return json(400, { error: 'id' });

  try {
    const [b] = await sb(`/rest/v1/bookings?id=eq.${id}&select=*,driver:drivers(name,phone,vehicle,plate,email)`);
    if (!b) return json(404, { error: 'not found' });


    // Un conductor devolvió un servicio desde la app → aviso por correo a la Torre de Control
    if (body.action === 'released') {
      if (b.driver_id || b.status !== 'pendiente' || !b.offered_at || Date.now() - new Date(b.offered_at).getTime() > 10 * 60e3) return json(200, { ok: true, skipped: true });
      const [log] = await sb(`/rest/v1/audit_log?entity_id=eq.${id}&action=like.Devolvi*&order=id.desc&limit=1&select=actor_name,at`);
      if (!log || Date.now() - new Date(log.at).getTime() > 10 * 60e3) return json(200, { ok: true, skipped: true });
      const inner = `<p style="font-size:15px;color:#333"><b>${esc(log.actor_name)}</b> devolvió este servicio desde la app. Volvió a <b>Disponibles</b> para que otro conductor lo acepte.</p>${tripTable(b)}
<p style="font-size:13px;color:#6b6455;margin-top:14px">Si nadie lo acepta, el panel te avisará en rojo 3 horas antes. N° de reserva: <b>${esc(b.id.slice(0, 8).toUpperCase())}</b></p>`;
      try { await send(process.env.NOTIFY_TO, `Servicio devuelto · ${fdate(b.trip_date)} ${b.trip_time} · ${b.origin}`, shell('Un conductor devolvió un servicio', inner)); } catch (e) { console.error('released', e); }
      try { const drs = await sb(`/rest/v1/drivers?active=eq.true&push_token=not.is.null&select=vehicle_type,vehicles,push_token`); const T = d => [d.vehicle_type || 'Sedán', ...((Array.isArray(d.vehicles) ? d.vehicles : []).map(v => v && v.t === 'Van' ? 'Van' : 'Sedán'))]; const toks = drs.filter(d => T(d).includes(b.vehicle) || (b.vehicle === 'Sedán' && b.service !== 'Taxi' && T(d).includes('Van'))).map(d => d.push_token); await pushTo(toks, 'Reserva disponible', `${fdate(b.trip_date)} ${String(b.trip_time).slice(0, 5)} · ${b.origin} → ${b.destination}`, { tab: 'av' }); } catch (e) { console.error('released push', e); }
      return json(200, { ok: true });
    }

    // 1) Nueva reserva → aviso al equipo (una sola vez, solo reservas recientes)
    if (body.action === 'new') {
      if (b.admin_notified || Date.now() - new Date(b.created_at).getTime() > 15 * 60 * 1000) return json(200, { ok: true, skipped: true });
      const inner = tripTable(b) + `<h3 style="margin:18px 0 6px">Cliente</h3><table style="border-collapse:collapse;font-size:14px">
${row('Nombre', b.name)}${row('Teléfono', b.phone)}${row('Correo', b.email)}${b.comments ? row('Comentarios', b.comments) : ''}</table>
<p style="margin-top:20px"><a href="${SITE}/admin.html" style="background:#e8b860;color:#000;padding:12px 18px;border-radius:8px;text-decoration:none;font-weight:700">Abrir en el panel</a></p>`;
      await send(process.env.NOTIFY_TO, `Nueva reserva: ${fdate(b.trip_date)} ${b.trip_time} · ${b.name}`, shell('Nueva reserva', inner), b.email);
      await sb(`/rest/v1/bookings?id=eq.${id}`, { method: 'PATCH', body: JSON.stringify({ admin_notified: true }), headers: { Prefer: 'return=minimal' } });
      // acuse de recibo al cliente
      const L = lng(b), t = TX[L];
      const ack = `<p style="font-size:15px;color:#333">${esc(t.ackP(b.name, b.fare))}</p>
<p style="font-size:13px;color:#6b6455">${t.ref}: <b>${esc(b.id.slice(0, 8).toUpperCase())}</b></p>${tripTableL(b, L)}${tripBtn(b, t)}
<p style="font-size:13px;color:#6b6455;margin-top:18px">${t.help}</p>`;
      try { await send(b.email, `${t.ackS} · ${fdate(b.trip_date)} ${b.trip_time}`, shellL(L, t.ackT, ack), process.env.NOTIFY_TO); } catch (e) { console.error('ack', e); }
      return json(200, { ok: true });
    }

    // 1b) Reserva cargada a mano en el panel → acuse al cliente (si dejó correo)
    if (body.action === 'manual') {
      if (!(await isAdmin(req))) return json(403, { error: 'not admin' });
      if (!/@/.test(b.email || '')) return json(200, { ok: true, skipped: 'no email' });
      const L = lng(b), t = TX[L];
      const ack = `<p style="font-size:15px;color:#333">${esc(t.ackP(b.name, b.fare))}</p>
<p style="font-size:13px;color:#6b6455">${t.ref}: <b>${esc(b.id.slice(0, 8).toUpperCase())}</b></p>${tripTableL(b, L)}${tripBtn(b, t)}
<p style="font-size:13px;color:#6b6455;margin-top:18px">${t.help}</p>`;
      await send(b.email, `${t.ackS} · ${fdate(b.trip_date)} ${b.trip_time}`, shellL(L, t.ackT, ack), process.env.NOTIFY_TO);
      return json(200, { ok: true });
    }

    // 2) Conductor asignado → correo al cliente (solo un administrador puede pedirlo)
    if (body.action === 'confirm') {
      const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
      if (!token) return json(401, { error: 'auth' });
      const u = await fetch(SB_URL + '/auth/v1/user', { headers: { apikey: process.env.SUPABASE_SERVICE_ROLE_KEY, Authorization: 'Bearer ' + token } });
      if (!u.ok) return json(401, { error: 'auth' });
      const user = await u.json();
      const adm = await sb(`/rest/v1/admins?user_id=eq.${user.id}&select=user_id`);
      // También puede pedirlo el conductor que tomó el servicio desde la app (reserva ofrecida)
      if (!adm.length && !(b.offered_at && (await isDriverOf(req, b)))) return json(403, { error: 'not admin' });
      if (!b.driver) return json(400, { error: 'no driver' });
      const d = b.driver;
      const L = lng(b), t = TX[L];
      const inner = `<p style="font-size:15px;color:#333">${esc(t.okP(b.name))}</p>
<table style="border-collapse:collapse;font-size:15px;margin:10px 0 18px">${row(t.drv, d.name)}${row(t.tel, d.phone)}${(b.drv_vehicle || d.vehicle) ? row(t.veh, (b.drv_vehicle || d.vehicle)) : ''}${(b.drv_plate || d.plate) ? row(t.plate, (b.drv_plate || d.plate)) : ''}</table>
${meetBlock(b, L)}${tripBtn(b, t)}<h3 style="margin:14px 0 6px">${t.trip}</h3>${tripTableL(b, L)}
<p style="font-size:13px;color:#6b6455;margin-top:18px">${t.ref}: <b>${esc(b.id.slice(0, 8).toUpperCase())}</b> · ${t.help}</p>`;
      if (/@/.test(b.email || '')) {
        await send(b.email, `${t.okS} · ${fdate(b.trip_date)} ${b.trip_time}`, shellL(L, t.okT, inner), process.env.NOTIFY_TO);
        await sb(`/rest/v1/bookings?id=eq.${id}`, { method: 'PATCH', body: JSON.stringify({ client_notified: true }), headers: { Prefer: 'return=minimal' } });
      }
      // correo al conductor con los datos del pasajero
      let driverSent = false;
      if (d.email) {
        const di = `<p style="font-size:15px;color:#333">Hola ${esc(d.name)}, tienes un servicio asignado. Estos son los datos del pasajero:</p>${PBY(b) ? '<p style="font-size:16px;font-weight:700;background:#e7f7ee;color:#11643a;border-radius:10px;padding:12px 14px;margin:10px 0">Pagado por B&amp;Y: NO cobres al pasajero. Este viaje se te paga en la liquidación semanal.</p>' : ''}
<table style="border-collapse:collapse;font-size:15px;margin:10px 0 18px">${row('Pasajero', b.name)}${row('Teléfono', b.phone)}${b.flight ? row('N° de vuelo', b.flight) : ''}${row('Pago', b.payment || 'No indicado')}${b.comments ? row('Comentarios', b.comments) : ''}</table>
<h3 style="margin:0 0 6px">Servicio</h3>${tripTable(b)}
${(() => { const M = ['Recuerda: si atendemos bien hoy, nos vuelven a llamar mañana.', 'Cada viaje es nuestra mejor publicidad: puntualidad, buena presentación y una sonrisa hacen la diferencia.', 'Tu energía es parte del servicio: saluda con amabilidad, ayuda con el equipaje y deja al pasajero con ganas de volver.', 'El pasajero no recuerda la ruta, recuerda cómo lo trataste. ¡Que sea un gran viaje!', 'Compromiso, eficiencia y responsabilidad en cada kilómetro: eso es Black & Yellow.'], m = M[parseInt(b.id.replace(/\D/g, '').slice(-4) || '0', 10) % M.length];
  return `<div style="margin:18px 0 0;padding:14px 16px;border:1px solid #9fd8b4;border-left:4px solid #3fa66b;border-radius:12px;background:#effaf3"><p style="margin:0 0 4px;font-size:15px;font-weight:700;color:#1f6b43">⚡ ¡Buen viaje, ${esc(String(d.name).split(' ')[0])}!</p><p style="margin:0;font-size:14px;color:#2c4a38">${esc(m)}</p></div>`; })()}
<p style="font-size:13px;color:#6b6455;margin-top:18px">N° de reserva: <b>${esc(b.id.slice(0, 8).toUpperCase())}</b>. Ante cualquier cambio, comunícate con la Torre de Control.</p>`;
        try { await send(d.email, `Servicio asignado · ${fdate(b.trip_date)} ${b.trip_time} · ${b.name}`, shell('Nuevo servicio asignado', di), process.env.NOTIFY_TO); driverSent = true; } catch (e) { console.error('driver', e); }
      }
      return json(200, { ok: true, driver: driverSent });
    }

    // 3) Viaje realizado → pedir valoración al pasajero y al conductor
    // Mensaje nuevo del conductor en el chat → aviso por correo al pasajero (máximo uno cada 10 minutos)
    if (body.action === 'msg') {
      if (!(await isDriverOf(req, b))) return json(403, { error: 'not allowed' });
      if (!/@/.test(b.email || '') || (b.msg_mail_at && Date.now() - new Date(b.msg_mail_at).getTime() < 10 * 60 * 1000)) return json(200, { ok: true, skipped: true });
      const L = lng(b), T = { es: ['Tienes un mensaje de tu conductor', 'Tu conductor te escribió por el chat de tu viaje.', 'Abrir el chat'], en: ['You have a message from your driver', 'Your driver sent you a message in your trip chat.', 'Open the chat'], pt: ['Você tem uma mensagem do seu motorista', 'Seu motorista enviou uma mensagem no chat da viagem.', 'Abrir o chat'] }[L] || ['Tienes un mensaje de tu conductor', 'Tu conductor te escribió.', 'Abrir el chat'];
      const inner = `<p style="font-size:16px;color:#333">${esc(T[1])}</p>${btn(tripUrl(b), T[2])}`;
      try { await send(b.email, T[0], shellL(L, T[0], inner), process.env.NOTIFY_TO); } catch (e) { console.error('msg', e); }
      try { await sb(`/rest/v1/bookings?id=eq.${id}`, { method: 'PATCH', body: JSON.stringify({ msg_mail_at: new Date().toISOString() }), headers: { Prefer: 'return=minimal' } }); } catch (e) { }
      return json(200, { ok: true });
    }

    // El conductor marcó "Voy en camino" en su app → aviso al cliente
    // Respaldo: la app del conductor no pudo guardar un estado (falla del servidor o de conexión).
    // Avisa a la Torre de Control con el error exacto y, si era "Voy en camino", lo registra igual y avisa al cliente.
    if (body.action === 'driver_fallback') {
      if (!(await isDriverOf(req, b))) return json(403, { error: 'not allowed' });
      const st = String(body.state || ''), err = String(body.error || '').slice(0, 300), d = b.driver || {};
      const label = { en_camino: 'Voy en camino', llegue: 'Llegué al punto de retiro', en_viaje: 'Iniciar viaje', finalizado: 'Finalizar viaje' }[st] || st;
      let applied = false;
      if (st === 'en_camino' && b.status === 'confirmada' && !b.trip_state) {
        try { await sb(`/rest/v1/bookings?id=eq.${id}&trip_state=is.null`, { method: 'PATCH', body: JSON.stringify({ trip_state: 'en_camino', state_at: new Date().toISOString(), accepted_at: b.accepted_at || new Date().toISOString() }), headers: { Prefer: 'return=minimal' } }); applied = true; b.trip_state = 'en_camino'; }
        catch (e) { console.error('fallback apply', e); }
      }
      const to = [...new Set([process.env.NOTIFY_TO, 'contactoblackyellow@gmail.com'].filter(Boolean))];
      const html = `<div style="font-family:Arial,sans-serif;max-width:560px"><h2 style="margin:0 0 8px">⚠️ La app del conductor no pudo guardar un estado</h2>
<table style="border-collapse:collapse;font-size:14px">${row('Conductor', d.name || '—')}${row('Botón', label)}${row('Viaje', `N° ${b.id.slice(0, 8).toUpperCase()} · ${b.trip_date} ${b.trip_time} · ${b.origin} → ${b.destination}`)}${row('Pasajero', b.name)}${row('Error', err || '—')}${row('Qué hicimos', applied ? 'Registramos "En camino" y avisamos al cliente igual.' : 'La app lo reintentará sola. Si no avanza, márcalo tú desde el panel.')}</table></div>`;
      try { await send(to, `⚠️ App del conductor: no se pudo marcar "${label}" (${d.name || 'conductor'})`, html); } catch (e) { console.error('fallback mail', e); }
      if (!applied || b.enroute_sent || !/@/.test(b.email || '')) return json(200, { ok: true, applied });
      body.action = 'enroute';
    }

    if (body.action === 'enroute') {
      if (!(await isDriverOf(req, b))) return json(403, { error: 'not allowed' });
      if (b.trip_state !== 'en_camino' || b.enroute_sent || !/@/.test(b.email || '')) return json(200, { ok: true, skipped: true });
      const L = lng(b), d = b.driver || {};
      const T = {
        es: { s: 'Tu conductor va en camino', p: `Hola ${b.name.split(' ')[0]}, ${d.name} ya va en camino a buscarte${(b.drv_vehicle || d.vehicle) ? ' en un ' + (b.drv_vehicle || d.vehicle) : ''}${(b.drv_plate || d.plate) ? ' (patente ' + (b.drv_plate || d.plate) + ')' : ''}.`, c: b.service === 'Aeropuerto' && b.direction === 'Desde el aeropuerto' ? 'Tu conductor te esperará hasta 30 minutos desde que aterrice tu vuelo. Si te demoras más (por ejemplo, en migraciones o retirando equipaje), escríbele por el chat de tu viaje.' : 'Tienes 15 minutos de espera de cortesía desde la hora de tu reserva.', b: 'Ver mi viaje en vivo' },
        en: { s: 'Your driver is on the way', p: `Hi ${b.name.split(' ')[0]}, ${d.name} is on the way to pick you up${(b.drv_vehicle || d.vehicle) ? ' in a ' + (b.drv_vehicle || d.vehicle) : ''}${(b.drv_plate || d.plate) ? ' (plate ' + (b.drv_plate || d.plate) + ')' : ''}.`, c: b.service === 'Aeropuerto' && b.direction === 'Desde el aeropuerto' ? 'Your driver will wait up to 30 minutes after your flight lands. If you need more time (for example at immigration or baggage claim), message your driver in your trip chat.' : 'You have a 15-minute courtesy wait from your booking time.', b: 'Track my trip live' },
        pt: { s: 'Seu motorista está a caminho', p: `Olá ${b.name.split(' ')[0]}, ${d.name} já está a caminho para buscar você${(b.drv_vehicle || d.vehicle) ? ' em um ' + (b.drv_vehicle || d.vehicle) : ''}${(b.drv_plate || d.plate) ? ' (placa ' + (b.drv_plate || d.plate) + ')' : ''}.`, c: b.service === 'Aeropuerto' && b.direction === 'Desde el aeropuerto' ? 'Seu motorista vai esperar até 30 minutos após o pouso do seu voo. Se precisar de mais tempo (por exemplo, na imigração ou na retirada de bagagem), escreva ao motorista pelo chat da viagem.' : 'Você tem 15 minutos de espera de cortesia a partir do horário da sua reserva.', b: 'Acompanhar minha viagem' } }[L] || null;
      const t = T || { s: 'Tu conductor va en camino', p: '', c: '', b: 'Ver mi viaje' };
      const inner = `<p style="font-size:16px;color:#333">${esc(t.p)}</p>${t.c ? `<p style="font-size:14px;color:#6b6455">${esc(t.c)}</p>` : ''}${meetBlock(b, L)}${btn(tripUrl(b), t.b)}`;
      try { await send(b.email, t.s, shellL(L, t.s, inner), process.env.NOTIFY_TO); } catch (e) { console.error('enroute', e); }
      try { await sb(`/rest/v1/bookings?id=eq.${id}`, { method: 'PATCH', body: JSON.stringify({ enroute_sent: true }), headers: { Prefer: 'return=minimal' } }); } catch (e) { }
      return json(200, { ok: true, applied: body.state === 'en_camino' ? true : undefined });
    }

    if (body.action === 'done') {
      if (!(await isAdmin(req)) && !(await isDriverOf(req, b))) return json(403, { error: 'not allowed' });
      if (b.status !== 'realizada') return json(400, { error: 'status' });
      const ins = await sb('/rest/v1/ratings?on_conflict=booking_id,role', { method: 'POST', body: JSON.stringify([{ booking_id: id, role: 'pasajero' }, { booking_id: id, role: 'conductor' }]), headers: { Prefer: 'resolution=ignore-duplicates,return=representation' } });
      const { sent, why } = await sendRatings(b, ins || []);
      return json(200, { ok: true, sent, why, again: !(ins || []).length });
    }

    // El cliente canceló desde la web (Mi viaje o Mi cuenta) → aviso al equipo, al conductor y confirmación al cliente
    if (body.action === 'client_cancel') {
      if (b.status !== 'cancelada' || !/Cancelada por el cliente desde la web/.test(b.comments || '') || b.cancel_mail_sent) return json(200, { ok: true, skipped: true });
      await sb(`/rest/v1/bookings?id=eq.${id}`, { method: 'PATCH', body: JSON.stringify({ cancel_mail_sent: true }), headers: { Prefer: 'return=minimal' } });
      const ref = b.id.slice(0, 8).toUpperCase(), line = (String(b.comments).match(/Cancelada por el cliente desde la web[^\n]*/) || [''])[0];
      const refund = /corresponde reembolso total/.test(line), noref = /no corresponde reembolso/.test(line);
      const det = `Reserva N° ${ref} · ${esc(b.trip_date)} ${esc(b.trip_time)}<br>Cliente: ${esc(b.name)} · ${esc(b.phone)}<br>${esc(b.origin)} → ${esc(b.destination)}<br>Pago: ${esc(b.payment || '—')}`;
      try { await send(process.env.NOTIFY_TO, `Reserva cancelada por el cliente · N° ${ref}`, shellL('es', 'Reserva cancelada por el cliente', `<p style="color:#333">${esc(line)}</p><p style="color:#333">${det}</p>${refund ? '<p style="color:#333"><b>Recuerda hacer el reembolso total en el portal de Transbank (o por transferencia si pagó así).</b></p>' : ''}${btn(`${SITE}/admin`, 'Abrir el panel')}`)); } catch (e) { console.error('cc team', e); }
      if (b.driver?.email) { try { await send(b.driver.email, `Servicio cancelado · ${esc(b.trip_date)} ${esc(b.trip_time)}`, shellL('es', 'Servicio cancelado', `<p style="font-size:16px;color:#333">Hola ${esc(b.driver.name.split(' ')[0])}, el cliente canceló este servicio. Ya no tienes que realizarlo.</p><p style="color:#333">${det}</p>`)); } catch (e) { console.error('cc drv', e); } }
      if (/@/.test(b.email || '')) {
        const L = lng(b), T = { es: ['Tu reserva fue cancelada', `Cancelamos tu reserva N° ${ref} del ${b.trip_date} a las ${b.trip_time}.`, refund ? 'Te reembolsaremos el valor total al mismo medio de pago; el plazo depende de tu banco.' : noref ? 'Como la cancelaste con menos de 2 horas de anticipación, según nuestras condiciones no corresponde reembolso.' : 'No tiene ningún costo para ti.'],
          en: ['Your booking was cancelled', `We cancelled your booking No. ${ref} on ${b.trip_date} at ${b.trip_time}.`, refund ? 'We will refund the full amount to your original payment method; timing depends on your bank.' : noref ? 'Since it was cancelled less than 2 hours before, no refund applies under our terms.' : 'There is no charge to you.'],
          pt: ['Sua reserva foi cancelada', `Cancelamos sua reserva Nº ${ref} de ${b.trip_date} às ${b.trip_time}.`, refund ? 'Reembolsaremos o valor total no mesmo meio de pagamento; o prazo depende do seu banco.' : noref ? 'Como foi cancelada com menos de 2 horas de antecedência, de acordo com nossas condições não há reembolso.' : 'Não há nenhum custo para você.'] }[L] || [];
        try { await send(b.email, T[0], shellL(L, T[0], `<p style="font-size:16px;color:#333">${esc(T[1])}</p><p style="color:#333">${esc(T[2])}</p>${btn(`${SITE}/condiciones`, L === 'en' ? 'Terms of service' : L === 'pt' ? 'Condições do serviço' : 'Condiciones del servicio')}`), process.env.NOTIFY_TO); } catch (e) { console.error('cc client', e); }
      }
      return json(200, { ok: true });
    }

    // El conductor marcó "Pasajero no se presentó" (cumplida la espera de cortesía: 15 min en ciudad, 30 min desde el aterrizaje en aeropuerto) → aviso al equipo
    if (body.action === 'noshow') {
      if (!(await isDriverOf(req, b))) return json(403, { error: 'not allowed' });
      if (b.trip_state !== 'no_show') return json(400, { error: 'state' });
      const ref = b.id.slice(0, 8).toUpperCase();
      const inner = `<p style="font-size:16px;color:#333"><b>${esc(b.driver?.name || 'El conductor')}</b> marcó que el pasajero <b>no se presentó</b> en el retiro.</p>
        <p style="color:#333">Reserva N° ${ref} · ${esc(b.trip_date)} ${esc(b.trip_time)}<br>Pasajero: ${esc(b.name)} · ${esc(b.phone)}<br>Retiro: ${esc(b.origin)}<br>Pago: ${esc(b.payment || '—')}</p>
        <p style="color:#333">La reserva quedó cancelada. Revisa si corresponde algún cobro o pago al conductor.</p>${btn(`${SITE}/admin`, 'Abrir el panel')}`;
      try { await send(process.env.NOTIFY_TO, `Pasajero no se presentó · N° ${ref}`, shellL('es', 'Pasajero no se presentó', inner)); } catch (e) { console.error('noshow', e); }
      return json(200, { ok: true });
    }

    if (body.action === 'rate_resend') {
      if (!(await isAdmin(req))) return json(403, { error: 'not admin' });
      const rows = await sb(`/rest/v1/ratings?booking_id=eq.${id}&rated_at=is.null&select=role,token`);
      if (!(rows || []).length) return json(200, { ok: true, sent: {}, why: {}, none: true });
      const { sent, why } = await sendRatings(b, rows);
      return json(200, { ok: true, sent, why });
    }

    // 4) Vales de rendición
    // 5) Facturas para clientes particulares
    if (['invoice_request', 'invoice_ok', 'invoice_no'].includes(body.action)) {
      const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
      if (!token) return json(401, { error: 'auth' });
      const u = await fetch(SB_URL + '/auth/v1/user', { headers: { apikey: process.env.SUPABASE_SERVICE_ROLE_KEY, Authorization: 'Bearer ' + token } });
      if (!u.ok) return json(401, { error: 'auth' });
      const user = await u.json();
      if (body.action === 'invoice_request') {
        const owner = b.user_id === user.id || (user.email && user.email_confirmed_at && user.email.toLowerCase() === String(b.email).toLowerCase());
        if (!owner || b.invoice_status !== 'solicitada') return json(403, { error: 'forbidden' });
        const inner = `<p style="font-size:15px;color:#333">${esc(b.name)} pidió una <b>factura</b> por su viaje.</p>${tripTable(b)}
<table style="border-collapse:collapse;font-size:14px;margin-top:10px">${row('Razón social', b.invoice_name)}${row('RUT', b.invoice_rut)}${row('Giro', b.invoice_giro)}${row('Dirección de la empresa', b.invoice_address)}${row('Comuna', b.invoice_comuna)}${row('Correo para la factura', b.invoice_email)}${row('Monto', b.fare ? clp(b.fare) : '—')}</table>
<p style="margin-top:20px"><a href="${SITE}/admin.html" style="background:#e8b860;color:#000;padding:12px 18px;border-radius:8px;text-decoration:none;font-weight:700">Revisar en el panel</a></p>`;
        await send([...new Set([process.env.NOTIFY_TO, 'contactoblackyellow@gmail.com'].filter(Boolean))], `Solicitud de factura: ${b.name} · ${fdate(b.trip_date)}`, shell('Nueva solicitud de factura', inner), b.email);
        return json(200, { ok: true });
      }
      const adm = await sb(`/rest/v1/admins?user_id=eq.${user.id}&select=user_id`);
      if (!adm.length) return json(403, { error: 'not admin' });
      const L = lng(b), to = b.invoice_email || b.email;
      if (body.action === 'invoice_ok' && b.invoice_status === 'emitida') {
        const T = { es: ['Tu factura fue emitida', `Hola ${b.name.split(' ')[0]}, emitimos la factura N° ${b.invoice_folio} a nombre de ${b.invoice_name} por tu viaje del ${fdate(b.trip_date)}. La factura se emite en un sistema de facturación externo, no en nuestra web, y te llegará desde ese sistema al correo que indicaste.`],
          en: ['Your invoice has been issued', `Hi ${b.name.split(' ')[0]}, we issued invoice No. ${b.invoice_folio} to ${b.invoice_name} for your trip on ${fdate(b.trip_date)}. The invoice is issued through an external billing system, not on our website, and will arrive from that system at the email you provided.`],
          pt: ['Sua fatura foi emitida', `Olá ${b.name.split(' ')[0]}, emitimos a fatura Nº ${b.invoice_folio} em nome de ${b.invoice_name} pela sua viagem de ${fdate(b.trip_date)}. A fatura é emitida em um sistema de faturamento externo, não no nosso site, e chegará desse sistema no e-mail que você informou.`] }[L];
        if (/@/.test(to)) await send(to, `${T[0]} · N° ${b.invoice_folio}`, shellL(L, T[0], `<p style="font-size:15px;color:#333">${esc(T[1])}</p>`), process.env.NOTIFY_TO);
      } else if (body.action === 'invoice_no' && b.invoice_status === 'rechazada') {
        const T = { es: ['Sobre tu solicitud de factura', `Hola ${b.name.split(' ')[0]}, no pudimos emitir la factura del viaje del ${fdate(b.trip_date)}. Escríbenos por WhatsApp al +56 9 5016 0664 o responde este correo y lo revisamos contigo.`],
          en: ['About your invoice request', `Hi ${b.name.split(' ')[0]}, we could not issue the invoice for your trip on ${fdate(b.trip_date)}. Message us on WhatsApp at +56 9 5016 0664 or reply to this email and we will look into it.`],
          pt: ['Sobre seu pedido de fatura', `Olá ${b.name.split(' ')[0]}, não foi possível emitir a fatura da viagem de ${fdate(b.trip_date)}. Fale conosco pelo WhatsApp +56 9 5016 0664 ou responda este e-mail.`] }[L];
        if (/@/.test(b.email || '')) await send(b.email, T[0], shellL(L, T[0], `<p style="font-size:15px;color:#333">${esc(T[1])}</p>`), process.env.NOTIFY_TO);
      }
      return json(200, { ok: true });
    }

    if (['voucher_request', 'voucher_ok', 'voucher_no'].includes(body.action)) {
      const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
      if (!token) return json(401, { error: 'auth' });
      const u = await fetch(SB_URL + '/auth/v1/user', { headers: { apikey: process.env.SUPABASE_SERVICE_ROLE_KEY, Authorization: 'Bearer ' + token } });
      if (!u.ok) return json(401, { error: 'auth' });
      const user = await u.json();
      if (body.action === 'voucher_request') {
        const owner = b.user_id === user.id || (user.email && user.email_confirmed_at && user.email.toLowerCase() === String(b.email).toLowerCase());
        if (!owner || b.voucher_status !== 'solicitado') return json(403, { error: 'forbidden' });
        const inner = `<p style="font-size:15px;color:#333">${esc(b.name)} pidió un vale de rendición.</p>${tripTable(b)}
<table style="border-collapse:collapse;font-size:14px;margin-top:10px">${row('Empresa', b.voucher_company || '—')}${row('RUT', b.voucher_rut || '—')}${row('Centro de costo', b.voucher_cost_center || '—')}${b.voucher_note ? row('Comentario', b.voucher_note) : ''}</table>
<p style="margin-top:20px"><a href="${SITE}/admin.html" style="background:#e8b860;color:#000;padding:12px 18px;border-radius:8px;text-decoration:none;font-weight:700">Revisar en el panel</a></p>`;
        await send(process.env.NOTIFY_TO, `Solicitud de vale: ${b.name} · ${fdate(b.trip_date)}`, shell('Nueva solicitud de vale', inner), b.email);
        return json(200, { ok: true });
      }
      const adm = await sb(`/rest/v1/admins?user_id=eq.${user.id}&select=user_id`);
      if (!adm.length) return json(403, { error: 'not admin' });
      if (body.action === 'voucher_ok' && b.voucher_status === 'aprobado') {
        const L = lng(b), t = TX[L];
        const inner = `<p style="font-size:15px;color:#333">${esc(t.vP(b.name, fdate(b.trip_date)))}</p>
<p style="margin:20px 0"><a href="${SITE}/cuenta.html" style="background:#e8b860;color:#000;padding:12px 18px;border-radius:8px;text-decoration:none;font-weight:700">${t.vB}</a></p>
<p style="font-size:13px;color:#6b6455">${esc(t.vH)}</p>`;
        await send(b.email, `${t.vS} · ${fdate(b.trip_date)}`, shellL(L, t.vT, inner), process.env.NOTIFY_TO);
      } else if (body.action === 'voucher_no' && b.voucher_status === 'rechazado') {
        const L = lng(b), t = TX[L];
        const inner = `<p style="font-size:15px;color:#333">${esc(t.nP(b.name, fdate(b.trip_date)))}</p>`;
        await send(b.email, `${t.nS} · ${fdate(b.trip_date)}`, shellL(L, t.nT, inner), process.env.NOTIFY_TO);
      }
      return json(200, { ok: true });
    }

    return json(400, { error: 'action' });
  } catch (e) {
    console.error(e);
    return json(500, { error: 'server' });
  }
};
