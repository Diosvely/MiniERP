-- =====================================================================
-- erp.abc_case_tabaiba · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0122_activity_based_costing   →   la vigente es la de 0122_activity_based_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.abc_case_tabaiba(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare a record; o record;
begin
  if exists (select 1 from erp.abc_activities where company_id = e and year = 2026 and month = 5) then return; end if;
  insert into erp.abc_activities (company_id, year, month, code, name, name_en, driver, driver_en, cost, normal_qty, sort) values
    (e, 2026, 5, 'PLANCHAS', 'Preparar planchas', 'Plate preparation', 'n.º de preparaciones', 'number of set-ups', 2000, 20, 10),
    (e, 2026, 5, 'IMPRIMIR', 'Imprimir', 'Printing', 'horas de máquina', 'machine hours', 4000, 400, 20),
    (e, 2026, 5, 'ACABADO', 'Acabado', 'Finishing', 'horas de acabado', 'finishing hours', 1200, 120, 30),
    (e, 2026, 5, 'GESTION', 'Gestionar el pedido', 'Order handling', 'n.º de pedidos', 'number of orders', 750, 5, 40);
  for o in select w.id, w.code, x.p, x.m, x.f, x.g from erp.work_orders w
           join (values ('P-101', 4, 140, 50, 1), ('P-102', 6, 60, 10, 1), ('P-103', 6, 160, 40, 1)) as x(code, p, m, f, g) on x.code = w.code
           where w.company_id = e loop
    for a in select id, code from erp.abc_activities where company_id = e and year = 2026 and month = 5 loop
      insert into erp.abc_driver_usage (company_id, activity_id, order_id, qty)
      values (e, a.id, o.id, case a.code when 'PLANCHAS' then o.p when 'IMPRIMIR' then o.m when 'ACABADO' then o.f else o.g end)
      on conflict (activity_id, order_id) do nothing;
    end loop;
  end loop;
end $function$
;
