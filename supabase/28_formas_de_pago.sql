-- 28) Quita la restricción antigua que solo aceptaba "Efectivo" y "Tarjeta a bordo".
-- Bloqueaba "Paga B&Y", "Cortesía B&Y", "Webpay (pendiente)" y "Factura mensual (empresa)".
-- Las reservas de la web siguen controladas por el disparador de seguridad (SQL 13/21).
alter table public.bookings drop constraint if exists bookings_payment_check;
