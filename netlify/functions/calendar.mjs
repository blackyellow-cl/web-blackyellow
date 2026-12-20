// Black & Yellow · datos para Google Calendar (lo consulta un script de Google cada 10 minutos)
// y alerta de reservas sin conductor a menos de 3 horas del viaje.
// Clave de acceso: tabla app_secrets (name = 'calendar_token') en Supabase, nunca en el código.

const SB_URL = 'https://xgbqatipekvydhgsvezu.supabase.co';
const SITE = 'https://blackyellow.cl';
const json = (status, body) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const fdate = d => { const [y, m, dd] = String(d).split('-'); return `${dd}-${m}-${y}`; };

async function sb(path, opts = {}) {
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  const r = await fetch(SB_URL + path, { ...opts, headers: { apikey: key, ...(key.startsWith('eyJ') ? { Authorization: 'Bearer ' + key } : {}), 'content-type': 'application/json', ...(opts.headers || {}) } });
  if (!r.ok) throw new Error('supabase ' + r.status + ' ' + await r.text());
  return r.status === 204 ? null : r.json();
}
// fecha y hora actual en Santiago como "YYYY-MM-DDTHH:MM"
const scl = ms => { const p = Object.fromEntries(new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Santiago', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).formatToParts(new Date(ms)).map(x => [x.type, x.value])); return `${p.year}-${p.month}-${p.day}T${p.hour}:${p.minute}`; };
const at = b => `${b.trip_date}T${String(b.trip_time).slice(0, 5).padStart(5, '0')}`;

export default async (req) => {
  const k = new URL(req.url).searchParams.get('k') || '';
  if (!process.env.SUPABASE_SERVICE_ROLE_KEY || k.length < 20) return json(401, { error: 'auth' });
  try {
    const [s] = await sb(`/rest/v1/app_secrets?name=eq.calendar_token&select=value`);
    if (!s || s.value !== k) return json(401, { error: 'auth' });

    const now = Date.now(), today = scl(now).slice(0, 10), from = scl(now - 2 * 86400000).slice(0, 10);
    const rows = await sb(`/rest/v1/bookings?trip_date=gte.${from}&select=id,status,service,vehicle,direction,flight,origin,destination,trip_date,trip_time,pax,bags,fare,payment,comments,name,phone,unassigned_alert,driver:drivers(name,phone,vehicle,plate)&order=trip_date,trip_time&limit=1000`);

    // Alerta: reservas pendientes (sin conductor) que salen dentro de las próximas 3 horas
    const nowS = scl(now), limS = scl(now + 3 * 3600000);
    const late = rows.filter(b => b.status === 'pendiente' && !b.unassigned_alert && at(b) >= nowS && at(b) <= limS);
    let alerted = 0;
    if (late.length && process.env.RESEND_API_KEY && process.env.MAIL_FROM && process.env.NOTIFY_TO) {
      for (const b of late) {
        const html = `<div style="font-family:Arial,sans-serif;max-width:560px;margin:auto;border:2px solid #eb5a5a;border-radius:12px;padding:20px">
<h2 style="margin:0 0 10px;color:#b42318">⚠️ Reserva sin conductor</h2>
<p style="font-size:15px">El viaje sale el <b>${fdate(b.trip_date)} a las ${esc(b.trip_time)}</b> (en menos de 3 horas) y todavía no tiene conductor asignado.</p>
<p style="font-size:14px;line-height:1.6">Pasajero: <b>${esc(b.name)}</b> · ${esc(b.phone)}<br>Desde: ${esc(b.origin)}<br>Hacia: ${esc(b.destination)}<br>${esc(b.service)} · ${esc(b.vehicle)} · ${esc(b.pax)} pax${b.flight ? ' · Vuelo ' + esc(b.flight) : ''}</p>
<p style="margin-top:18px"><a href="${SITE}/admin.html" style="background:#e8b860;color:#000;padding:12px 18px;border-radius:8px;text-decoration:none;font-weight:700">Asignar conductor ahora</a></p></div>`;
        const r = await fetch('https://api.resend.com/emails', { method: 'POST', headers: { Authorization: 'Bearer ' + process.env.RESEND_API_KEY, 'content-type': 'application/json' },
          body: JSON.stringify({ from: process.env.MAIL_FROM, to: [process.env.NOTIFY_TO], subject: `⚠️ Sin conductor: ${b.trip_time} · ${b.name}`, html }) });
        if (r.ok) { await sb(`/rest/v1/bookings?id=eq.${b.id}`, { method: 'PATCH', body: JSON.stringify({ unassigned_alert: true }), headers: { Prefer: 'return=minimal' } }); alerted++; }
      }
    }

    const trips = rows.filter(b => b.trip_date >= from).map(({ unassigned_alert, ...b }) => ({ ...b, ref: b.id.slice(0, 8).toUpperCase() }));
    return json(200, { ok: true, today, alerted, trips });
  } catch (e) { console.error(e); return json(500, { error: 'server' }); }
};
