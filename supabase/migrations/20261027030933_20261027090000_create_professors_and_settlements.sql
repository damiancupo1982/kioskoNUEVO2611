/*
# Profesores y liquidación de clases

1. Nuevas tablas
- `professors`: profesores activos/inactivos, datos de contacto y comisión predeterminada.
- `professor_settlements`: cabecera de cada liquidación por profesor y período.
- `professor_classes`: historial inmutable de las clases detectadas al cobrar una venta, con importes y comisión históricos.
- `professor_settlement_items`: detalle de clases incluidas en una liquidación.
- `professor_settlement_payments`: pagos totales o parciales a profesores.

2. Cambios existentes
- `products.requires_professor` identifica productos de clase sin depender de su nombre.
- `court_reservations` conserva `professor_id` y el nombre histórico.
- `court_sessions` conserva el tipo de evento y el profesor copiado al abrir el turno.

3. Seguridad y reglas
- Todas las tablas nuevas tienen RLS habilitado y acceso de lectura single-tenant para anon/authenticated.
- La creación automática del historial ocurre dentro de una función de base de datos al insertar ventas.
- Editar o eliminar una clase requiere la clave de superadministrador dentro de funciones SECURITY DEFINER y no se permite sobre clases liquidadas.
- Generar liquidaciones y registrar pagos se ejecuta de forma atómica y bloquea las filas correspondientes.
- Los pagos a profesores generan un egreso en Caja asociado al turno recibido.

4. Compatibilidad
- Se conservan las firmas actuales de reservas y apertura de turnos.
- Se agregan sobrecargas nuevas para pasar el profesor sin romper llamadas existentes.
- No se eliminan ventas, productos, movimientos ni datos históricos.
*/

ALTER TABLE public.products
  ADD COLUMN IF NOT EXISTS requires_professor boolean NOT NULL DEFAULT false;

CREATE TABLE IF NOT EXISTS public.professors (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL CHECK (btrim(name) <> ''),
  phone text NOT NULL DEFAULT '',
  email text NOT NULL DEFAULT '',
  commission_rate numeric(5,2) NOT NULL DEFAULT 0 CHECK (commission_rate >= 0 AND commission_rate <= 100),
  active boolean NOT NULL DEFAULT true,
  notes text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.professor_settlements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  settlement_number text NOT NULL UNIQUE,
  professor_id uuid NOT NULL REFERENCES public.professors(id),
  professor_name text NOT NULL,
  period_from date NOT NULL,
  period_to date NOT NULL,
  total_gross numeric(12,2) NOT NULL DEFAULT 0 CHECK (total_gross >= 0),
  total_commission numeric(12,2) NOT NULL DEFAULT 0 CHECK (total_commission >= 0),
  total_paid numeric(12,2) NOT NULL DEFAULT 0 CHECK (total_paid >= 0),
  status text NOT NULL DEFAULT 'pendiente_pago' CHECK (status IN ('pendiente_pago','pagada_parcial','pagada','anulada')),
  created_by text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (period_to >= period_from)
);

CREATE TABLE IF NOT EXISTS public.professor_classes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  professor_id uuid NOT NULL REFERENCES public.professors(id),
  professor_name text NOT NULL,
  product_id uuid REFERENCES public.products(id),
  product_name text NOT NULL,
  sale_id uuid REFERENCES public.sales(id),
  sale_number text NOT NULL DEFAULT '',
  court_session_id uuid REFERENCES public.court_sessions(id),
  court smallint CHECK (court IS NULL OR court BETWEEN 0 AND 3),
  class_date date NOT NULL,
  class_time time,
  quantity integer NOT NULL CHECK (quantity > 0),
  gross_amount numeric(12,2) NOT NULL CHECK (gross_amount >= 0),
  collected_amount numeric(12,2) NOT NULL CHECK (collected_amount >= 0),
  commission_rate numeric(5,2) NOT NULL CHECK (commission_rate >= 0 AND commission_rate <= 100),
  commission_amount numeric(12,2) NOT NULL CHECK (commission_amount >= 0),
  collection_status text NOT NULL DEFAULT 'pendiente' CHECK (collection_status IN ('pendiente','pagada','anulada')),
  settlement_status text NOT NULL DEFAULT 'pendiente' CHECK (settlement_status IN ('pendiente','liquidada','anulada')),
  settlement_id uuid REFERENCES public.professor_settlements(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.professor_settlement_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  settlement_id uuid NOT NULL REFERENCES public.professor_settlements(id) ON DELETE CASCADE,
  professor_class_id uuid NOT NULL UNIQUE REFERENCES public.professor_classes(id),
  gross_amount numeric(12,2) NOT NULL CHECK (gross_amount >= 0),
  commission_amount numeric(12,2) NOT NULL CHECK (commission_amount >= 0),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.professor_settlement_payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  settlement_id uuid NOT NULL REFERENCES public.professor_settlements(id),
  amount numeric(12,2) NOT NULL CHECK (amount > 0),
  payment_date date NOT NULL DEFAULT current_date,
  payment_method text NOT NULL CHECK (payment_method IN ('efectivo','transferencia')),
  notes text NOT NULL DEFAULT '',
  user_name text NOT NULL DEFAULT '',
  shift_id uuid REFERENCES public.shifts(id),
  cash_transaction_id uuid REFERENCES public.cash_transactions(id),
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.court_reservations ADD COLUMN IF NOT EXISTS professor_id uuid REFERENCES public.professors(id);
ALTER TABLE public.court_reservations ADD COLUMN IF NOT EXISTS professor text NOT NULL DEFAULT '';
ALTER TABLE public.court_sessions ADD COLUMN IF NOT EXISTS event_type text NOT NULL DEFAULT 'reserva';
ALTER TABLE public.court_sessions ADD COLUMN IF NOT EXISTS professor_id uuid REFERENCES public.professors(id);
ALTER TABLE public.court_sessions ADD COLUMN IF NOT EXISTS professor_name text NOT NULL DEFAULT '';

CREATE INDEX IF NOT EXISTS idx_professors_active_name ON public.professors(active, name);
CREATE INDEX IF NOT EXISTS idx_professor_classes_date_status ON public.professor_classes(class_date, settlement_status);
CREATE INDEX IF NOT EXISTS idx_professor_classes_professor ON public.professor_classes(professor_id, class_date);
CREATE INDEX IF NOT EXISTS idx_professor_settlements_professor ON public.professor_settlements(professor_id, created_at);
CREATE INDEX IF NOT EXISTS idx_professor_settlement_items_settlement ON public.professor_settlement_items(settlement_id);
CREATE INDEX IF NOT EXISTS idx_professor_settlement_payments_settlement ON public.professor_settlement_payments(settlement_id);

ALTER TABLE public.professors ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.professor_classes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.professor_settlements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.professor_settlement_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.professor_settlement_payments ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.professors TO anon, authenticated;
GRANT SELECT ON public.professor_classes, public.professor_settlements, public.professor_settlement_items, public.professor_settlement_payments TO anon, authenticated;

DROP POLICY IF EXISTS "professors_select_public" ON public.professors;
CREATE POLICY "professors_select_public" ON public.professors FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "professors_insert_public" ON public.professors;
CREATE POLICY "professors_insert_public" ON public.professors FOR INSERT TO anon, authenticated WITH CHECK (true);
DROP POLICY IF EXISTS "professors_update_public" ON public.professors;
CREATE POLICY "professors_update_public" ON public.professors FOR UPDATE TO anon, authenticated USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS "professors_delete_public" ON public.professors;
CREATE POLICY "professors_delete_public" ON public.professors FOR DELETE TO anon, authenticated USING (false);

DROP POLICY IF EXISTS "professor_classes_select_public" ON public.professor_classes;
CREATE POLICY "professor_classes_select_public" ON public.professor_classes FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "professor_classes_insert_denied" ON public.professor_classes;
CREATE POLICY "professor_classes_insert_denied" ON public.professor_classes FOR INSERT TO anon, authenticated WITH CHECK (false);
DROP POLICY IF EXISTS "professor_classes_update_denied" ON public.professor_classes;
CREATE POLICY "professor_classes_update_denied" ON public.professor_classes FOR UPDATE TO anon, authenticated USING (false) WITH CHECK (false);
DROP POLICY IF EXISTS "professor_classes_delete_denied" ON public.professor_classes;
CREATE POLICY "professor_classes_delete_denied" ON public.professor_classes FOR DELETE TO anon, authenticated USING (false);

DROP POLICY IF EXISTS "professor_settlements_select_public" ON public.professor_settlements;
CREATE POLICY "professor_settlements_select_public" ON public.professor_settlements FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "professor_settlements_insert_denied" ON public.professor_settlements;
CREATE POLICY "professor_settlements_insert_denied" ON public.professor_settlements FOR INSERT TO anon, authenticated WITH CHECK (false);
DROP POLICY IF EXISTS "professor_settlements_update_denied" ON public.professor_settlements;
CREATE POLICY "professor_settlements_update_denied" ON public.professor_settlements FOR UPDATE TO anon, authenticated USING (false) WITH CHECK (false);
DROP POLICY IF EXISTS "professor_settlements_delete_denied" ON public.professor_settlements;
CREATE POLICY "professor_settlements_delete_denied" ON public.professor_settlements FOR DELETE TO anon, authenticated USING (false);

DROP POLICY IF EXISTS "professor_settlement_items_select_public" ON public.professor_settlement_items;
CREATE POLICY "professor_settlement_items_select_public" ON public.professor_settlement_items FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "professor_settlement_items_insert_denied" ON public.professor_settlement_items;
CREATE POLICY "professor_settlement_items_insert_denied" ON public.professor_settlement_items FOR INSERT TO anon, authenticated WITH CHECK (false);
DROP POLICY IF EXISTS "professor_settlement_items_update_denied" ON public.professor_settlement_items;
CREATE POLICY "professor_settlement_items_update_denied" ON public.professor_settlement_items FOR UPDATE TO anon, authenticated USING (false) WITH CHECK (false);
DROP POLICY IF EXISTS "professor_settlement_items_delete_denied" ON public.professor_settlement_items;
CREATE POLICY "professor_settlement_items_delete_denied" ON public.professor_settlement_items FOR DELETE TO anon, authenticated USING (false);

DROP POLICY IF EXISTS "professor_settlement_payments_select_public" ON public.professor_settlement_payments;
CREATE POLICY "professor_settlement_payments_select_public" ON public.professor_settlement_payments FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "professor_settlement_payments_insert_denied" ON public.professor_settlement_payments;
CREATE POLICY "professor_settlement_payments_insert_denied" ON public.professor_settlement_payments FOR INSERT TO anon, authenticated WITH CHECK (false);
DROP POLICY IF EXISTS "professor_settlement_payments_update_denied" ON public.professor_settlement_payments;
CREATE POLICY "professor_settlement_payments_update_denied" ON public.professor_settlement_payments FOR UPDATE TO anon, authenticated USING (false) WITH CHECK (false);
DROP POLICY IF EXISTS "professor_settlement_payments_delete_denied" ON public.professor_settlement_payments;
CREATE POLICY "professor_settlement_payments_delete_denied" ON public.professor_settlement_payments FOR DELETE TO anon, authenticated USING (false);

CREATE OR REPLACE FUNCTION public.validate_professor_sale_items()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_item record;
  v_professor professors%ROWTYPE;
BEGIN
  FOR v_item IN SELECT * FROM jsonb_to_recordset(coalesce(NEW.items, '[]'::jsonb)) AS x(product_id uuid, professor_id uuid, professor_name text)
  LOOP
    IF EXISTS (SELECT 1 FROM products WHERE id = v_item.product_id AND requires_professor) THEN
      IF v_item.professor_id IS NULL THEN RAISE EXCEPTION 'professor_required'; END IF;
      SELECT * INTO v_professor FROM professors WHERE id = v_item.professor_id AND active FOR SHARE;
      IF NOT FOUND THEN RAISE EXCEPTION 'professor_not_active'; END IF;
    END IF;
  END LOOP;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_professor_classes_after_sale()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_item record;
  v_professor professors%ROWTYPE;
  v_total numeric := coalesce(NEW.total, 0);
  v_collected numeric := coalesce((SELECT sum((p->>'amount')::numeric) FROM jsonb_array_elements(coalesce(NEW.payments, '[]'::jsonb)) p WHERE coalesce(p->>'method','') <> 'cuenta_corriente'), v_total);
  v_date date := (NEW.created_at AT TIME ZONE 'America/Argentina/Buenos_Aires')::date;
  v_time time := (NEW.created_at AT TIME ZONE 'America/Argentina/Buenos_Aires')::time;
  v_session court_sessions%ROWTYPE;
  v_gross numeric;
  v_item_collected numeric;
BEGIN
  IF NEW.court_session_id IS NOT NULL THEN SELECT * INTO v_session FROM court_sessions WHERE id = NEW.court_session_id; END IF;
  FOR v_item IN SELECT * FROM jsonb_to_recordset(coalesce(NEW.items, '[]'::jsonb)) AS x(product_id uuid, product_name text, price numeric, quantity integer, subtotal numeric, professor_id uuid, professor_name text)
  LOOP
    IF EXISTS (SELECT 1 FROM products WHERE id = v_item.product_id AND requires_professor) THEN
      SELECT * INTO v_professor FROM professors WHERE id = v_item.professor_id;
      v_gross := coalesce(v_item.subtotal, coalesce(v_item.price, 0) * coalesce(v_item.quantity, 0));
      v_item_collected := CASE WHEN v_total > 0 THEN round(v_gross * least(greatest(v_collected / v_total, 0), 1), 2) ELSE 0 END;
      INSERT INTO professor_classes (
        professor_id, professor_name, product_id, product_name, sale_id, sale_number,
        court_session_id, court, class_date, class_time, quantity, gross_amount,
        collected_amount, commission_rate, commission_amount, collection_status)
      VALUES (
        v_professor.id, v_professor.name, v_item.product_id, coalesce(v_item.product_name, ''), NEW.id, NEW.sale_number,
        NEW.court_session_id, nullif(v_session.court, null), v_date, v_time, greatest(coalesce(v_item.quantity, 1), 1),
        v_gross, v_item_collected, v_professor.commission_rate,
        round(v_item_collected * v_professor.commission_rate / 100, 2),
        CASE WHEN v_collected + 0.01 >= v_total THEN 'pagada' ELSE 'pendiente' END);
    END IF;
  END LOOP;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_professor_sale_items ON public.sales;
CREATE TRIGGER trg_validate_professor_sale_items BEFORE INSERT ON public.sales FOR EACH ROW EXECUTE FUNCTION public.validate_professor_sale_items();
DROP TRIGGER IF EXISTS trg_record_professor_classes_after_sale ON public.sales;
CREATE TRIGGER trg_record_professor_classes_after_sale AFTER INSERT ON public.sales FOR EACH ROW EXECUTE FUNCTION public.record_professor_classes_after_sale();

CREATE OR REPLACE FUNCTION public.save_court_event(
  p_group_id uuid, p_event_type text, p_courts smallint[], p_date date, p_start time, p_end time,
  p_titular_name text, p_titular_lot text, p_title text, p_professor text, p_student text,
  p_notes text, p_user text, p_professor_id uuid
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_result uuid;
BEGIN
  IF p_event_type = 'clase' THEN
    IF p_professor_id IS NULL THEN RAISE EXCEPTION 'professor_required'; END IF;
    IF NOT EXISTS (SELECT 1 FROM professors WHERE id = p_professor_id AND active) THEN RAISE EXCEPTION 'professor_not_active'; END IF;
  END IF;
  v_result := public.save_court_event(p_group_id, p_event_type, p_courts, p_date, p_start, p_end, p_titular_name, p_titular_lot, p_title, p_professor, p_student, p_notes, p_user);
  UPDATE court_reservations SET professor_id = CASE WHEN p_event_type = 'clase' THEN p_professor_id ELSE NULL END,
    professor = CASE WHEN p_event_type = 'clase' THEN coalesce(p_professor, '') ELSE '' END
  WHERE event_group = v_result AND status = 'reservada';
  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.open_court_session(
  p_court smallint, p_reservation_id uuid, p_players jsonb,
  p_titular_name text, p_titular_lot text, p_titular_socio_id uuid, p_user text
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_id uuid; v_res court_reservations%ROWTYPE;
BEGIN
  IF p_reservation_id IS NOT NULL THEN SELECT * INTO v_res FROM court_reservations WHERE id = p_reservation_id AND status = 'reservada' FOR UPDATE; IF NOT FOUND THEN RAISE EXCEPTION 'reservation_not_available'; END IF; END IF;
  v_id := public.open_court_session(p_court, p_reservation_id, p_players, p_titular_name, p_titular_lot, p_titular_socio_id, p_user);
  UPDATE court_sessions SET event_type = coalesce(v_res.event_type, 'reserva'), professor_id = v_res.professor_id, professor_name = coalesce(v_res.professor, '') WHERE id = v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.edit_professor_class(
  p_admin_key text, p_class_id uuid, p_professor_id uuid, p_class_date date,
  p_gross_amount numeric, p_collected_amount numeric, p_commission_rate numeric
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_name text;
BEGIN
  IF p_admin_key <> '842114' THEN RAISE EXCEPTION 'invalid_admin_key'; END IF;
  IF p_gross_amount < 0 OR p_collected_amount < 0 OR p_collected_amount > p_gross_amount OR p_commission_rate < 0 OR p_commission_rate > 100 THEN RAISE EXCEPTION 'invalid_professor_class_values'; END IF;
  IF NOT EXISTS (SELECT 1 FROM professor_classes WHERE id = p_class_id AND settlement_status = 'pendiente' AND collection_status <> 'anulada') THEN RAISE EXCEPTION 'professor_class_locked'; END IF;
  SELECT name INTO v_name FROM professors WHERE id = p_professor_id AND active;
  IF NOT FOUND THEN RAISE EXCEPTION 'professor_not_active'; END IF;
  UPDATE professor_classes SET professor_id = p_professor_id, professor_name = v_name, class_date = p_class_date,
    gross_amount = p_gross_amount, collected_amount = p_collected_amount, commission_rate = p_commission_rate,
    commission_amount = round(p_collected_amount * p_commission_rate / 100, 2), updated_at = now()
  WHERE id = p_class_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_professor_class(p_admin_key text, p_class_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF p_admin_key <> '842114' THEN RAISE EXCEPTION 'invalid_admin_key'; END IF;
  IF NOT EXISTS (SELECT 1 FROM professor_classes WHERE id = p_class_id AND settlement_status = 'pendiente' AND collection_status <> 'anulada') THEN RAISE EXCEPTION 'professor_class_locked'; END IF;
  DELETE FROM professor_classes WHERE id = p_class_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.generate_professor_settlement(
  p_professor_id uuid, p_period_from date, p_period_to date, p_class_ids uuid[], p_user text
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_settlement uuid; v_number text; v_professor professors%ROWTYPE; v_count integer; v_gross numeric; v_commission numeric;
BEGIN
  IF p_class_ids IS NULL OR coalesce(array_length(p_class_ids,1),0) = 0 THEN RAISE EXCEPTION 'classes_required'; END IF;
  IF p_period_to < p_period_from THEN RAISE EXCEPTION 'invalid_period'; END IF;
  SELECT * INTO v_professor FROM professors WHERE id = p_professor_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'professor_not_found'; END IF;
  PERFORM 1 FROM professor_classes WHERE id = ANY(p_class_ids) FOR UPDATE;
  SELECT count(*), coalesce(sum(gross_amount),0), coalesce(sum(commission_amount),0) INTO v_count, v_gross, v_commission
  FROM professor_classes WHERE id = ANY(p_class_ids) AND professor_id = p_professor_id AND class_date BETWEEN p_period_from AND p_period_to AND collection_status = 'pagada' AND settlement_status = 'pendiente';
  IF v_count <> array_length(p_class_ids,1) THEN RAISE EXCEPTION 'invalid_settlement_classes'; END IF;
  v_number := 'LQ-' || to_char(now(), 'YYYYMMDD-HH24MISSMS');
  INSERT INTO professor_settlements(settlement_number, professor_id, professor_name, period_from, period_to, total_gross, total_commission, created_by)
  VALUES(v_number, p_professor_id, v_professor.name, p_period_from, p_period_to, v_gross, v_commission, coalesce(p_user,'')) RETURNING id INTO v_settlement;
  INSERT INTO professor_settlement_items(settlement_id, professor_class_id, gross_amount, commission_amount)
  SELECT v_settlement, id, gross_amount, commission_amount FROM professor_classes WHERE id = ANY(p_class_ids);
  UPDATE professor_classes SET settlement_status = 'liquidada', settlement_id = v_settlement, updated_at = now() WHERE id = ANY(p_class_ids);
  RETURN v_settlement;
END;
$$;

CREATE OR REPLACE FUNCTION public.register_professor_payment(
  p_settlement_id uuid, p_amount numeric, p_payment_date date, p_payment_method text,
  p_notes text, p_user text, p_shift_id uuid
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_settlement professor_settlements%ROWTYPE; v_payment uuid; v_cash uuid; v_remaining numeric; v_status text;
BEGIN
  IF p_amount IS NULL OR p_amount <= 0 OR p_payment_method NOT IN ('efectivo','transferencia') THEN RAISE EXCEPTION 'invalid_professor_payment'; END IF;
  SELECT * INTO v_settlement FROM professor_settlements WHERE id = p_settlement_id FOR UPDATE;
  IF NOT FOUND OR v_settlement.status = 'anulada' THEN RAISE EXCEPTION 'settlement_not_payable'; END IF;
  v_remaining := v_settlement.total_commission - v_settlement.total_paid;
  IF p_amount > v_remaining + 0.01 THEN RAISE EXCEPTION 'payment_exceeds_balance'; END IF;
  INSERT INTO cash_transactions(shift_id, type, category, amount, payment_method, description)
  VALUES(p_shift_id, 'expense', 'liquidacion_profesor', p_amount, p_payment_method, 'Pago liquidación ' || v_settlement.settlement_number || ' - ' || v_settlement.professor_name)
  RETURNING id INTO v_cash;
  INSERT INTO professor_settlement_payments(settlement_id, amount, payment_date, payment_method, notes, user_name, shift_id, cash_transaction_id)
  VALUES(p_settlement_id, p_amount, coalesce(p_payment_date,current_date), p_payment_method, coalesce(p_notes,''), coalesce(p_user,''), p_shift_id, v_cash)
  RETURNING id INTO v_payment;
  v_status := CASE WHEN v_settlement.total_paid + p_amount >= v_settlement.total_commission - 0.01 THEN 'pagada' ELSE 'pagada_parcial' END;
  UPDATE professor_settlements SET total_paid = total_paid + p_amount, status = v_status, updated_at = now() WHERE id = p_settlement_id;
  RETURN v_payment;
END;
$$;

REVOKE ALL ON FUNCTION public.edit_professor_class(text, uuid, uuid, date, numeric, numeric, numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.edit_professor_class(text, uuid, uuid, date, numeric, numeric, numeric) TO anon, authenticated;
REVOKE ALL ON FUNCTION public.delete_professor_class(text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.delete_professor_class(text, uuid) TO anon, authenticated;
REVOKE ALL ON FUNCTION public.generate_professor_settlement(uuid, date, date, uuid[], text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.generate_professor_settlement(uuid, date, date, uuid[], text) TO anon, authenticated;
REVOKE ALL ON FUNCTION public.register_professor_payment(uuid, numeric, date, text, text, text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.register_professor_payment(uuid, numeric, date, text, text, text, uuid) TO anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_professor_sale_items() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.record_professor_classes_after_sale() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.save_court_event(uuid, text, smallint[], date, time, time, text, text, text, text, text, text, text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.save_court_event(uuid, text, smallint[], date, time, time, text, text, text, text, text, text, text, uuid) TO anon, authenticated;
REVOKE ALL ON FUNCTION public.open_court_session(smallint, uuid, jsonb, text, text, uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.open_court_session(smallint, uuid, jsonb, text, text, uuid, text) TO anon, authenticated;
