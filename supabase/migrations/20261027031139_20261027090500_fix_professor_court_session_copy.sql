/*
# Copiar profesor al turno de cancha

1. Cambios
- Reemplaza la función existente de apertura manteniendo su firma pública.
- Conserva las validaciones de cancha, jugadores, reserva disponible y superposición.
- Copia event_type, professor_id y professor_name desde la reserva al turno recién abierto.

2. Seguridad
- Mantiene SECURITY DEFINER con search_path seguro.
- Conserva ejecución únicamente para anon y authenticated, que son los roles del frontend actual.

3. Compatibilidad
- No cambia parámetros ni elimina la función usada por Reservas.
*/

CREATE OR REPLACE FUNCTION public.open_court_session(
  p_court smallint, p_reservation_id uuid, p_players jsonb,
  p_titular_name text, p_titular_lot text, p_titular_socio_id uuid, p_user text
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_res public.court_reservations%ROWTYPE;
  v_now timestamp := now() AT TIME ZONE 'America/Argentina/Buenos_Aires';
  v_busy text;
BEGIN
  IF btrim(coalesce(p_titular_name,'')) = '' THEN RAISE EXCEPTION 'titular_required'; END IF;
  IF jsonb_typeof(p_players) <> 'array' OR jsonb_array_length(p_players) NOT BETWEEN 1 AND 4 THEN RAISE EXCEPTION 'invalid_players'; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('court_agenda'), p_court);
  IF EXISTS (SELECT 1 FROM public.court_sessions WHERE court = p_court AND status = 'abierta') THEN RAISE EXCEPTION 'court_already_open'; END IF;

  IF p_reservation_id IS NOT NULL THEN
    SELECT * INTO v_res FROM public.court_reservations WHERE id = p_reservation_id AND status = 'reservada' AND event_type = 'reserva' FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'reservation_not_available'; END IF;
  END IF;

  SELECT to_char(r.reservation_date + r.start_time, 'HH24:MI') || '-' || to_char(r.reservation_date + r.end_time, 'HH24:MI') INTO v_busy
  FROM public.court_reservations r
  WHERE r.court = p_court AND r.status = 'reservada' AND r.id IS DISTINCT FROM p_reservation_id
    AND (r.reservation_date + r.start_time) <= v_now AND (r.reservation_date + r.end_time) > v_now LIMIT 1;
  IF v_busy IS NOT NULL THEN RAISE EXCEPTION 'court_busy:%', v_busy; END IF;

  INSERT INTO public.court_sessions(court, reservation_id, players, titular_name, titular_lot, titular_socio_id, opened_by, event_type, professor_id, professor_name)
  VALUES (p_court, p_reservation_id, p_players, btrim(p_titular_name), btrim(coalesce(p_titular_lot,'')), p_titular_socio_id, coalesce(p_user,''), coalesce(v_res.event_type, 'reserva'), v_res.professor_id, coalesce(v_res.professor, ''))
  RETURNING id INTO v_id;

  IF p_reservation_id IS NOT NULL THEN
    UPDATE public.court_reservations SET status = 'abierta', session_id = v_id, updated_at = now() WHERE id = p_reservation_id;
  END IF;
  PERFORM public.sync_court_guest_charge(v_id);
  RETURN v_id;
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'court_already_open';
END;
$$;

REVOKE ALL ON FUNCTION public.open_court_session(smallint, uuid, jsonb, text, text, uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.open_court_session(smallint, uuid, jsonb, text, text, uuid, text) TO anon, authenticated;
