// Black & Yellow · avisos por correo
// Variables de entorno (Netlify → Project configuration → Environment variables):
//   SUPABASE_SERVICE_ROLE_KEY  clave secreta de Supabase (nunca en el código)
//   RESEND_API_KEY             clave de Resend
//   NOTIFY_TO                  correo que recibe las reservas (ej. reservasblackyellow@gmail.com)
//   MAIL_FROM                  remitente verificado en Resend (ej. "Black & Yellow <reservas@blackyellow.cl>")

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

async function send(to, subject, html, replyTo) {
  const r = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: { Authorization: 'Bearer ' + process.env.RESEND_API_KEY, 'content-type': 'application/json' },
    body: JSON.stringify({ from: process.env.MAIL_FROM, to: [to], subject, html, ...(replyTo ? { reply_to: replyTo } : {}) })
  });
  if (!r.ok) throw new Error('resend ' + r.status + ' ' + await r.text());
}

const row = (k, v) => `<tr><td style="padding:6px 12px 6px 0;color:#8a8270">${esc(k)}</td><td style="padding:6px 0;color:#111;font-weight:600">${esc(v)}</td></tr>`;
const shell = (title, inner) => `<div style="font-family:Arial,sans-serif;max-width:560px;margin:auto;border:1px solid #e3d9bf;border-radius:12px;overflow:hidden">
<div style="background:#0b0a08;padding:18px 22px"><img src="${SITE}/logo.png" alt="Black &amp; Yellow" height="40"></div>
<div style="padding:22px"><h2 style="margin:0 0 14px;color:#111">${esc(title)}</h2>${inner}</div>
<div style="background:#f5f0e4;padding:12px 22px;font-size:12px;color:#6b6455">Black &amp; Yellow · Traslados al Aeropuerto de Santiago · ${SITE}</div></div>`;

function tripTable(b) {
  return `<table style="border-collapse:collapse;font-size:14px">
${row('Servicio', b.service)}${row('Vehículo', b.vehicle)}${b.direction ? row('Trayecto', b.direction) : ''}${b.flight ? row('N° de vuelo', b.flight) : ''}
${row('Desde', b.origin)}${row('Hacia', b.destination)}${row('Fecha', fdate(b.trip_date))}${row('Hora', b.trip_time)}
${row('Pasajeros', b.pax)}${row('Maletas', b.bags)}${row('Valor', clp(b.fare))}${b.payment ? row('Pago', b.payment) : ''}</table>`;
}

export default async (req) => {
  if (req.method !== 'POST') return json(405, { error: 'method' });
  if (!process.env.SUPABASE_SERVICE_ROLE_KEY || !process.env.RESEND_API_KEY || !process.env.MAIL_FROM) return json(200, { skipped: 'not configured' });
  let body; try { body = await req.json(); } catch { return json(400, { error: 'json' }); }
  const id = String(body.id || '');
  if (!/^[0-9a-f-]{36}$/i.test(id)) return json(400, { error: 'id' });

  try {
    const [b] = await sb(`/rest/v1/bookings?id=eq.${id}&select=*,driver:drivers(name,phone,vehicle,plate,email)`);
    if (!b) return json(404, { error: 'not found' });

    // 1) Nueva reserva → aviso al equipo (una sola vez, solo reservas recientes)
    if (body.action === 'new') {
      if (b.admin_notified || Date.now() - new Date(b.created_at).getTime() > 15 * 60 * 1000) return json(200, { ok: true, skipped: true });
      const inner = tripTable(b) + `<h3 style="margin:18px 0 6px">Cliente</h3><table style="border-collapse:collapse;font-size:14px">
${row('Nombre', b.name)}${row('Teléfono', b.phone)}${row('Correo', b.email)}${b.comments ? row('Comentarios', b.comments) : ''}</table>
<p style="margin-top:20px"><a href="${SITE}/admin.html" style="background:#e8b860;color:#000;padding:12px 18px;border-radius:8px;text-decoration:none;font-weight:700">Abrir en el panel</a></p>`;
      await send(process.env.NOTIFY_TO, `Nueva reserva: ${fdate(b.trip_date)} ${b.trip_time} · ${b.name}`, shell('Nueva reserva', inner), b.email);
      await sb(`/rest/v1/bookings?id=eq.${id}`, { method: 'PATCH', body: JSON.stringify({ admin_notified: true }), headers: { Prefer: 'return=minimal' } });
      // acuse de recibo al cliente
      const ack = `<p style="font-size:15px;color:#333">Hola ${esc(b.name)}, recibimos tu solicitud. ${b.fare ? 'Te enviaremos otro correo con los datos de tu conductor apenas quede asignado.' : 'Te responderemos con un precio fijo a la brevedad.'}</p>
<p style="font-size:13px;color:#6b6455">N° de reserva: <b>${esc(b.id.slice(0, 8).toUpperCase())}</b></p>${tripTable(b)}
<p style="font-size:13px;color:#6b6455;margin-top:18px">¿Dudas o cambios? Escríbenos por WhatsApp al +56 9 5016 0664. Atención 24/7.</p>`;
      try { await send(b.email, `Recibimos tu reserva · ${fdate(b.trip_date)} ${b.trip_time}`, shell('Recibimos tu reserva', ack), process.env.NOTIFY_TO); } catch (e) { console.error('ack', e); }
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
      if (!adm.length) return json(403, { error: 'not admin' });
      if (!b.driver) return json(400, { error: 'no driver' });
      const d = b.driver;
      const inner = `<p style="font-size:15px;color:#333">Hola ${esc(b.name)}, tu traslado está confirmado. Estos son los datos de tu conductor:</p>
<table style="border-collapse:collapse;font-size:15px;margin:10px 0 18px">${row('Conductor', d.name)}${row('Teléfono', d.phone)}${d.vehicle ? row('Vehículo', d.vehicle) : ''}${d.plate ? row('Patente', d.plate) : ''}</table>
<h3 style="margin:0 0 6px">Tu viaje</h3>${tripTable(b)}
<p style="font-size:13px;color:#6b6455;margin-top:18px">¿Dudas? Escríbenos por WhatsApp al +56 9 5016 0664. Atención 24/7.</p>`;
      await send(b.email, `Traslado confirmado · ${fdate(b.trip_date)} ${b.trip_time}`, shell('Tu traslado está confirmado', inner), process.env.NOTIFY_TO);
      await sb(`/rest/v1/bookings?id=eq.${id}`, { method: 'PATCH', body: JSON.stringify({ client_notified: true }), headers: { Prefer: 'return=minimal' } });
      // correo al conductor con los datos del pasajero
      let driverSent = false;
      if (d.email) {
        const di = `<p style="font-size:15px;color:#333">Hola ${esc(d.name)}, tienes un servicio asignado. Estos son los datos del pasajero:</p>
<table style="border-collapse:collapse;font-size:15px;margin:10px 0 18px">${row('Pasajero', b.name)}${row('Teléfono', b.phone)}${b.flight ? row('N° de vuelo', b.flight) : ''}${row('Pago', b.payment || 'No indicado')}${b.comments ? row('Comentarios', b.comments) : ''}</table>
<h3 style="margin:0 0 6px">Servicio</h3>${tripTable(b)}
<p style="font-size:13px;color:#6b6455;margin-top:18px">N° de reserva: <b>${esc(b.id.slice(0, 8).toUpperCase())}</b>. Ante cualquier cambio, comunícate con la Torre de Control.</p>`;
        try { await send(d.email, `Servicio asignado · ${fdate(b.trip_date)} ${b.trip_time} · ${b.name}`, shell('Nuevo servicio asignado', di), process.env.NOTIFY_TO); driverSent = true; } catch (e) { console.error('driver', e); }
      }
      return json(200, { ok: true, driver: driverSent });
    }

    // 3) Vales de rendición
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
        const inner = `<p style="font-size:15px;color:#333">Hola ${esc(b.name)}, tu comprobante de viaje del ${fdate(b.trip_date)} ya está disponible.</p>
<p style="margin:20px 0"><a href="${SITE}/cuenta.html" style="background:#e8b860;color:#000;padding:12px 18px;border-radius:8px;text-decoration:none;font-weight:700">Descargar en Mi cuenta</a></p>
<p style="font-size:13px;color:#6b6455">Ingresa a Mi cuenta, busca el viaje en "Mis viajes" y toca "Descargar vale".</p>`;
        await send(b.email, `Tu vale de rendición está listo · ${fdate(b.trip_date)}`, shell('Tu vale está listo', inner), process.env.NOTIFY_TO);
      } else if (body.action === 'voucher_no' && b.voucher_status === 'rechazado') {
        const inner = `<p style="font-size:15px;color:#333">Hola ${esc(b.name)}, no pudimos emitir el vale del viaje del ${fdate(b.trip_date)}. Escríbenos por WhatsApp al +56 9 5016 0664 o responde este correo y lo revisamos contigo.</p>`;
        await send(b.email, `Sobre tu solicitud de vale · ${fdate(b.trip_date)}`, shell('Solicitud de vale', inner), process.env.NOTIFY_TO);
      }
      return json(200, { ok: true });
    }

    return json(400, { error: 'action' });
  } catch (e) {
    console.error(e);
    return json(500, { error: 'server' });
  }
};
