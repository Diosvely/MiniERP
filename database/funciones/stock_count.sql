-- =====================================================================
-- erp.stock_count · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex   →   la vigente es la de 0120_stock_kardex
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_count(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date date := nullif(p->>'date', '')::date;
  v_counted numeric := round((p->>'counted')::numeric, 3);
  v_mat erp.materials; v_bal numeric; v_id uuid; r jsonb;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into v_mat from erp.materials where company_id = v_company
    and (id = nullif(p->>'material_id', '')::uuid or code = upper(btrim(p->>'material')));
  if not found then raise exception 'Unknown material: %', coalesce(p->>'material', p->>'material_id'); end if;
  if v_counted is null or v_counted < 0 then raise exception 'Enter the counted quantity (zero or more)'; end if;
  perform erp.stock_check_move(v_company, v_mat.id, v_date);
  select coalesce((select m.balance_qty from erp.stock_moves m where m.material_id = v_mat.id order by m.move_date desc, m.seq desc limit 1), 0)
  into v_bal;
  insert into erp.stock_moves (company_id, material_id, move_date, kind, qty_input, note)
  values (v_company, v_mat.id, v_date, 'count', v_counted, nullif(btrim(p->>'note'), ''))
  returning id into v_id;
  perform erp.stock_revalue(v_mat.id);
  r := erp.stock_move_json(v_id);
  return r || jsonb_build_object('theoretical', v_bal, 'counted', v_counted, 'difference', v_counted - v_bal,
    -- gasto del periodo si falta (positivo), ingreso si sobra (negativo)
    'expense', case when v_counted < v_bal then (r->>'amount')::numeric else -(r->>'amount')::numeric end);
end $function$
;
