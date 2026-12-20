-- =====================================================================
-- erp.save_budget_cash_opening · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0124_master_budget   →   la vigente es la de 0124_master_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_budget_cash_opening(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare b erp.budgets; v_date date; v_amount numeric;
begin
  select * into b from erp.budgets where id = (p->>'budget_id')::uuid;
  if not found or not erp.can_write(b.company_id) then raise exception 'No permission to write in this company'; end if;
  begin
    v_date := (p->>'date')::date;
    v_amount := round((p->>'amount')::numeric, 2);
  exception when others then
    raise exception 'Write the date and the starting cash';
  end;
  if v_date is null or v_amount is null then raise exception 'Write the date and the starting cash'; end if;
  if extract(year from v_date)::int not in (b.year, b.year + 1) then
    raise exception 'The starting date must be in % (the budget year)', b.year;
  end if;
  update erp.budgets set cash_opening_date = v_date, cash_opening = v_amount where id = b.id;
  return jsonb_build_object('budget_id', b.id, 'date', v_date, 'amount', v_amount);
end $function$
;
