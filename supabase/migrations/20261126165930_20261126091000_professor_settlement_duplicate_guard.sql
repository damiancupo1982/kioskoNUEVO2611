/*
# Prevent duplicate class ids in professor settlements

1. Purpose
- Give a specific error when the same class is selected more than once.
- Keep the existing row lock, atomic settlement creation, and double-liquidation protection.

2. Modified behavior
- `generate_professor_settlement` rejects duplicate class ids before any settlement row or class status is changed.
- The rejection includes a Spanish diagnostic explaining that the selection must contain each class only once.

3. Data safety and security
- No historical rows are deleted or modified.
- The function remains SECURITY DEFINER with a fixed search path and the existing anon/authenticated RPC grant.
*/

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
  v_unique_count integer;
BEGIN
  IF p_class_ids IS NULL OR coalesce(array_length(p_class_ids, 1), 0) = 0 THEN
    RAISE EXCEPTION 'classes_required' USING DETAIL = 'Seleccione al menos una clase pendiente.';
  END IF;
  SELECT count(DISTINCT id) INTO v_unique_count FROM unnest(p_class_ids) AS selected(id);
  IF v_unique_count <> array_length(p_class_ids, 1) THEN
    RAISE EXCEPTION 'duplicate_class_ids' USING DETAIL = 'La selección contiene la misma clase más de una vez. Actualice la pantalla y vuelva a seleccionar.';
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
    RAISE EXCEPTION 'invalid_settlement_classes' USING DETAIL = 'La selección contiene clases inválidas.';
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