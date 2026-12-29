// Black & Yellow · cierre de mes e informe de comisiones en PDF por conductor
import { PDFDocument, StandardFonts, rgb } from 'pdf-lib';

export const SB_URL = 'https://xgbqatipekvydhgsvezu.supabase.co';
export const SITE = 'https://blackyellow.cl';
export const RATE = 0.13;
const MES = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
export const money = n => '$' + Math.round(n || 0).toLocaleString('es-CL');
const fdate = d => { const [y, m, dd] = String(d).split('-'); return `${dd}-${m}-${y}`; };
export const paidByBY = b => /online|paga b&y|transferencia|cortes|factura mensual/i.test(b.payment || '');

export async function sb(path, opts = {}) {
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  const r = await fetch(SB_URL + path, { ...opts, headers: { apikey: key, ...(key.startsWith('eyJ') ? { Authorization: 'Bearer ' + key } : {}), 'content-type': 'application/json', ...(opts.headers || {}) } });
  if (!r.ok) throw new Error('supabase ' + r.status + ' ' + await r.text());
  const t = await r.text();
  return t ? JSON.parse(t) : null;
}

export async function sendMail(to, subject, html, attachments = [], replyTo) {
  for (let t = 0; t < 3; t++) {
    const r = await fetch('https://api.resend.com/emails', {
      method: 'POST', headers: { Authorization: 'Bearer ' + process.env.RESEND_API_KEY, 'content-type': 'application/json' },
      body: JSON.stringify({ from: process.env.MAIL_FROM, to: Array.isArray(to) ? to : [to], subject, html, ...(replyTo ? { reply_to: replyTo } : {}), ...(attachments.length ? { attachments } : {}) })
    });
    if (r.ok) return;
    if (r.status !== 429) throw new Error('resend ' + r.status + ' ' + await r.text());
    await new Promise(x => setTimeout(x, 1500));
  }
  throw new Error('resend 429');
}

// Mes "YYYY-MM" -> [primer día, primer día del mes siguiente], nombre legible y último día
export function monthInfo(month) {
  const [y, m] = month.split('-').map(Number);
  const next = m === 12 ? `${y + 1}-01-01` : `${y}-${String(m + 1).padStart(2, '0')}-01`;
  const last = new Date(Date.UTC(y, m, 0)).getUTCDate();
  return { from: `${month}-01`, to: next, label: `${MES[m - 1]} ${y}`, period: `01-${String(m).padStart(2, '0')}-${y} al ${last}-${String(m).padStart(2, '0')}-${y}` };
}

// Fecha y hora actual en Santiago
export function nowScl(ms = Date.now()) {
  const p = Object.fromEntries(new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Santiago', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).formatToParts(new Date(ms)).map(x => [x.type, x.value]));
  return { date: `${p.year}-${p.month}-${p.day}`, hour: +p.hour, minute: +p.minute, y: +p.year, m: +p.month, d: +p.day };
}

// Servicios que cuentan para la comisión: realizados, más los "pasajero no se presentó" que B&Y cobró
export async function monthTrips(month, driverId) {
  const { from, to } = monthInfo(month);
  const q = sel => sb(`/rest/v1/bookings?trip_date=gte.${from}&trip_date=lt.${to}&driver_id=${driverId ? 'eq.' + driverId : 'not.is.null'}&or=(status.eq.realizada,trip_state.eq.no_show)&select=${sel}&order=trip_date,trip_time&limit=5000`);
  let rows; try { rows = await q('id,driver_id,trip_date,trip_time,name,origin,destination,fare,payment,status,trip_state,company_id,no_commission,no_commission_reason'); }
  catch (e) { rows = await q('id,driver_id,trip_date,trip_time,name,origin,destination,fare,payment,status,trip_state,company_id'); } // antes del SQL 31
  return rows.filter(b => b.status === 'realizada' || (b.trip_state === 'no_show' && paidByBY(b)));
}

export function summarize(trips) {
  const total = trips.reduce((s, b) => s + (b.fare || 0), 0);
  const by = trips.filter(paidByBY).reduce((s, b) => s + (b.fare || 0), 0);
  const free = trips.filter(b => b.no_commission).reduce((s, b) => s + (b.fare || 0), 0);
  const commission = Math.round((total - free) * RATE);
  return { n: trips.length, total, onBoard: total - by, byBY: by, free, commission, net: total - commission };
}

let LOGO = null;
async function logoBytes() {
  if (LOGO !== null) return LOGO;
  try { const r = await fetch(SITE + '/logo.png'); LOGO = r.ok ? new Uint8Array(await r.arrayBuffer()) : false; } catch { LOGO = false; }
  return LOGO;
}

// Texto seguro para la fuente estándar (WinAnsi): reemplaza lo que no se puede dibujar
const safe = s => String(s ?? '').replace(/[→➜]/g, '>').replace(/[“”]/g, '"').replace(/[‘’]/g, "'").replace(/[–—]/g, '-').replace(/[^\x20-\x7E\xA0-\xFF·•€]/g, '');

export async function buildPdf(driver, month, trips, issuedAt = new Date()) {
  const doc = await PDFDocument.create();
  const F = await doc.embedFont(StandardFonts.Helvetica), B = await doc.embedFont(StandardFonts.HelveticaBold);
  const info = monthInfo(month), S = summarize(trips);
  doc.setTitle(`Informe de comisiones ${info.label} - ${driver.name}`); doc.setAuthor('Black & Yellow'); doc.setCreator('blackyellow.cl');
  const W = 595.28, H = 841.89, M = 40;
  const ink = rgb(0.08, 0.08, 0.08), dim = rgb(0.42, 0.40, 0.35), gold = rgb(0.91, 0.72, 0.38), line = rgb(0.87, 0.84, 0.76), band = rgb(0.04, 0.04, 0.03), soft = rgb(0.98, 0.96, 0.92);
  let logo = null; const lb = await logoBytes(); if (lb) { try { logo = await doc.embedPng(lb); } catch { logo = null; } }
  const pages = [];
  const fit = (t, f, sz, w) => { t = safe(t); if (f.widthOfTextAtSize(t, sz) <= w) return t; while (t.length && f.widthOfTextAtSize(t + '…', sz) > w) t = t.slice(0, -1); return t + '…'; };
  const wrap = (t, f, sz, w, max = 2) => { const words = safe(t).split(/\s+/); const out = []; let cur = '';
    for (const wd of words) { const tryS = cur ? cur + ' ' + wd : wd; if (f.widthOfTextAtSize(tryS, sz) <= w) cur = tryS; else { if (cur) out.push(cur); cur = wd; } }
    if (cur) out.push(cur); if (out.length > max) { out.length = max; out[max - 1] = fit(out[max - 1] + ' …', f, sz, w); } return out.map(l => fit(l, f, sz, w)); };
  const header = pg => {
    pg.drawRectangle({ x: 0, y: H - 78, width: W, height: 78, color: band });
    if (logo) { const h = 34, w = logo.width * h / logo.height; pg.drawImage(logo, { x: M, y: H - 56, width: w, height: h }); }
    else pg.drawText('BLACK & YELLOW', { x: M, y: H - 46, size: 18, font: B, color: gold });
    const t1 = 'Informe de comisiones', t2 = 'Cierre de ' + info.label;
    pg.drawText(t1, { x: W - M - B.widthOfTextAtSize(t1, 14), y: H - 38, size: 14, font: B, color: rgb(1, 1, 1) });
    pg.drawText(t2, { x: W - M - F.widthOfTextAtSize(t2, 10), y: H - 54, size: 10, font: F, color: gold });
  };
  const newPage = () => { const pg = doc.addPage([W, H]); header(pg); pages.push(pg); return pg; };
  let pg = newPage(), y = H - 110;

  // Datos del conductor
  pg.drawText('Datos del conductor', { x: M, y, size: 12, font: B, color: ink }); y -= 8;
  pg.drawRectangle({ x: M, y: y - 74, width: W - 2 * M, height: 74, color: soft, borderColor: line, borderWidth: 1 });
  const kv = (k, v, x, yy) => { pg.drawText(k, { x, y: yy, size: 8, font: F, color: dim }); pg.drawText(fit(v || '-', B, 10, 235), { x, y: yy - 12, size: 10, font: B, color: ink }); };
  const iss = nowScl(issuedAt.getTime());
  kv('Nombre', driver.name, M + 12, y - 16); kv('Período', info.period, M + 270, y - 16);
  kv('Vehículo', [driver.vehicle_type || 'Sedán', driver.vehicle, driver.plate].filter(Boolean).join(' · '), M + 12, y - 46);
  kv('Contacto', [driver.phone, driver.email].filter(Boolean).join(' · '), M + 270, y - 46);
  y -= 92;
  const issT = `Emitido el ${fdate(iss.date)} a las ${String(iss.hour).padStart(2, '0')}:${String(iss.minute).padStart(2, '0')} (hora de Santiago)`;
  pg.drawText(issT, { x: M, y: y + 6, size: 8, font: F, color: dim }); y -= 16;

  // Tabla de servicios
  const cols = [{ k: '#', w: 22 }, { k: 'Fecha', w: 58 }, { k: 'Pasajero', w: 96 }, { k: 'Origen', w: 128 }, { k: 'Destino', w: 128 }, { k: 'Valor', w: 83, r: true }];
  const tableHead = () => { pg.drawText('Servicios realizados', { x: M, y: y - 6, size: 12, font: B, color: ink }); y -= 22;
    pg.drawRectangle({ x: M, y: y - 6, width: W - 2 * M, height: 20, color: band });
    let x = M + 6; cols.forEach(c => { pg.drawText(c.k, { x: c.r ? x + c.w - 12 - B.widthOfTextAtSize(c.k, 8.5) : x, y: y, size: 8.5, font: B, color: gold }); x += c.w; }); y -= 22; };
  tableHead();
  if (!trips.length) { pg.drawText('Sin servicios realizados en el período.', { x: M + 6, y, size: 10, font: F, color: dim }); y -= 20; }
  trips.forEach((b, i) => {
    const cells = [String(i + 1), [fdate(b.trip_date), String(b.trip_time || '').slice(0, 5)], wrap(b.name, F, 8.5, 90), wrap(b.origin, F, 8.5, 122), wrap(b.destination, F, 8.5, 122), [money(b.fare) + (paidByBY(b) ? ' *' : '')]];
    const lines = Math.max(...cells.map(c => Array.isArray(c) ? c.length : 1)), rh = 6 + lines * 11;
    if (y - rh < 120) { pg = newPage(); y = H - 110; tableHead(); }
    if (i % 2) pg.drawRectangle({ x: M, y: y - rh + 9, width: W - 2 * M, height: rh, color: soft });
    let x = M + 6;
    cells.forEach((c, ci) => { const arr = Array.isArray(c) ? c : [c], col = cols[ci];
      arr.forEach((t, li) => { const f = ci === 5 ? B : F, sz = ci === 1 && li ? 7.5 : 8.5; pg.drawText(t, { x: col.r ? x + col.w - 12 - f.widthOfTextAtSize(t, sz) : x, y: y - li * 11, size: sz, font: f, color: ci === 1 && li ? dim : ink }); });
      x += col.w; });
    y -= rh;
    pg.drawLine({ start: { x: M, y: y + 8 }, end: { x: W - M, y: y + 8 }, thickness: 0.5, color: line });
  });

  // Apartado "Servicios sin comisión": solo aparece si hay alguno
  const freeT = trips.filter(b => b.no_commission);
  if (freeT.length) {
    if (y < 140 + freeT.length * 16) { pg = newPage(); y = H - 110; }
    y -= 14;
    pg.drawText('Servicios sin comisión', { x: M, y, size: 12, font: B, color: ink }); y -= 14;
    pg.drawText('Black & Yellow no cobra el ' + Math.round(RATE * 100) + '% sobre estos servicios.', { x: M, y, size: 8.5, font: F, color: dim }); y -= 16;
    freeT.forEach(b => {
      const left = fdate(b.trip_date) + ' · ' + (b.name || '') + (b.no_commission_reason ? ' · ' + b.no_commission_reason : ''), v = money(b.fare);
      pg.drawText(fit(left, F, 9, W - 2 * M - 110), { x: M + 6, y, size: 9, font: F, color: ink });
      pg.drawText(v, { x: W - M - 6 - B.widthOfTextAtSize(v, 9), y, size: 9, font: B, color: ink }); y -= 15;
    });
    y -= 4;
  }

  // Resumen y desglose
  if (y < 250) { pg = newPage(); y = H - 110; }
  y -= 14;
  pg.drawText('Resumen y desglose de la comisión', { x: M, y, size: 12, font: B, color: ink }); y -= 12;
  const bx = W - M - 300, rows = [
    ['Servicios realizados', String(S.n)],
    ['Cobrado a bordo por el conductor (efectivo o tarjeta)', money(S.onBoard)],
    ['Pagado a través de Black & Yellow (web, transferencia, empresas, cortesía) *', money(S.byBY)],
    ['Total de servicios del mes', money(S.total)],
  ];
  if (S.free) rows.splice(3, 0, ['Servicios sin comisión (no suman al ' + Math.round(RATE * 100) + '%)', money(S.free)]);
  pg.drawRectangle({ x: M, y: y - (rows.length * 20 + 64), width: W - 2 * M, height: rows.length * 20 + 64, borderColor: line, borderWidth: 1 });
  let yy = y - 18;
  const TI = rows.length - 1;
  rows.forEach(([k, v], i) => { pg.drawText(fit(k, i === TI ? B : F, 9.5, 400), { x: M + 12, y: yy, size: 9.5, font: i === TI ? B : F, color: ink }); pg.drawText(v, { x: W - M - 12 - (i === TI ? B : F).widthOfTextAtSize(v, 10), y: yy, size: 10, font: i === TI ? B : F, color: ink }); yy -= 20; });
  pg.drawRectangle({ x: M, y: yy - 10, width: W - 2 * M, height: 26, color: band });
  const ck = `Comisión Black & Yellow (${Math.round(RATE * 100)}% ${S.free ? 'de los servicios con comisión' : 'del total'})`, cv = money(S.commission);
  pg.drawText(ck, { x: M + 12, y: yy - 1, size: 11, font: B, color: rgb(1, 1, 1) });
  pg.drawText(cv, { x: W - M - 12 - B.widthOfTextAtSize(cv, 13), y: yy - 2, size: 13, font: B, color: gold });
  yy -= 30;
  const nk = 'Neto para el conductor (total menos comisión)', nv = money(S.net);
  pg.drawText(nk, { x: M + 12, y: yy, size: 9.5, font: F, color: dim }); pg.drawText(nv, { x: W - M - 12 - B.widthOfTextAtSize(nv, 10), y: yy, size: 10, font: B, color: ink });
  y = yy - 26;
  const notes = ['* Servicios pagados a Black & Yellow: se pagan al conductor cada semana (lunes a domingo) y la comisión del mes se descuenta en este cierre.',
    'La comisión se calcula sobre el valor total de cada servicio, TAG incluido. Si ves algún error, escríbenos antes de 5 días hábiles.'];
  notes.forEach(n => wrap(n, F, 8, W - 2 * M, 3).forEach(l => { pg.drawText(l, { x: M, y, size: 8, font: F, color: dim }); y -= 11; }));

  // Pie de página en todas las hojas
  pages.forEach((p, i) => {
    p.drawLine({ start: { x: M, y: 44 }, end: { x: W - M, y: 44 }, thickness: 0.5, color: line });
    p.drawText('Transportes Black & Yellow SpA · RUT 77.185.998-4 · blackyellow.cl', { x: M, y: 30, size: 8, font: F, color: dim });
    const pn = `Página ${i + 1} de ${pages.length}`; p.drawText(pn, { x: W - M - F.widthOfTextAtSize(pn, 8), y: 30, size: 8, font: F, color: dim });
  });
  return await doc.save();
}

export const pdfName = (driver, month) => `Comisiones ${monthInfo(month).label} - ${safe(driver.name).replace(/[^A-Za-z0-9ÁÉÍÓÚÑáéíóúñ ]/g, '').trim()}.pdf`;
const b64 = u8 => Buffer.from(u8).toString('base64');

function mailHtml(driver, month, S) {
  const info = monthInfo(month), r = (k, v, bold) => `<tr><td style="padding:6px 12px 6px 0;color:#6b6455">${esc(k)}</td><td style="padding:6px 0;text-align:right;color:#111;${bold ? 'font-weight:700' : ''}">${esc(v)}</td></tr>`;
  return `<div style="font-family:Arial,sans-serif;max-width:560px;margin:auto;border:1px solid #e3d9bf;border-radius:12px;overflow:hidden">
<div style="background:#0b0a08;padding:18px 22px"><img src="${SITE}/logo.png" alt="Black &amp; Yellow" height="40"></div>
<div style="padding:22px"><h2 style="margin:0 0 10px;color:#111">Cierre de ${esc(info.label)}</h2>
<p style="color:#333">Hola ${esc(String(driver.name).split(' ')[0])}, te enviamos el informe de comisiones del mes con el detalle de tus servicios realizados (adjunto en PDF).</p>
<table style="border-collapse:collapse;font-size:14px;width:100%">${r('Servicios realizados', S.n)}${r('Total de servicios', money(S.total))}${r('Comisión Black & Yellow (13%)', money(S.commission), true)}${r('Neto para ti', money(S.net))}</table>
<p style="color:#6b6455;font-size:13px">Si ves algún error, respóndenos este correo antes de 5 días hábiles.</p></div>
<div style="background:#f5f0e4;padding:12px 22px;font-size:12px;color:#6b6455">Black &amp; Yellow · ${SITE}</div></div>`;
}

// Cierra el mes: un PDF por conductor con servicios, se lo envía y deja registro.
// force = reenviar aunque ya se haya enviado. onlyDriver = un solo conductor.
export async function closeMonth(month, { force = false, onlyDriver = null, adminCopy = true } = {}) {
  const trips = await monthTrips(month, onlyDriver);
  const ids = [...new Set(trips.map(b => b.driver_id))];
  if (!ids.length) return { month, drivers: 0, sent: 0, skipped: 0, noEmail: [] };
  const drivers = await sb(`/rest/v1/drivers?id=in.(${ids.join(',')})&select=id,name,phone,email,vehicle,plate,vehicle_type`);
  let done = [];
  try { done = (await sb(`/rest/v1/month_closures?month=eq.${month}&select=driver_id`)).map(x => x.driver_id); } catch (e) { console.error('closures', e); }
  const res = { month, drivers: drivers.length, sent: 0, skipped: 0, noEmail: [], files: [] };
  for (const d of drivers) {
    if (!force && done.includes(d.id)) { res.skipped++; continue; }
    const mine = trips.filter(b => b.driver_id === d.id), S = summarize(mine);
    const pdf = await buildPdf(d, month, mine), name = pdfName(d, month), att = { filename: name, content: b64(pdf) };
    res.files.push({ att, d, S });
    let emailed = false;
    if (/@/.test(d.email || '')) { try { await sendMail(d.email, `Cierre de ${monthInfo(month).label} · Informe de comisiones`, mailHtml(d, month, S), [att], process.env.NOTIFY_TO); emailed = true; res.sent++; } catch (e) { console.error('mail driver', d.id, e); } }
    else res.noEmail.push(d.name);
    try { await sb('/rest/v1/month_closures?on_conflict=month,driver_id', { method: 'POST', headers: { Prefer: 'resolution=merge-duplicates,return=minimal' }, body: JSON.stringify({ month, driver_id: d.id, trips: S.n, total: S.total, commission: S.commission, emailed, sent_at: new Date().toISOString() }) }); } catch (e) { console.error('record', e); }
  }
  if (adminCopy && res.files.length) {
    const tot = res.files.reduce((a, f) => ({ n: a.n + f.S.n, t: a.t + f.S.total, c: a.c + f.S.commission }), { n: 0, t: 0, c: 0 });
    const list = res.files.map(f => `<tr><td style="padding:6px 10px 6px 0">${esc(f.d.name)}</td><td style="padding:6px 10px;text-align:right">${f.S.n}</td><td style="padding:6px 10px;text-align:right">${money(f.S.total)}</td><td style="padding:6px 0;text-align:right;font-weight:700">${money(f.S.commission)}</td></tr>`).join('');
    const html = `<div style="font-family:Arial,sans-serif;max-width:620px;margin:auto"><h2>Cierre de ${esc(monthInfo(month).label)}</h2>
<p>Se enviaron ${res.sent} informes de comisiones${res.noEmail.length ? `. Sin correo (envíalos tú): <b>${esc(res.noEmail.join(', '))}</b>` : ''}. Van todos adjuntos.</p>
<table style="border-collapse:collapse;font-size:14px;width:100%"><tr style="color:#8a8270"><th style="text-align:left">Conductor</th><th style="text-align:right">Servicios</th><th style="text-align:right">Total</th><th style="text-align:right">Comisión 13%</th></tr>${list}
<tr style="border-top:1px solid #ccc;font-weight:700"><td style="padding:8px 0">Total</td><td style="text-align:right">${tot.n}</td><td style="text-align:right">${money(tot.t)}</td><td style="text-align:right">${money(tot.c)}</td></tr></table></div>`;
    const to = [...new Set([process.env.NOTIFY_TO, 'contactoblackyellow@gmail.com'].filter(Boolean))];
    try { await sendMail(to, `Cierre de ${monthInfo(month).label}: ${res.files.length} informes de comisiones`, html, res.files.map(f => f.att)); } catch (e) { console.error('mail admin', e); }
  }
  delete res.files;
  return res;
}
