/*
# Reopen an uncollected closed court session

1. Purpose
- Today, a court/class turn that was closed without charging (sale_id IS NULL) can never be collected:
  selling it afterwards fails because the sale trigger requires the session to be 'abierta'.
- Classes must be sold from the reservations module (in the moment or after the fact), so this
  migration adds a safe way to reopen ONLY sessions that were closed with no sale attached.

2. New function
- `reopen_court_session(p_session_id uuid, p_user text) RETURNS uuid` (SECURITY DEFINER,
  search_path pinned to public, pg_temp):
  - Loads the session FOR UPDATE.
  - Raises 'session_not_found' if it does not exist.
  - Raises 'session_already_paid' if it already has a sale (never touches charged turns).
  - Raises 'session_not_closed' if it is still open or cancelled.
  - Raises 'court_already_open' if another session is currently open on the same court
    (unique index uq_court_open_session would reject it).
  - Reopens: status='abierta', closed_at=NULL, total=0, closed_by=''.
  - If it has a reservation, sets the reservation back to status='abierta' so the agenda
    shows it as an in-play class again (collection state indicators preserved).
  - Returns the session id.

3. Security
- RLS is unchanged; the function is the only privileged path and validates every state itself.
- EXECUTE granted to anon, authenticated (single-tenant app, no Supabase Auth); revoked from PUBLIC.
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
  SET status = 'abierta', closed_at = NULL, total = 0, closed_by = '', updated_at = now()
  WHERE id = p_session_id;

  UPDATE court_reservations
  SET status = 'abierta', updated_at = now()
  WHERE id = v_res;

  RETURN p_session_id;
END;
$$;

REVOKE ALL ON FUNCTION public.reopen_court_session(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.reopen_court_session(uuid, text) TO anon, authenticated;
