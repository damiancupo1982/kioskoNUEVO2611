/*
# Fix reopen_court_session: drop nonexistent updated_at on court_sessions

1. Purpose
- court_sessions has no updated_at column; the previous version of reopen_court_session
  referenced it and would fail at runtime. This recreates the function without it.

2. Changes
- Same logic and validations as before; only the court_sessions UPDATE loses updated_at.
- court_reservations keeps its updated_at touch (that table does have the column).
*/

CREATE OR REPLACE FUNCTION public.reopen_court_session(p_session_id uuid, p_user text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_res uuid;
BEGIN
  SELECT reservation_id INTO v_res FROM court_sessions WHERE id = p_session_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'session_not_found' USING DETAIL = 'El turno que intenta reabrir no existe.';
  END IF;

  IF (SELECT sale_id FROM court_sessions WHERE id = p_session_id) IS NOT NULL THEN
    RAISE EXCEPTION 'session_already_paid' USING DETAIL = 'Este turno ya fue cobrado y no puede reabrirse.';
  END IF;

  IF (SELECT status FROM court_sessions WHERE id = p_session_id) <> 'cerrada' THEN
    RAISE EXCEPTION 'session_not_closed' USING DETAIL = 'Solo pueden reabrirse turnos cerrados sin cobrar.';
  END IF;

  IF EXISTS (SELECT 1 FROM court_sessions WHERE court = (SELECT court FROM court_sessions WHERE id = p_session_id) AND status = 'abierta' AND id <> p_session_id) THEN
    RAISE EXCEPTION 'court_already_open' USING DETAIL = 'Hay otro turno abierto en esa cancha. Ciérrelo primero para reabrir este.';
  END IF;

  UPDATE court_sessions
  SET status = 'abierta', closed_at = NULL, total = 0, closed_by = ''
  WHERE id = p_session_id;

  UPDATE court_reservations
  SET status = 'abierta', updated_at = now()
  WHERE id = v_res;

  RETURN p_session_id;
END;
$$;

REVOKE ALL ON FUNCTION public.reopen_court_session(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.reopen_court_session(uuid, text) TO anon, authenticated;
