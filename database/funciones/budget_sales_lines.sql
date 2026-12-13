-- =====================================================================
-- erp.budget_sales_lines · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0115_budget   →   la vigente es la de 0115_budget
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_sales_lines(p_budget uuid)
 RETURNS TABLE(month integer, product_id uuid, code text, sort integer, boxes numeric, price numeric, variable_cost numeric, sales numeric, variable numeric, margin numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select s.month, p.id, p.code, p.sort, s.boxes, s.price, vc.vc,
         round(s.boxes * s.price, 2), round(s.boxes * vc.vc, 2), round(s.boxes * s.price, 2) - round(s.boxes * vc.vc, 2)
  from erp.budget_sales s join erp.budgets b on b.id = s.budget_id join erp.cost_products p on p.id = s.product_id
  cross join lateral (select coalesce((select round(sum(l.amount), 4) from erp.cost_variable_lines(b.company_id, b.year) l
                                       where l.product_id = p.id), 0) as vc) vc
  where s.budget_id = p_budget;
$function$
;
