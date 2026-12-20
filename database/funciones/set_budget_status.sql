-- =====================================================================
-- erp.set_budget_status · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0115_budget 0124_master_budget   →   la vigente es la de 0124_master_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.set_budget_status(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare b erp.budgets; v_status text := p->>'status'; n int;
begin
  select * into b from erp.budgets where id = (p->>'budget_id')::uuid;
  if not found or not erp.can_write(b.company_id) then raise exception 'No permission to write in this company'; end if;
  if v_status not in ('draft', 'approved') then raise exception 'A budget is draft or approved (not %)', v_status; end if;
  if v_status = 'approved' and not exists (select 1 from erp.budget_sales s where s.budget_id = b.id and s.boxes > 0) then
    raise exception 'The budget has no sales: fill in the boxes before approving it';
  end if;
  update erp.budgets set status = v_status, approved_at = case when v_status = 'approved' then now() end where id = b.id;
  n := erp.budget_cash_build(b.id);
  return jsonb_build_object('budget_id', b.id, 'status', v_status, 'cash_lines', n);
end $function$
;
