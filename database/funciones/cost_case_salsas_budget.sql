-- =====================================================================
-- erp.cost_case_salsas_budget · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0115_budget 0124_master_budget   →   la vigente es la de 0124_master_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_case_salsas_budget(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_id uuid;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if not exists (select 1 from erp.budgets where company_id = e and year = 2026) then
    insert into erp.budgets (company_id, year) values (e, 2026) returning id into v_id;
    insert into erp.budget_sales (budget_id, company_id, month, product_id, boxes, price)
    select v_id, e, g.m, p.id, v.boxes, v.price
    from (values ('R', 400, 60.00), ('V', 300, 62.00), ('P', 150, 70.00)) v(code, boxes, price)
    join erp.cost_products p on p.company_id = e and p.code = v.code, generate_series(1, 12) g(m);
    insert into erp.budget_fixed (budget_id, company_id, month, scope, account, amount)
    select v_id, e, g.m, v.scope, v.account, v.amount
    from (values ('factory', '64', 10675.00), ('factory', '681', 900.00), ('factory', '625', 450.00),
                 ('admin', '64', 2000.00), ('admin', '623', 300.00)) v(scope, account, amount), generate_series(1, 12) g(m);
    update erp.budgets set status = 'approved', approved_at = now() where id = v_id;
  end if;
  perform erp.budget_cash_case_salsas(e);
end $function$
;
