// Black & Yellow · cierre automático de mes (función programada de Netlify)
// Corre todos los días a las 03:45 UTC = 00:45 en Santiago en horario de verano (23:45 en invierno).
// Solo actúa cuando el mes recién terminó (o está por terminar): envía a cada conductor su
// informe de comisiones en PDF y una copia de todos al equipo. No reenvía si ya se envió.
import { closeMonth, nowScl } from '../lib/comisiones.mjs';

export default async () => {
  if (!process.env.SUPABASE_SERVICE_ROLE_KEY || !process.env.RESEND_API_KEY || !process.env.MAIL_FROM) return new Response('not configured');
  const n = nowScl(), tomorrow = nowScl(Date.now() + 24 * 3600 * 1000);
  let month = null;
  if (n.d === 1 && n.hour < 6) { const y = n.m === 1 ? n.y - 1 : n.y, m = n.m === 1 ? 12 : n.m - 1; month = `${y}-${String(m).padStart(2, '0')}`; }
  else if (tomorrow.d === 1 && n.hour >= 23) month = `${n.y}-${String(n.m).padStart(2, '0')}`;
  if (!month) return new Response('no es cierre de mes');
  const r = await closeMonth(month);
  console.log('cierre', JSON.stringify(r));
  return new Response(JSON.stringify(r), { headers: { 'content-type': 'application/json' } });
};

export const config = { schedule: '45 3 * * *' };
