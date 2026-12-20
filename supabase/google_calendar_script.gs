// Black & Yellow · Reservas en Google Calendar (cuenta reservasblackyellow@gmail.com)
// Se ejecuta cada 10 minutos: crea, actualiza o borra eventos según el panel de reservas.
// Cada evento avisa 3 horas antes (notificación en el teléfono y en el computador).

const URL_DATOS = 'https://blackyellow.cl/.netlify/functions/calendar?k=PEGAR_CLAVE_AQUI';
const MINUTOS_AVISO = 180;      // 3 horas antes
const DURACION_MIN = 60;        // duración del evento en el calendario

function sincronizar() {
  const res = UrlFetchApp.fetch(URL_DATOS, { muteHttpExceptions: true });
  if (res.getResponseCode() !== 200) throw new Error('Respuesta ' + res.getResponseCode() + ': ' + res.getContentText());
  const datos = JSON.parse(res.getContentText());
  const cal = CalendarApp.getDefaultCalendar();
  const props = PropertiesService.getScriptProperties();
  const guardado = props.getProperties();

  datos.trips.forEach(function (b) {
    const claveEv = 'ev_' + b.id, claveH = 'h_' + b.id;
    let ev = null;
    if (guardado[claveEv]) { try { ev = cal.getEventById(guardado[claveEv]); } catch (e) { ev = null; } }

    if (b.status === 'cancelada') {
      if (ev) { try { ev.deleteEvent(); } catch (e) {} }
      props.deleteProperty(claveEv); props.deleteProperty(claveH);
      return;
    }

    const sinConductor = !b.driver;
    const corto = function (a) { const m = String(a).match(/Aeropuerto SCL\s*·\s*Terminal\s+(\w+)/i); return m ? 'SCL ' + m[1] : String(a).split(',')[0]; };
    const titulo = (b.status === 'realizada' ? '✔ ' : sinConductor ? '⚠️ SIN CONDUCTOR · ' : '🚖 ') +
      b.trip_time + ' ' + b.name + ' · ' + b.vehicle + ' · ' + corto(b.origin) + ' → ' + corto(b.destination);
    const desc = [
      'Estado: ' + b.status + ' · N° ' + b.ref,
      'Pasajero: ' + b.name + ' · ' + b.phone,
      'Desde: ' + b.origin, 'Hacia: ' + b.destination,
      b.service + ' · ' + b.vehicle + ' · ' + b.pax + ' pax · ' + b.bags + ' maletas' + (b.flight ? ' · Vuelo ' + b.flight : ''),
      'Pago: ' + (b.payment || 'no indicado') + (b.fare ? ' · $' + Number(b.fare).toLocaleString('es-CL') : ''),
      b.driver ? 'Conductor: ' + b.driver.name + ' · ' + b.driver.phone + ' · ' + (b.driver.vehicle || '') + ' ' + (b.driver.plate || '') : 'Conductor: SIN ASIGNAR',
      b.comments ? 'Comentarios: ' + b.comments : '',
      'Panel: https://blackyellow.cl/admin.html'
    ].filter(String).join('\n');

    const inicio = Utilities.parseDate(b.trip_date + ' ' + String(b.trip_time).slice(0, 5), 'America/Santiago', 'yyyy-MM-dd HH:mm');
    const fin = new Date(inicio.getTime() + DURACION_MIN * 60000);
    const huella = [titulo, desc, inicio.getTime()].join('|');
    if (ev && guardado[claveH] === huella) return;   // sin cambios

    if (!ev) {
      ev = cal.createEvent(titulo, inicio, fin, { description: desc, location: b.origin });
      props.setProperty(claveEv, ev.getId());
    } else {
      ev.setTitle(titulo); ev.setTime(inicio, fin); ev.setDescription(desc); ev.setLocation(b.origin);
    }
    ev.removeAllReminders();
    if (b.status !== 'realizada') ev.addPopupReminder(MINUTOS_AVISO);
    ev.setColor(sinConductor ? CalendarApp.EventColor.RED : b.status === 'realizada' ? CalendarApp.EventColor.GRAY : CalendarApp.EventColor.YELLOW);
    props.setProperty(claveH, huella);
  });
}

// Ejecuta esta función UNA vez para dejarlo funcionando cada 10 minutos.
function activar() {
  ScriptApp.getProjectTriggers().forEach(function (t) { ScriptApp.deleteTrigger(t); });
  ScriptApp.newTrigger('sincronizar').timeBased().everyMinutes(10).create();
  sincronizar();
}
