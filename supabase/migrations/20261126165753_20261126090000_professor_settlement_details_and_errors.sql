/*
# Improve professor settlement validation and class details

1. Purpose
- Make professor settlement failures explain the exact cause and identify the affected class.
- Preserve and expose the student names, class type, start time, and end time already available in reservations and court sessions.
- Keep settlement generation atomic and prevent the same class from being settled twice.

2. New columns on `professor_classes`
- `student_names`: student or group names copied from the reservation/session; defaults to `Sin registrar` for older records.
- `class_type`: normalized class type such as `Individual`, `2 alumnos`, `3 alumnos`, `4 alumnos`, or `Escuelita`.
- `class_end_time`: reservation or session end time when available.

3. Historical compatibility
- Existing professor class records are backfilled from their linked court session and reservation when those records exist.
- Records without those relationships remain valid and display `Sin registrar`.
- No sales, reservations, classes, settlements, or cash movements are deleted.

4. Database behavior
- New class history records copy student names, class type, start time, and end time automatically.
- Settlement generation locks the selected classes, validates every selected class with a specific diagnostic, and only changes class status after the settlement and detail rows are successfully created.
- A transaction-level advisory lock prevents concurrent duplicate settlement attempts for the same professor and period.

5. Security
- Existing RLS, grants, SECURITY DEFINER functions, and safe search paths are preserved.
- No client can insert or update professor class history directly.
*/

ALTER TABLE public.professor_classes
  ADD COLUMN IF NOT EXISTS student_names text NOT NULL DEFAULT 'Sin registrar';
ALTER TABLE public.professor_classes
  ADD COLUMN IF NOT EXISTS class_type text NOT NULL DEFAULT 'Sin registrar';
ALTER TABLE public.professor_classes
  ADD COLUMN IF NOT EXISTS class_end_time time;

UPDATE public.professor_classes pc
SET student_names = coalesce(
      nullif(btrim(r.student), ''),
      nullif((
        SELECT string_agg(nullif(btrim(p->>'name'), ''), ' · ' ORDER BY ordinality)
        FROM jsonb_array_elements(coalesce(cs.players, '[]'::jsonb)) WITH ORDINALITY AS x(p, ordinality)
        WHERE nullif(btrim(p->>'name'), '') IS NOT NULL
      ), ''),
      'Sin registrar'
    ),
    class_end_time = coalesce(r.end_time, (cs.closed_at AT TIME ZONE 'America/Argentina/Buenos_Aires')::time),
    class_type = CASE
      WHEN lower(pc.product_name) LIKE '%escuelita%' THEN 'Escuelita'
      WHEN lower(pc.product_name) ~ 'clase[[:space:]]*de[[:space:]]*1' THEN 'Individual'
      WHEN lower(pc.product_name) ~ 'clase[[:space:]]*de[[:space:]]*2' THEN '2 alumnos'
      WHEN lower(pc.product_name) ~ 'clase[[:space:]]*de[[:space:]]*3' THEN '3 alumnos'
      WHEN lower(pc.product_name) ~ 'clase[[:space:]]*de[[:space:]]*4' THEN '4 alumnos'
      ELSE 'Sin registrar'
    END
FROM public.court_sessions cs
LEFT JOIN public.court_reservations r ON r.id = cs.reservation_id
WHERE pc.court_session_id = cs.id;

CREATE OR REPLACE FUNCTION public.record_professor_classes_after_sale()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_item record;
  v_professor professors%ROWTYPE;
  v_total numeric := coalesce(NEW.total, 0);
  v_collected numeric := coalesce((SELECT sum((p->>'amount')::numeric) FROM jsonb_array_elements(coalesce(NEW.payments, '[]'::jsonb)) p WHERE coalesce(p->>'method','') <> 'cuenta_corriente'), v_total);
  v_session court_sessions%ROWTYPE;
  v_res court_reservations%ROWTYPE;
  v_date date;
  v_time time;
  v_end_time time;
  v_student_names text;
  v_class_type text;
  v_gross numeric;
  v_item_collected numeric;
BEGIN
  IF NEW.court_session_id IS NOT NULL THEN
    SELECT * INTO v_session FROM court_sessions WHERE id = NEW.court_session_id;
    IF v_session.reservation_id IS NOT NULL THEN
      SELECT * INTO v_res FROM court_reservations WHERE id = v_session.reservation_id;
    END IF;
  END IF;

  v_date := coalesce(v_res.reservation_date, (v_session.opened_at AT TIME ZONE 'America/Argentina/Buenos_Aires')::date, (NEW.created_at AT TIME ZONE 'America/Argentina/Buenos_Aires')::date);
  v_time := coalesce(v_res.start_time, (v_session.opened_at AT TIME ZONE 'America/Argentina/Buenos_Aires')::time, (NEW.created_at AT TIME ZONE 'America/Argentina/Buenos_Aires')::time);
  v_end_time := coalesce(v_res.end_time, (v_session.closed_at AT TIME ZONE 'America/Argentina/Buenos_Aires')::time);
  v_student_names := coalesce(
    nullif(btrim(v_res.student), ''),
    nullif((
      SELECT string_agg(nullif(btrim(p->>'name'), ''), ' · ' ORDER BY ordinality)
      FROM jsonb_array_elements(coalesce(v_session.players, '[]'::jsonb)) WITH ORDINALITY AS x(p, ordinality)
      WHERE nullif(btrim(p->>'name'), '') IS NOT NULL
    ), ''),
    'Sin registrar'
  );

  FOR v_item IN SELECT * FROM jsonb_to_recordset(coalesce(NEW.items, '[]'::jsonb)) AS x(product_id uuid, product_name text, price numeric, quantity integer, subtotal numeric, professor_id uuid, professor_name text)
  LOOP
    IF EXISTS (SELECT 1 FROM products WHERE id = v_item.product_id AND requires_professor) THEN
      SELECT * INTO v_professor FROM professors WHERE id = v_item.professor_id;
      v_gross := coalesce(v_item.subtotal, coalesce(v_item.price, 0) * coalesce(v_item.quantity, 0));
      v_item_collected := CASE WHEN v_total > 0 THEN round(v_gross * least(greatest(v_collected / v_total, 0), 1), 2) ELSE 0 END;
      v_class_type := CASE
        WHEN lower(coalesce(v_item.product_name, '')) LIKE '%escuelita%' THEN 'Escuelita'
        WHEN lower(coalesce(v_item.product_name, '')) ~ 'clase[[:space:]]*de[[:space:]]*1' THEN 'Individual'
        WHEN lower(coalesce(v_item.product_name, '')) ~ 'clase[[:space:]]*de[[:space:]]*2' THEN '2 alumnos'
        WHEN lower(coalesce(v_item.product_name, '')) ~ 'clase[[:space:]]*de[[:space:]]*3' THEN '3 alumnos'
        WHEN lower(coalesce(v_item.product_name, '')) ~ 'clase[[:space:]]*de[[:space:]]*4' THEN '4 alumnos'
        ELSE 'Sin registrar'
      END;
      INSERT INTO professor_classes (
        professor_id, professor_name, product_id, product_name, sale_id, sale_number,
        court_session_id, court, class_date, class_time, class_end_time, student_names, class_type,
        quantity, gross_amount, collected_amount, commission_rate, commission_amount, collection_status)
      VALUES (
        v_professor.id, v_professor.name, v_item.product_id, coalesce(v_item.product_name, ''), NEW.id, NEW.sale_number,
        NEW.court_session_id, nullif(v_session.court, null), v_date, v_time, v_end_time, v_student_names, v_class_type,
        greatest(coalesce(v_item.quantity, 1), 1), v_gross, v_item_collected, v_professor.commission_rate,
        round(v_item_collected * v_professor.commission_rate / 100, 2),
        CASE WHEN v_collected + 0.01 >= v_total THEN 'pagada' ELSE 'pendiente' END);
    END IF;
  END LOOP;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.generate_professor_settlement(
  p_professor_id uuid, p_period_from date, p_period_to date, p_class_ids uuid[], p_user text
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_settlement uuid;
  v_number text;
  v_professor professors%ROWTYPE;
  v_class professor_classes%ROWTYPE;
  v_count integer := 0;
  v_gross numeric := 0;
  v_commission numeric := 0;
  v_class_id uuid;
BEGIN
  IF p_class_ids IS NULL OR coalesce(array_length(p_class_ids, 1), 0) = 0 THEN
    RAISE EXCEPTION 'classes_required' USING DETAIL = 'Seleccione al menos una clase pendiente.';
  END IF;
  IF p_period_from IS NULL OR p_period_to IS NULL OR p_period_to < p_period_from THEN
    RAISE EXCEPTION 'invalid_period' USING DETAIL = 'El período seleccionado no es válido: la fecha hasta debe ser igual o posterior a la fecha desde.';
  END IF;
  SELECT * INTO v_professor FROM professors WHERE id = p_professor_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'professor_not_found' USING DETAIL = 'El profesor seleccionado ya no existe.';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('professor-settlement:' || p_professor_id::text || ':' || p_period_from::text || ':' || p_period_to::text));

  FOREACH v_class_id IN ARRAY p_class_ids LOOP
    SELECT * INTO v_class FROM professor_classes WHERE id = v_class_id FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'class_not_found' USING DETAIL = format('No existe la clase %s.', v_class_id);
    END IF;
    IF v_class.professor_id <> p_professor_id THEN
      RAISE EXCEPTION 'class_wrong_professor' USING DETAIL = format('Clase %s: %s, %s %s, profesor asignado %s y profesor seleccionado %s.', v_class.id, v_class.product_name, v_class.class_date, coalesce(to_char(v_class.class_time, 'HH24:MI'), 'hora sin registrar'), v_class.professor_name, v_professor.name);
    END IF;
    IF v_class.class_date < p_period_from OR v_class.class_date > p_period_to THEN
      RAISE EXCEPTION 'class_outside_period' USING DETAIL = format('Clase %s (%s, %s %s) fuera del período %s al %s.', v_class.product_name, v_class.professor_name, v_class.class_date, coalesce(to_char(v_class.class_time, 'HH24:MI'), 'hora sin registrar'), p_period_from, p_period_to);
    END IF;
    IF v_class.collection_status <> 'pagada' THEN
      RAISE EXCEPTION 'class_not_collected' USING DETAIL = format('Clase %s (%s, %s %s): el cobro está en estado %s.', v_class.product_name, v_class.professor_name, v_class.class_date, coalesce(to_char(v_class.class_time, 'HH24:MI'), 'hora sin registrar'), v_class.collection_status);
    END IF;
    IF v_class.settlement_status <> 'pendiente' THEN
      RAISE EXCEPTION 'class_already_settled' USING DETAIL = format('Clase %s (%s, %s %s) ya está %s.', v_class.product_name, v_class.professor_name, v_class.class_date, coalesce(to_char(v_class.class_time, 'HH24:MI'), 'hora sin registrar'), v_class.settlement_status);
    END IF;
    v_count := v_count + 1;
    v_gross := v_gross + v_class.gross_amount;
    v_commission := v_commission + v_class.commission_amount;
  END LOOP;

  IF v_count <> array_length(p_class_ids, 1) THEN
    RAISE EXCEPTION 'invalid_settlement_classes' USING DETAIL = 'La selección contiene clases inválidas o repetidas.';
  END IF;

  v_number := 'LQ-' || to_char(clock_timestamp(), 'YYYYMMDD-HH24MISSMS') || '-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 6);
  INSERT INTO professor_settlements(settlement_number, professor_id, professor_name, period_from, period_to, total_gross, total_commission, created_by)
  VALUES(v_number, p_professor_id, v_professor.name, p_period_from, p_period_to, v_gross, v_commission, coalesce(p_user, ''))
  RETURNING id INTO v_settlement;
  INSERT INTO professor_settlement_items(settlement_id, professor_class_id, gross_amount, commission_amount)
  SELECT v_settlement, id, gross_amount, commission_amount FROM professor_classes WHERE id = ANY(p_class_ids);
  UPDATE professor_classes SET settlement_status = 'liquidada', settlement_id = v_settlement, updated_at = now() WHERE id = ANY(p_class_ids);
  RETURN v_settlement;
END;
$$;

REVOKE ALL ON FUNCTION public.generate_professor_settlement(uuid, date, date, uuid[], text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.generate_professor_settlement(uuid, date, date, uuid[], text) TO anon, authenticated;